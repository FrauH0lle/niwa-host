#!/bin/bash
# Disposable local rehearsal of a fresh host: two isolated hosts from a built
# image, fresh state and projects, no network, no real home, git or
# credentials mounted.  Not part of the offline tests; needs podman:
#   REHEARSAL_IMAGE=localhost/niwa-host-rehearsal:x test/rehearsal.sh
# NIWA_HOST_LOBBY=0 rehearses a host without the lobby (default 1).
# NIWA_SRC (default ../niwa.el) and GPTEL_SRC (default ~/gptel) are copied
# (files only: tracked ones plus untracked top-level *.el, which is where new
# niwa modules appear) and compiled by the image, never in place.
# Links are compared by hash and never printed.  KEEP=1 leaves the rehearsal.
set -euo pipefail
src=$(cd "$(dirname "$0")/.." && pwd)
image=${REHEARSAL_IMAGE:?set REHEARSAL_IMAGE to a built niwa-host image}
niwa=${NIWA_SRC:-$src/../niwa.el} gptel=${GPTEL_SRC:-$HOME/gptel}
lobby=${NIWA_HOST_LOBBY:-1}
w=$(mktemp -d "${TMPDIR:-/tmp}/niwa-host-rehearsal.XXXXXX")
touch "$w/.rehearsal"
p=niwa-rh-${w##*.}
fail() { echo "FAIL: $*" >&2; exit 1; }
cleanup() {
  [ -z "${KEEP:-}" ] || { echo "kept $w ($p-*)"; return 0; }
  # Only what this run made: its own marked directory and prefixed volumes.
  [ -e "$w/.rehearsal" ] || return 0
  (cd "$w" && ./compose down -v >/dev/null 2>&1) || true
  podman volume ls -q | grep "^$p-" | xargs -r podman volume rm -f >/dev/null 2>&1 || true
  chmod -R u+rwX "$w" 2>/dev/null; rm -rf "$w"
}
trap cleanup EXIT

# Kit files only; the .env carries a stub relay and no credentials.
cd "$src"
cp common.sh compose lobby-link github-app init.el profile.sh "$w/"
# Unique names and volumes, no host network (nothing listens or connects).
sed -e "s|localhost/niwa-host:latest|$image|" -e "s|niwa-host_|$p-|" \
    -e "s|container_name: niwa-|container_name: $p-|" \
    -e 's|network_mode: host|network_mode: none|' compose.yaml > "$w/compose.yaml"
cd "$w"
# `niwa-HOST` in the scripts is `$p-HOST' here.
cat > rt <<EOF
#!/bin/sh
n=\$#
while [ \$n -gt 0 ]; do
  a=\$1; shift; n=\$((n - 1))
  case \$a in niwa-*) a=$p-\${a#niwa-} ;; esac
  set -- "\$@" "\$a"
done
exec podman "\$@"
EOF
chmod +x rt
printf 'CONTAINER=./rt\nCOMPOSE_PROJECT_NAME=%s\nHOST_UID=%s\nNIWA_HOST_LOBBY=%s\nNIWA_RELAY_URL=ws://127.0.0.1:1\nNIWA_RELAY_HOST_TOKEN=stub\n' \
  "$p" "$(id -u)" "$lobby" > .env

# Source copies: files only, compiled by the image with no network.
mkdir -p src/niwa src/gptel
copy_files() { # tracked files, then untracked top-level *.el, that exist
  git ls-files -z
  git ls-files -z -o --exclude-standard -- ':(glob)*.el'
}
(cd "$niwa" && copy_files | grep -zv '^\(\.niwa\|\.scratch\|\.agents\)/' |
   while IFS= read -r -d '' f; do [ -e "$f" ] && printf '%s\0' "$f"; done |
   tar --null -T - -c) | tar -x -C src/niwa
(cd "$gptel" && git archive HEAD) | tar -x -C src/gptel
podman run --rm --network none --userns=keep-id -v "$w/src:/src" \
  --entrypoint emacs "$image" --batch -l /opt/compile.el >compile.log 2>&1 ||
  { tail -5 compile.log >&2; fail "compiling the source copies (KEEP=1 keeps compile.log)"; }

./compose up -d >up.log 2>&1 || { tail -5 up.log >&2; fail 'compose up'; }
ec() { podman exec "$p-$1" emacsclient -s niwa -e "$2" 2>&1; }
wait_for() { # HOST ELISP: wait for a daemon that answers it with t
  local i=0
  until [ "$(ec "$1" "$2")" = t ]; do
    i=$((i + 1)); [ $i -lt 60 ] || fail "$1: $2 never answered t"
    sleep 2
  done
}
# The owner link's hash.  Taken in steps, so a failing ./lobby-link or a link
# of the wrong shape fails here instead of hashing to the same empty value.
link_hash() { # HOST
  local out link
  out=$(./lobby-link "$1") || fail "lobby-link $1"
  link=${out%%$'\n'*}
  case $link in http*'#'?*) ;; *) fail "lobby-link $1 printed no link" ;; esac
  printf %s "$link" | sha256sum | cut -c1-12
}
# What a fresh host and each restart must show, without any sign-in.
check() { # HOST
  local h=$1 ws=
  [ "$(ec "$h" "(progn (require 'niwa-claude-code) (null (niwa-claude-code-unavailable-reason)))")" = t ] ||
    fail "$h: Claude runtime not ready: $(ec "$h" "(niwa-claude-code-unavailable-reason)")"
  [ "$(ec "$h" '(and (niwa-claude-code--version (shell-command-to-string "claude --version") niwa-claude-code--cli-version) (niwa-claude-code--version (shell-command-to-string "claude-agent-acp --version") niwa-claude-code--adapter-version) t)')" = t ] ||
    fail "$h: Claude CLI or adapter below niwa's minimum"
  # Each host's git configuration is its own, read-only.
  podman inspect -f '{{range .Mounts}}{{if eq .Destination "/home/niwa/.config/git"}}{{.Source}} {{.RW}}{{end}}{{end}}' "$p-$h" |
    grep -qx "$w/git/$h false" || fail "$h: git mount is not its own read-only git/$h"
  if [ "$lobby" = 1 ]; then
    [ "$(ec "$h" '(and niwa-host--hosted-models niwa-model-defaults-hosted (eq niwa-launch-default-preset (quote niwa-implement)) t)')" = t ] ||
      fail "$h: hosted model settings missing"
    # The directory identity (device, inode) recorded at creation still matches.
    for ws in Personal Second; do
      [ "$(ec "$h" "(and (niwa-collaboration-host-managed-p (niwa-workspace-for-directory \"/projects/$ws\")) t)")" = t ] ||
        fail "$h: $ws no longer recognised as host-managed"
    done
  else
    [ "$(ec "$h" '(and (null niwa-host--hosted-models) (not (bound-and-true-p niwa-collaboration-host--room)))')" = t ] || fail "$h: hosted without the flag"
  fi
}

for h in private public; do wait_for $h '(featurep (quote niwa))'; done
# Per-instance paths: each host has its own projects, state and tools, and
# nothing is mounted from outside the rehearsal.
for h in private public; do
  podman inspect -f '{{range .Mounts}}{{.Source}}{{"\n"}}{{end}}' "$p-$h" > "mounts.$h"
  grep -q "^$w/projects/$h$" "mounts.$h" || fail "$h projects mount"
  if grep -v -e "^$w/" -e "/volumes/$p-" "mounts.$h" | grep -q .; then
    fail "$h mounts something outside the rehearsal"; fi
  podman inspect -f '{{range .Mounts}}{{if .RW}}{{.Source}}{{"\n"}}{{end}}{{end}}' "$p-$h" > "rw.$h"
done
# Read-only mounts (src, init.el, git) are shared on purpose; nothing writable is.
[ "$(cat rw.private rw.public | sort | uniq -d | wc -l)" = 0 ] || fail 'hosts share a writable mount'

if [ "$lobby" = 1 ]; then
  for h in private public; do
    wait_for $h '(file-directory-p "/projects/Personal")'
    [ -d "projects/$h/Personal" ] || fail "$h: Personal not on the host side"
    [ "$(ec $h '(and (niwa-collaboration-host-create "Second") t)')" = t ] || fail "$h: second workspace"
    check $h
  done
  [ -d projects/private/Second ] && [ ! -d projects/public/Personal/Second ] || fail 'workspace layout'
  a=$(link_hash private)
  # Restart, then recreate: same state volume, same workspaces, same link.
  ./compose restart >/dev/null 2>&1
  for h in private public; do wait_for $h '(featurep (quote niwa))'; check $h; done
  [ "$(link_hash private)" = "$a" ] || fail 'link changed after restart'
  ./compose down >/dev/null 2>&1; ./compose up -d >/dev/null 2>&1
  for h in private public; do wait_for $h '(featurep (quote niwa))'; check $h; done
  [ "$(link_hash private)" = "$a" ] || fail 'link changed after recreate'
  [ -d projects/private/Second ] && [ -d projects/private/Personal ] || fail 'workspaces lost'
  [ "$(link_hash public)" != "$a" ] || fail 'hosts share a link'
  # Test the login shell used by ordinary project commands, not the build shell.
  podman exec -w /projects/Second "$p-private" bash -lc '
    set -e
    test "$XDG_CONFIG_HOME" = /projects/Second/.xdg/config
    test "$XDG_DATA_HOME" = /projects/Second/.xdg/share
    test "$XDG_STATE_HOME" = /projects/Second/.xdg/state
    test "$XDG_CACHE_HOME" = /projects/Second/.xdg/cache
    for tool in pandoc uv npm micromamba; do "$tool" --version >/dev/null; done
  ' || fail 'project login shell or research tools'
  # Reuse the enrollment and workspace volumes while disabling the host page.
  for lobby in 0 1; do
    ./compose down >/dev/null 2>&1
    sed -i "s/^NIWA_HOST_LOBBY=.*/NIWA_HOST_LOBBY=$lobby/" .env
    ./compose up -d >/dev/null 2>&1
    for h in private public; do
      wait_for "$h" '(featurep (quote niwa))'
      check "$h"
      [ "$(ec "$h" '(and (file-exists-p (expand-file-name "host-lobby.eld" niwa-user-dir)) (= 2 (hash-table-count niwa-collaboration-lobby--lobbies)))')" = t ] || fail "$h: lost enrollment or workspace lobbies"
    done
  done
  [ "$(link_hash private)" = "$a" ] || fail 'link changed after disabling and re-enabling host'
  # A dummy GitHub App on private only (nothing real, no network).  The
  # helper is then configured there, and the daemon's own uid, which is also the
  # model's, can open neither the key nor the tokens, nor see them in its environment.
  openssl genrsa 2048 2>/dev/null | ./github-app private dummyclientid >/dev/null || fail 'github-app'
  podman exec -u root "$p-private" sh -c 'echo t > /var/lib/niwa-github/tokens/o-r.json; chown niwa-app:niwa /var/lib/niwa-github/tokens/o-r.json'
  ./compose restart >/dev/null 2>&1
  for h in private public; do wait_for $h '(featurep (quote niwa))'; check $h; done
  [ "$(ec private '(and niwa-github-onboarding-command t)')" = t ] || fail 'private: GitHub helper not configured'
  [ "$(ec public '(bound-and-true-p niwa-github-onboarding-command)')" = nil ] || fail 'public: GitHub helper configured without an App'
  [ "$(ec private '(list (file-readable-p "/var/lib/niwa-github/key.pem") (file-readable-p "/var/lib/niwa-github/tokens/o-r.json") (file-accessible-directory-p "/var/lib/niwa-github/tokens") (seq-filter (lambda (e) (string-match-p "GITHUB\\|APP_KEY\\|PEM\\|TOKEN=" e)) process-environment))')" = '(nil nil nil nil)' ] ||
    fail 'private: the daemon uid reaches the App key or tokens'
  podman exec -u niwa "$p-private" sh -c 'cat /var/lib/niwa-github/key.pem; ls /var/lib/niwa-github/tokens' >/dev/null 2>&1 && fail 'private: a task shell reads the App key or tokens'
  # The installed connector runs as the signer: its process is niwa-app, and the
  # task shell still reaches no token after it started.
  grep -q '/opt/niwa-app/signer","connector' <(podman exec "$p-private" cat /home/niwa/.emacs.d/niwa/connectors/github/niwa-connector.json) ||
    fail 'private: the GitHub connector is not wrapped to run as the signer'
  ec private '(let ((v (make-hash-table :test (quote equal)))) (puthash "repository" "o/r" v) (niwa-connector-start (niwa-workspace-for-directory "/projects/Personal") "e2" (niwa-connector-read-package (niwa-connector--installed-root "github")) v) t)' >/dev/null
  for i in $(seq 20); do
    [ "$(podman exec "$p-private" ps -eo user:20,args | awk '$2 == "python3" && /connector\/main.py/ {print $1}' | head -1)" = niwa-app ] && break
    [ "$i" -lt 20 ] || fail 'private: the running GitHub connector is not uid niwa-app'; sleep 1
  done
  podman exec -u niwa "$p-private" sh -c 'cat /var/lib/niwa-github/tokens/o-r.json; ls /var/lib/niwa-github/tokens' >/dev/null 2>&1 &&
    fail 'private: a task shell reads the tokens while the connector runs'
  ec private '(progn (niwa-connector-stop (niwa-workspace-for-directory "/projects/Personal") "e2") t)' >/dev/null
  # Two owners: the other host has no App files, no workspace of this one, its own link.
  podman exec "$p-private" touch /projects/Personal/only-private
  podman exec "$p-public" sh -c 'test ! -e /var/lib/niwa-github/key.pem && test ! -e /projects/Personal/only-private && test -z "$(ls /var/lib/niwa-github/tokens 2>/dev/null)"' ||
    fail 'public sees private files'
  [ "$(link_hash private)" = "$a" ] && [ "$(link_hash public)" != "$a" ] || fail 'owner links changed or shared after the App was added'
  # Rotation replaces one host's owner link only; its workspaces stay.
  b=$(link_hash public)
  ./lobby-link private --rotate >/dev/null || fail 'rotate'
  for h in private public; do wait_for $h '(featurep (quote niwa))'; check $h; done
  [ "$(link_hash private)" != "$a" ] && [ "$(link_hash public)" = "$b" ] || fail 'rotation did not replace only private link'
  [ -e projects/private/Personal/only-private ] || fail 'rotation lost a workspace'
else
  for h in private public; do check $h; done
fi
echo ok
