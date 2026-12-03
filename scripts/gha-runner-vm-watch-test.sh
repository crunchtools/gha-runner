#!/bin/bash
# Tests for the per-job wall-clock cap (a2192) and the idle watchdog (a2211) in
# deploy/exedore/gha-runner-vm:
# its watch() function lifted out of the script and run against a fake serial
# console, with a stub pkill first on PATH that logs every call. A job past the
# cap is killed and leaves the err-priority marker Nagios alerts on; a slot
# that takes no job inside the idle limit is killed with a warning; an idle
# runner inside that limit, or a job inside the cap, is left alone; the watcher
# outlives nothing.
set -euo pipefail

src=$(cd "$(dirname "$0")/.." && pwd)/deploy/exedore/gha-runner-vm
failures=0
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
sed -n '/^watch() {$/,/^}$/p' "$src" > "$root/watch.sh"
grep -q 'pkill' "$root/watch.sh" || { echo "FAIL: no watch() in $src" >&2; exit 1; }
mkdir -p "$root/bin"
cat > "$root/bin/pkill" <<'STUB'
#!/bin/bash
echo "$*" >> "$CALLS"
STUB
chmod +x "$root/bin/pkill"

fail() { echo "FAIL [$case]: $*" >&2; failures=$((failures + 1)); }

# run MINUTES SECONDS [IDLE] -- a watcher as the launcher would start it, given
# SECONDS to act; the launcher "exits" at the end and the watcher must follow.
run() {
  PATH="$root/bin:$PATH" CALLS="$t/calls" RUN="$t" N=1 VMUID=2151 \
    GHA_JOB_MAX_MINUTES=$1 GHA_IDLE_MAX_MINUTES=${3:-120} timeout 30 bash -c '. "$0"; watch & sleep "$1"; echo "$!" > "$RUN/pid"' \
    "$root/watch.sh" "$2" 2>"$t/err" || true
}
setup() { case=$1; t=$(mktemp -d -p "$root"); : > "$t/calls"; : > "$t/console"; }

setup "a job past the cap is killed and logged at err priority"
printf 'boot noise\r\n2026-12-02 12:00:00Z: Running job: build (a)\r\n' > "$t/console"
run 0 7
[ "$(cat "$t/calls")" = "-KILL -u 2151" ] || fail "pkill calls: $(cat "$t/calls")"
grep -qx "<3>gha-runner-vm: job cap exceeded: slot 1 ran 'build (a)' past 0m; killed its VM" "$t/err" \
  || fail "no marker: $(cat "$t/err")"

setup "a job inside the cap is left alone"
echo '2026-12-02 12:00:00Z: Running job: build' > "$t/console"
run 90 7
[ -s "$t/calls" ] && fail "pkill called"
grep -q "slot 1 took job 'build'; cap 90m" "$t/err" || fail "job start not logged: $(cat "$t/err")"

setup "an idle runner has no cap"
echo 'Listening for Jobs' > "$t/console"
run 0 7
[ -s "$t/calls" ] && fail "pkill called"
grep -q 'cap exceeded' "$t/err" && fail "marker logged"

setup "a slot that takes no job inside the idle limit is killed with a warning"
echo 'Listening for Jobs' > "$t/console"
run 90 7 0
[ "$(cat "$t/calls")" = "-KILL -u 2151" ] || fail "pkill calls: $(cat "$t/calls")"
grep -qx "<4>gha-runner-vm: idle watchdog: slot 1 took no job in 0m; killed its VM" "$t/err" \
  || fail "no marker: $(cat "$t/err")"
grep -q 'cap exceeded' "$t/err" && fail "job cap marker logged"

setup "a slot that never boots is killed by the idle watchdog too"
rm "$t/console"
run 90 7 0
[ "$(cat "$t/calls")" = "-KILL -u 2151" ] || fail "pkill calls: $(cat "$t/calls")"

setup "a slot that took a job is past the idle watchdog"
echo '2026-12-02 12:00:00Z: Running job: build' > "$t/console"
run 90 7 0
[ -s "$t/calls" ] && fail "pkill called"
grep -q 'idle watchdog' "$t/err" && fail "idle marker logged"

setup "the watcher ends once the launcher has gone"
run 90 1
pid=$(cat "$t/pid")
for _ in $(seq 8); do kill -0 "$pid" 2>/dev/null || break; sleep 1; done
kill -0 "$pid" 2>/dev/null && { fail "watcher $pid still running"; kill "$pid"; }

[ "$failures" -eq 0 ] && echo PASS || { echo "$failures failure(s)" >&2; exit 1; }
