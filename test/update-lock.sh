#!/bin/sh
# No live runtime: exercise the first compose call, then stop at argument parsing.
set -eu
cd "$(dirname "$0")/.."
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
cp update common.sh "$dir/"
cd "$dir"
echo 'CONTAINER=./runtime' > .env
cat > runtime <<'EOF'
#!/bin/sh
set -eu
test "$*" = 'compose config --services'
if flock -n .update.lock true; then exit 2; fi
test ! -e /proc/self/fd/9
touch checked
EOF
chmod +x runtime
if ./update --invalid 2>log; then exit 1; fi
test -e checked
grep -q 'usage:' log
if flock -n .update.lock ./update --invalid 2>log; then exit 1; fi
grep -q 'Another update is running' log
