#!/bin/sh
# E2: the model's commands (uid niwa) cannot read the GitHub App's key or
# tokens, and the connector's credentials are not in their environment.  Needs
# podman and a built image; stores a dummy key in a throwaway volume, no network:
#   IMAGE=localhost/niwa-host:latest test/signer-isolation.sh
set -eu
image=${IMAGE:?set IMAGE to a built niwa-host image}
d=$(mktemp -d)
p=niwa-e2-$$
fail() { echo "FAIL: $*" >&2; exit 1; }
trap 'rm -rf "$d"; podman rm -f $p >/dev/null 2>&1; podman volume rm -f $p >/dev/null 2>&1' EXIT
# A stand-in for the real helper, which needs GitHub.
mkdir -p "$d/h"
cat > "$d/h/onboarding.py" <<'PY'
import os, pwd
key = open(os.environ["NIWA_GITHUB_APP_KEY"]).read()
open(os.environ["NIWA_GITHUB_HANDOFF_DIR"] + "/bundle", "w").write("handed over")
open(os.environ["TMPDIR"] + "/scratch", "w").write("signer scratch")
print(pwd.getpwuid(os.getuid()).pw_name, key.startswith("-----BEGIN"), os.listdir(os.environ["NIWA_GITHUB_APP_DIR"]))
PY
chmod -R a+rX "$d"
podman run -d --name $p --network none --userns=keep-id -v $p:/var/lib/niwa-github \
  -v "$d/h":/src/niwa/connectors/github/connector:ro \
  --entrypoint sleep "$image" 300 >/dev/null
# Dummy credentials stored exactly as ./github-app stores them.
openssl genrsa 2048 2>/dev/null | podman exec -i -u root $p sh -euc '
  d=/var/lib/niwa-github; umask 077; cat > $d/key.pem; mkdir -p $d/tokens
  echo secret-token > $d/tokens/owner-repo.json
  echo NIWA_GITHUB_APP_CLIENT_ID=dummy > $d/app.env; chmod 644 $d/app.env
  chown -R niwa-app:niwa $d'
as_model() { podman exec -u niwa $p sh -c "$1"; }
[ "$(as_model 'id -un')" = niwa ] || fail 'the model does not run as niwa'
for f in key.pem tokens tokens/owner-repo.json; do
  as_model "cat /var/lib/niwa-github/$f" >/dev/null 2>&1 && fail "the model reads $f"
done
as_model 'ls /var/lib/niwa-github/tokens' >/dev/null 2>&1 && fail 'the model lists tokens'
as_model 'env' | grep -q -i -E 'GITHUB|APP_KEY|TOKEN|PEM' && fail 'connector credentials in the environment'
# niwa may start only the two helper modes as the signer, and nothing else.
as_model 'sudo -n -u niwa-app id' >/dev/null 2>&1 && fail 'niwa runs arbitrary commands as the signer'
as_model 'sudo -n -u root id' >/dev/null 2>&1 && fail 'niwa runs commands as root'
# Control: through sudo the helper runs as the account that does read the key.
[ "$(as_model 'sudo -n -u niwa-app /opt/niwa-app/signer onboarding')" = "niwa-app True ['owner-repo.json']" ] ||
  fail 'control: the signer helper does not run as niwa-app with the key'
as_model 'cat /var/lib/niwa-github/tmp/scratch' >/dev/null 2>&1 && fail 'niwa reads the signer scratch space'
# Handoff: the signer's file is readable by niwa (0644), niwa can clear it, and its scratch stays private.
[ "$(as_model 'cat /var/lib/niwa-handoff/bundle; stat -c %a /var/lib/niwa-handoff/bundle')" = "handed over644" ] || fail 'niwa cannot read a handed-over file'
as_model 'rm /var/lib/niwa-handoff/bundle' || fail 'niwa cannot clean the handoff directory'
echo ok
