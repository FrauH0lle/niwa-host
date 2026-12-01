#!/bin/sh
# Run with sh tests/setup-time-zone.sh on a Linux machine with tzdata.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin" "$tmp/host"
cp "$root/setup" "$tmp/host/"
export TEST_HOME="$tmp" REAL_AWK="$(command -v awk)"

# Do not provision system users, services, packages or containers.
cat > "$tmp/bin/stub" <<'EOF'
#!/bin/sh
case ${0##*/} in
  id) echo 0 ;;
  getent) printf 'niwa:x:0:0::%s:/bin/sh\n' "$TEST_HOME" ;;
  awk) case "$*" in */etc/subuid|*/etc/subgid) exit 0 ;; esac
       exec "$REAL_AWK" "$@" ;;
  docker) exit 1 ;;
esac
EOF
chmod +x "$tmp/bin/stub"
for cmd in apt-get id getent awk chown install loginctl systemctl runuser docker; do
  ln -s stub "$tmp/bin/$cmd"
done
printf '#!/bin/sh\nexit 42\n' > "$tmp/host/update"
chmod +x "$tmp/host/update"

run_setup() {
  printf 'NIWA_RELAY_HOST_TOKEN=test\n%s\n' "$1" > "$tmp/host/.env"
  status=0
  TZ=Etc/UTC PATH="$tmp/bin:$PATH" "$tmp/host/setup" </dev/null > "$tmp/log" 2>&1 || status=$?
  if [ "$status" -ne "$2" ]; then
    cat "$tmp/log" >&2
    printf 'setup with %s: expected exit %s, got %s\n' "$1" "$2" "$status" >&2
    exit 1
  fi
}

run_setup '' 1
grep -q 'set TZ in .* to your IANA time zone' "$tmp/log"
run_setup 'TZ=' 1
grep -q 'set TZ in .* to your IANA time zone' "$tmp/log"
for zone in Europe/Berln /Europe/Berlin Europe/../Europe/Berlin CET-1 zone.tab posixrules; do
  run_setup "TZ=$zone" 1
  grep -Fq "unknown IANA time zone '$zone'" "$tmp/log"
done
run_setup "TZ='Europe/Berlin'" 42
grep -qx 'TZ=Europe/Berlin' "$tmp/host/.env"
run_setup 'TZ=UTC' 42
run_setup "TZ='Europe/Berlin
'" 1
grep -q 'unknown IANA time zone' "$tmp/log"
