# Run by sh as root in a gateway container (./update does) with the
# host's events, gateway-state and owner-device volumes mounted.  The
# gateway runs as GATEWAY_UID and shares the inbox with the Emacs host
# (HOST_UID) through HOST_GID; only the gateway mounts its private state.
set -eu
: "${GATEWAY_UID:?}" "${HOST_UID:?}" "${HOST_GID:?}"
if [ "$GATEWAY_UID" = "$HOST_UID" ]; then
  echo 'GATEWAY_UID must differ from HOST_UID' >&2
  exit 1
fi
g=$GATEWAY_UID:$HOST_GID h=$HOST_UID:$HOST_GID
own() { # MODE OWNER DIR...
  mode=$1 owner=$2
  shift 2
  mkdir -p "$@"
  chown "$owner" "$@"
  chmod "$mode" "$@"
}
cd /var/lib/niwa
# The gateway's owner-device socket sits here; it must own this directory.
own 0750 "$g" .
# Both sides publish and claim entries by rename.
own 0770 "$g" inbox inbox/tmp inbox/new inbox/cur
# Emacs writes its records and grants; the gateway reads grants by group.
own 0700 "$h" dispatcher
own 0750 "$h" grants
# The gateway writes status, receipts and sockets for Emacs to read by group,
# replacing files the shared UID wrote before.
own 0750 "$g" grants-status forge-receipts model forge
chown -R "$g" grants-status forge-receipts
if [ -d inbox/.gateway ]; then chown -R "$g" inbox/.gateway; fi
own 0700 "$g" /var/lib/niwa-gateway /var/lib/niwa-owner-devices
chown -R "$g" /var/lib/niwa-gateway /var/lib/niwa-owner-devices
# Podman chowns an empty volume to whoever mounts it next; keep it nonempty.
touch /var/lib/niwa-gateway/.owner
chown "$g" /var/lib/niwa-gateway/.owner
