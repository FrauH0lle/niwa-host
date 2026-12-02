#!/bin/sh
# Run with sh tests/gateway-compose.sh (Podman and podman-compose).
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp compose common.sh compose*.yaml lobby-link .env.example docs/gateway-*.example.json "$tmp"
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
from pathlib import PurePosixPath
with open("resolved.yaml") as config:
    services = yaml.safe_load(config)["services"]

def private_state(emacs, gateway, state):
    """The gateway's state is its own volume, under its own uid, unreachable from Emacs."""
    target = PurePosixPath("/var/lib/niwa-gateway")
    assert state in gateway["volumes"] and state.endswith(f":{target}")
    for mount in emacs["volumes"]:
        source, path = mount.split(":")[:2]
        assert source != state.split(":")[0]
        assert not (PurePosixPath(path) == target or PurePosixPath(path) in target.parents)
    uid, gid = gateway["user"].split(":")
    assert uid == "10001" and gid == "1000" and uid != "1000"  # .env.example's HOST_UID
    assert gateway["build"]["args"] == ["GATEWAY_UID=10001", "HOST_GID=1000"]

for host in ("private", "public"):
    events = f"{host}-events:/var/lib/niwa"
    state = f"{host}-gateway-state:/var/lib/niwa-gateway"
    credentials = f"./gateway-credentials/{host}:/run/niwa-gateway:ro"
    devices = f"{host}-owner-devices:/var/lib/niwa-owner-devices"
    emacs, gateway = services[host], services[f"{host}-gateway"]
    assert events in emacs["volumes"] and events in gateway["volumes"]
    assert not any("gateway-credentials" in mount for mount in emacs["volumes"])
    assert not any("owner-devices" in mount for mount in emacs["volumes"])
    assert emacs["environment"]["NIWA_OWNER_DEVICE_SOCKET"] == "/var/lib/niwa/owner-device.sock"
    assert gateway["volumes"] == [events, state, credentials, devices]
    private_state(emacs, gateway, state)
    for other in ("private", "public"):
        assert not any("gateway-state" in mount for mount in services[other]["volumes"])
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
import json
from pathlib import PurePosixPath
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
    "events:/var/lib/niwa", "gateway-state:/var/lib/niwa-gateway",
    "./gateway-credentials/always-on-test:/run/niwa-gateway:ro",
    "owner-devices:/var/lib/niwa-owner-devices",
]
assert not any("gateway-state" in mount for mount in host["volumes"])
assert gateway["user"] == "10001:1000"
assert gateway["build"]["context"].endswith("src/niwa/gateway")
assert "env_file" not in gateway and "environment" not in gateway
assert host["environment"]["NIWA_OWNER_DEVICE_SOCKET"] == "/var/lib/niwa/owner-device.sock"
assert {key: value["name"] for key, value in staging["volumes"].items()} == {
    key: f"niwa-host_always-on-test-{key}"
    for key in ("state", "tools", "events", "gateway-state", "owner-devices")
}
for kind in ("github", "gitlab"):
    with open(f"gateway-{kind}.example.json") as config:
        cfg = json.load(config)
    assert not {"token_file", "repositories"} & cfg.keys()
    assert cfg["state_dir"] == "/var/lib/niwa-gateway"
    broker = cfg["broker"]
    sources = {source["name"]: source for source in cfg["sources"]}
    assert sources and all(source["kind"] == kind for source in sources.values())
    assert broker["isolation"] == "container"
    assert broker["owner_devices"]["socket"] == host["environment"]["NIWA_OWNER_DEVICE_SOCKET"]
    assert "forge" not in broker and "build" not in broker["owner_devices"]
    files = [source["token_file"] for source in sources.values()] + [broker["model_key_file"]]
    if kind == "gitlab":
        with open("gateway-gitlab-broker.example.json") as config:
            forge = json.load(config)["forge"]
        for name, policy in forge["instances"].items():
            assert policy["repositories"].keys() == policy["apply_token_files"].keys()
            assert set(policy["repositories"]) == set(sources[name]["repositories"])
            files += [policy["token_file"], *policy["apply_token_files"].values()]
    assert len(set(files)) == len(files)
    assert all(PurePosixPath(path).parent == PurePosixPath("/run/niwa-gateway") for path in files)
PY

cat > runtime <<'SH'
#!/bin/sh
if test "$1 $2 $3 $4" = 'compose exec -T always-on-test'; then
  test "$5 $6 $7" = 'sh -ec test ! -e /var/lib/niwa/inbox/.gateway && test ! -e /var/lib/niwa-gateway' || exit 11
  test ! -e shared-gateway
  exit
fi
if test "$1 $2 $3 $4" = 'compose exec -T always-on-test-gateway'; then
  shift 4
  case $1 in
    sh) test "$2" = -ec || exit 8
        script=$(printf '%s\n' "$3" | sed 's|^cd /var/lib/niwa-owner-devices$|cd registry|')
        exec sh -ec "$script" ;;
    rm) test "$2 $3" = '-f /var/lib/niwa-owner-devices/live-admission.json' || exit 9
        exec rm -f registry/live-admission.json ;;
    *) exit 10 ;;
  esac
fi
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
mkdir registry
if ./compose owner-devices always-on-test admit build https://viewer.example/ iPhone Safari; then exit 1; fi
touch shared-gateway
if ./compose owner-devices always-on-test admit build https://viewer.example iPhone Safari; then exit 1; fi
test ! -e registry/live-admission.json
rm shared-gateway
./compose owner-devices always-on-test admit build-123 https://viewer.example:8443 'iPhone "mini"' Safari
test "$(stat -c %a registry/live-admission.json)" = 600
python3 - <<'PY'
import json
with open("registry/live-admission.json") as record:
    assert json.load(record) == dict(build="build-123", viewer_origin="https://viewer.example:8443",
                                     device='iPhone "mini"', browser="Safari", result="pass")
PY
./compose owner-devices always-on-test clear-admission
test ! -e registry/live-admission.json
mkdir -p projects/private/one
test "$(./lobby-link private --host | head -n 1)" = https://example.test/host
test "$(./lobby-link private one | head -n 1)" = https://example.test/project
test "$(./lobby-link private | head -n 1)" = https://example.test/project
if ./lobby-link private two; then exit 1; fi
