#!/bin/sh
# Run with sh tests/gateway-isolation.sh (rootless Podman, offline).
# Applies gateway-volumes.sh to a volume laid out by the old shared uid,
# then checks that the Emacs uid cannot write the gateway's private state
# while both still share the inbox, grants and status by group.
set -eu
cd "$(dirname "$0")/.."
image=docker.io/library/alpine:3.23 # Dockerfile.gateway's runtime base
podman image exists "$image" || { echo "Pull $image first" >&2; exit 1; }
h=$(id -u) hg=$(id -g) g=10001
v=niwa-isolation-test-$$
trap 'podman volume rm -f "$v-events" "$v-state" "$v-devices" >/dev/null' EXIT
events="-v $v-events:/var/lib/niwa"
state="-v $v-state:/var/lib/niwa-gateway"
as() { # USER MOUNTS SCRIPT
  podman run --rm --network none --userns=keep-id --user "$1" $2 "$image" sh -ec "$3"
}

# Before: Emacs and gateway shared one uid; private state sat in the inbox.
as "$h:$hg" "$events" '
  cd /var/lib/niwa
  mkdir -p inbox/new inbox/cur inbox/.gateway grants grants-status dispatcher
  echo {} > inbox/.gateway/ledger.json
  echo {} > grants-status/old.json'

podman run --rm --network none --userns=keep-id --user 0 $events $state \
  -v "$v-devices:/var/lib/niwa-owner-devices" \
  -v "$PWD/gateway-volumes.sh:/opt/gateway-volumes.sh:ro" \
  -e GATEWAY_UID=$g -e HOST_UID="$h" -e HOST_GID="$hg" "$image" sh /opt/gateway-volumes.sh

# The gateway writes its state and publishes an entry and status for Emacs.
as "$g:$hg" "$events $state" '
  echo {} > /var/lib/niwa-gateway/ledger.json
  cd /var/lib/niwa
  mkdir -p -m 0750 model
  echo {} > inbox/tmp/e.json && chmod 0640 inbox/tmp/e.json && mv inbox/tmp/e.json inbox/new/
  echo {} > grants-status/old.json && chmod 0640 grants-status/old.json
  mv inbox/.gateway/ledger.json inbox/.gateway/moved.json'

# Emacs claims and reads shared files and writes grants, even with the
# private volume mounted, which compose never does, it cannot change it.
as "$h:$hg" "$events $state" '
  cd /var/lib/niwa
  mv inbox/new/e.json inbox/cur/ && cat inbox/cur/e.json grants-status/old.json >/dev/null
  rm inbox/cur/e.json
  test -x model
  echo {} > grants/g.json && chmod 0640 grants/g.json
  echo {} > dispatcher/record
  for attempt in "touch /var/lib/niwa-gateway/x" "mkdir /var/lib/niwa-gateway/d" \
      "rm -f /var/lib/niwa-gateway/ledger.json" "mv /var/lib/niwa-gateway/.owner /var/lib/niwa-gateway/y" \
      "echo {} > /var/lib/niwa-gateway/ledger.json" "chmod 0777 /var/lib/niwa-gateway" \
      "echo {} > grants-status/old.json" "touch inbox/.gateway/forged.json" \
      "touch owner-device.sock"; do
    if sh -c "$attempt" 2>/dev/null; then echo "Emacs could: $attempt" >&2; exit 1; fi
  done'

as "$g:$hg" "$events" 'cat /var/lib/niwa/grants/g.json >/dev/null'
echo 'gateway isolation: ok'
