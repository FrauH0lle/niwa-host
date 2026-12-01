#!/bin/sh
# Run with sh tests/gateway-compose.sh (Podman and podman-compose).
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp compose common.sh compose*.yaml lobby-link .env.example "$tmp"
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
    devices = f"{host}-owner-devices:/var/lib/niwa-owner-devices"
    emacs, gateway = services[host], services[f"{host}-gateway"]
    assert events in emacs["volumes"] and events in gateway["volumes"]
    assert not any("gateway-credentials" in mount for mount in emacs["volumes"])
    assert not any("owner-devices" in mount for mount in emacs["volumes"])
    assert emacs["environment"]["NIWA_OWNER_DEVICE_SOCKET"] == "/var/lib/niwa/owner-device.sock"
    assert gateway["volumes"] == [events, credentials, devices]
    assert gateway["build"]["context"].endswith("src/niwa/gateway")
    assert "env_file" not in gateway and "environment" not in gateway
PY

export NIWA_STACK=always-on-test COMPOSE_PROFILES=
test "$(./compose config --services)" = 'always-on-test'
export COMPOSE_PROFILES=always-on-test-gateway
test "$(./compose config --services)" = 'always-on-test
always-on-test-gateway'
./compose config > staging.yaml
./compose --dry-run up -d --no-build
unset NIWA_STACK

python3 - <<'PY'
import yaml
with open("staging.yaml") as config:
    staging = yaml.safe_load(config)
host, gateway = (staging["services"][name] for name in
                 ("always-on-test", "always-on-test-gateway"))
assert host["container_name"] == "niwa-always-on-test"
assert gateway["container_name"] == "niwa-always-on-test-gateway"
assert host["image"] == "localhost/niwa-host-always-on-test:latest"
assert gateway["image"] == "localhost/niwa-gateway-always-on-test:latest"
assert set(host["volumes"]) == {
    "./projects/always-on-test:/projects", "state:/home/niwa/.emacs.d",
    "tools:/home/niwa/tools", "events:/var/lib/niwa",
    "./init.el:/home/niwa/.emacs.d/init.el:ro",
    "./git/always-on-test:/home/niwa/.config/git:ro",
    "./profile.sh:/etc/profile.d/niwa-project.sh:ro",
}
assert gateway["volumes"] == [
    "events:/var/lib/niwa", "./gateway-credentials/always-on-test:/run/niwa-gateway:ro",
    "owner-devices:/var/lib/niwa-owner-devices",
]
assert gateway["build"]["context"].endswith("src/niwa/gateway")
assert "env_file" not in gateway and "environment" not in gateway
assert {key: value["name"] for key, value in staging["volumes"].items()} == {
    key: f"niwa-host_always-on-test-{key}" for key in ("state", "tools", "events", "owner-devices")
}
PY

cat > runtime <<'SH'
#!/bin/sh
if test "$1 $2 $3 $4 $5 $6" = 'compose exec -T private-gateway niwa-gateway -owner-devices'; then
  test "$8 $9" = '-owner-device-socket /var/lib/niwa-owner-devices/admin.sock' || exit 4
  case $7 in
    code) printf '%s\n' 'ashbank ashhill' ;;
    list) printf '%s\n' 'active AABB-CCDD' ;;
    activate|remove) test "${10} ${11}" = '-fingerprint AABB-CCDD' ;;
    *) exit 5 ;;
  esac
  exit
fi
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
cat > qrencode <<'SH'
#!/bin/sh
test "$1 $2" = '-t ansiutf8' || exit 6
test "$(cat)" = 'ashbank ashhill' || exit 7
printf '%s\n' 'QR from stdin'
SH
chmod +x qrencode
export PATH="$PWD:$PATH"
test "$(./compose owner-devices private code)" = 'ashbank ashhill
QR from stdin'
test "$(./compose owner-devices private list)" = 'active AABB-CCDD'
./compose owner-devices private activate AABB-CCDD
./compose owner-devices private remove AABB-CCDD
if ./compose owner-devices private code extra; then exit 1; fi
mkdir -p projects/private/one
test "$(./lobby-link private --host | head -n 1)" = https://example.test/host
test "$(./lobby-link private one | head -n 1)" = https://example.test/project
test "$(./lobby-link private | head -n 1)" = https://example.test/project
if ./lobby-link private two; then exit 1; fi
