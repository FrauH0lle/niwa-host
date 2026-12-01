#!/bin/sh
# Run with sh tests/gateway-compose.sh (Podman and podman-compose).
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp compose common.sh compose.yaml lobby-link .env.example "$tmp"
cp .env.example "$tmp/.env"
cd "$tmp"

export CONTAINER=podman COMPOSE_PROFILES=
test "$(./compose config --services)" = 'private
public'
for host in private public; do
    export COMPOSE_PROFILES=$host-gateway
    test "$(./compose config --services)" = "private
public
$host-gateway"
done
export COMPOSE_PROFILES=private-gateway,public-gateway
./compose config > resolved.yaml
./compose --dry-run up -d --no-build
test ! -e git/private-gateway
test ! -e git/public-gateway

python3 - <<'PY'
import yaml
with open("resolved.yaml") as config:
    services = yaml.safe_load(config)["services"]
for host in ("private", "public"):
    events = f"{host}-events:/var/lib/niwa"
    credentials = f"./gateway-credentials/{host}:/run/niwa-gateway:ro"
    emacs, gateway = services[host], services[f"{host}-gateway"]
    assert events in emacs["volumes"] and events in gateway["volumes"]
    assert not any("gateway-credentials" in mount for mount in emacs["volumes"])
    assert gateway["volumes"] == [events, credentials]
    assert gateway["build"]["context"].endswith("src/niwa/gateway")
    assert "env_file" not in gateway and "environment" not in gateway
PY

cat > runtime <<'SH'
#!/bin/sh
test "$1 $2 $3 $4 $5 $6" = 'exec niwa-private emacsclient -s niwa -e' || exit 2
case $7 in
  "(progn (require 'niwa-collaboration-host) (niwa-collaboration-host-link))")
    echo '"https://example.test/host"' ;;
  '(plist-get (niwa-collaboration-lobby-start "/projects/one") :link-owner)')
    echo '"https://example.test/project"' ;;
  *) exit 3 ;;
esac
SH
chmod +x runtime
export CONTAINER=./runtime
mkdir -p projects/private/one
test "$(./lobby-link private --host | head -n 1)" = https://example.test/host
test "$(./lobby-link private one | head -n 1)" = https://example.test/project
test "$(./lobby-link private | head -n 1)" = https://example.test/project
if ./lobby-link private two; then exit 1; fi
