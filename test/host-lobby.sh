#!/bin/sh
# No live runtime: NIWA_HOST_LOBBY is opt-in, ./lobby-link HOST prints the
# host's owner link, and the projects directory is writable by the container.
set -eu
src=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
cp "$src/common.sh" "$src/lobby-link" "$dir/"
cd "$dir"
uid=$(id -u)
printf 'CONTAINER=./runtime\nHOST_UID=%s\nPRIVATE_PROJECTS=./projects/private\n' "$uid" > .env
# Answers nil for the first $FAKE_NIL host-start calls, then a link; logs the
# elisp it was asked to evaluate.
cat > runtime <<'EOF'
#!/bin/sh
case "$*" in
  'compose config --services') echo private; exit 0 ;;
  'exec niwa-private emacsclient -s niwa -e '*) ;;
  *) exit 2 ;;
esac
shift 6
echo "$1" >> calls
case $1 in
  *host-start*) n=$(cat count 2>/dev/null || echo 0); echo $((n + 1)) > count
                [ "$n" -lt "${FAKE_NIL:-0}" ] && echo nil || echo '"https://lobby.test/host-owner"' ;;
  *) echo '"https://lobby.test/project-owner"' ;;
esac
EOF
chmod +x runtime
cat > prep <<'EOF'
#!/bin/sh
. ./common.sh
prepare_mounts
EOF
chmod +x prep

# Default: nothing is created or changed.
./prep
[ ! -e projects ] || fail 'unset flag created projects/'

# Invalid values are rejected.
printf 'NIWA_HOST_LOBBY=yes\n' >> .env
if ./prep 2>err; then fail 'invalid flag accepted'; fi
grep -q 'must be 1' err
sed -i '$d' .env

# Opted in: the projects directory exists, owned by the container's user.
printf 'NIWA_HOST_LOBBY=1\n' >> .env
./prep
[ -w projects/private ] && [ "$(stat -c %u projects/private)" = "$uid" ] \
  || fail 'projects/private not writable by HOST_UID'
sed -i "s/^HOST_UID=.*/HOST_UID=$((uid + 1))/" .env
if ./prep 2>err; then fail 'foreign HOST_UID accepted'; fi
grep -q 'must be writable' err
sed -i "s/^HOST_UID=.*/HOST_UID=$uid/" .env

# ./lobby-link HOST with no project asks the host for its owner link,
# waiting while the daemon has none yet.
rm -f calls count
[ "$(FAKE_NIL=1 NIWA_LOBBY_LINK_TRIES=3 ./lobby-link private | head -n1)" = https://lobby.test/host-owner ] \
  || fail 'host link not printed'
[ "$(grep -c host-start calls)" = 2 ] || fail 'did not retry once'
grep -q '(plist-get (niwa-collaboration-host-start) :link-owner)' calls
if FAKE_NIL=9 NIWA_LOBBY_LINK_TRIES=1 ./lobby-link private 2>err; then fail 'no link accepted'; fi
grep -q 'no lobby link yet' err

# A named project, and a host without the flag, use the project lobby.
rm -f calls
[ "$(./lobby-link private notes | head -n1)" = https://lobby.test/project-owner ] || fail 'project link'
grep -q 'lobby-start "/projects/notes"' calls
sed -i '/^NIWA_HOST_LOBBY=/d' .env
mkdir -p projects/private/only
rm -f calls
[ "$(./lobby-link private | head -n1)" = https://lobby.test/project-owner ] || fail 'single-project link'
grep -q 'lobby-start "/projects/only"' calls
if grep -q host-start calls; then fail 'host-start without the flag'; fi

# ./setup and ./deploy reject a value that is not 0 or 1 before doing anything.
cd "$src"
if NIWA_HOST_LOBBY=2 ./deploy invalid.test 2>"$dir/err"; then fail 'deploy accepted 2'; fi
grep -q 'must be 0 or 1' "$dir/err"
grep -q "0|1) set_env NIWA_HOST_LOBBY" setup
echo ok
