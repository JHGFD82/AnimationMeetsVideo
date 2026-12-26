#!/bin/bash
# Runs `swift test` and decides for itself whether the run passed, rather
# than taking the test process's exit status on its word: a run once
# ended early, without a summary, and exited 0 with failures printed and
# tests never run (code-review-notes.md, F2).
#
# A run passes only when the log holds Swift Testing's summary saying it
# passed, at least MIN_TESTS tests ran, and every suite in REQUIRED_SUITES
# finished without being skipped. A run in which no test finishes for
# STALL_SECONDS, or, before the first test has finished, nothing is
# written for FIRST_STALL_SECONDS (the build, or a first test that never
# ends: F148), is taken for a hang: every test process's threads are
# sampled, the tests left unfinished, the event lock's holder, whether
# the main actor still answers and the front app listed before it is
# stopped (F4), so the hang can
# be diagnosed rather than only rerun. Only the processes this run started
# are sampled and stopped. A run with a test that legitimately takes long
# (a benchmark) wants a larger STALL_SECONDS. Everything is kept in LOG_DIR.
#
# The Mac is kept awake while it runs, its display too (`caffeinate -d
# -i -s`; a closed lid on battery sleeps it regardless): a display left
# to sleep locks the screen, where the event tests can't take the key
# window and the suites that play through a real output time out, so the
# run hangs (F5, 2026-12-02). If it sleeps all the same, the run's
# waits and timings meant nothing: a run that the Mac slept through and
# that didn't pass is stopped and started again, at most SLEEP_RESTARTS
# times (3), each with its own log (F151). SLEEP_MARK_FILE stands in for
# `sysctl kern.sleeptime`, the time of the last sleep, to try that.
#
# The run also stops, unsampled, when it is sent TERM, HUP or INT, or
# when whatever started it has gone (a commit hook stopped at its
# timeout), so no test process outlives its caller. A passing run writes
# PASS into AMV_VERDICT_FILE when that is set: the commit hook takes only
# that as a pass, so a run that ends any other way blocks the commit
# (F150).
#
# Usage: scripts/run-tests.sh [swift test arguments…]
#   MIN_TESTS=2700 REQUIRED_SUITES="ProjectStoreTests,LoopBarInteractionTests" \
#   STALL_SECONDS=90 LOG_DIR=build/test-logs UI_EVENTS=1 scripts/run-tests.sh
# Without arguments it runs the suite as CI does, eight tests at a time.
set -u

cd "$(dirname "$0")/.."
min_tests="${MIN_TESTS:-1}"
required="${REQUIRED_SUITES:-}"
stall="${STALL_SECONDS:-120}"
first_stall="${FIRST_STALL_SECONDS:-300}"
log_dir="${LOG_DIR:-build/test-logs}"
mkdir -p "$log_dir"
sleep_restarts="${SLEEP_RESTARTS:-3}"

if [ "$#" -eq 0 ]; then
    set -- --experimental-maximum-parallelization-width 8
fi

parent=$PPID
command -v caffeinate >/dev/null 2>&1 && caffeinate -d -i -s -w $$ >/dev/null 2>&1 &

# When the Mac last went to sleep; a change means it slept since.
sleep_mark() {
    if [ -n "${SLEEP_MARK_FILE:-}" ]; then
        cat "$SLEEP_MARK_FILE" 2>/dev/null
    else
        sysctl -n kern.sleeptime 2>/dev/null
    fi
}

# Every process this run started, below its `swift test`: only these are
# sampled and stopped, never another session's or worktree's test run,
# which a match by name (`pkill -f swiftpm-testing-helper`) would take too.
descendants() {
    local pid
    for pid in $(pgrep -P "$1"); do
        echo "$pid"
        descendants "$pid"
    done
}

# Deepest first, then the run itself; nothing outside this run.
runner=
stop_run() {
    local pid
    [ -n "$runner" ] || return
    for pid in $(descendants "$runner" | sort -rn); do kill "$pid" 2>/dev/null; done
    kill "$runner" 2>/dev/null
}
trap 'echo "run-tests: stopped by a signal; the run is stopped too" >&2; stop_run; exit 2' TERM HUP INT

# The log without the terminal's carriage returns, its colors or the
# `^D` that `script` echoes.
plain_log() {
    tr -d '\r' < "$log" | sed -e 's/\x1b\[[0-9;]*m//g' -e $'1s/^\\^D\b\b//'
}

# The watchdog: progress is a test or suite finishing. Before the first
# has, it is any line written (the build's steps, tests starting), but
# the main actor's watch: its reports would keep a hung run going.
# grep -c prints 0 itself when nothing matches (and fails), so no fallback
# is printed after it; only a log not yet written gives nothing.
finished() {
    local count
    count=$(grep -cE '(Test|Suite) .* (passed|failed|skipped)' "$log" 2>/dev/null)
    echo "${count:-0}"
}
written() {
    local count
    count=$(grep -vc 'MainActorWatch: ' "$log" 2>/dev/null)
    echo "${count:-0}"
}

restarts=0
while :; do
    stamp="$(date +%Y%m%d-%H%M%S)"
    log="$log_dir/run-$stamp.log"
    clean="$log_dir/run-$stamp.txt"
    echo "run-tests: swift test $* (log: $log)"
    # The main actor's watch (`MainActorWatch`) runs only when asked.
    # Under a pseudo-terminal (`script`), so the build's and the tests' output
    # is written line by line as it comes: into a plain file it was held in
    # their buffers, and a run hung after 20 tests had passed had an empty
    # log (F148). `script` needs a stdin it can read, and echoes the end of
    # it as a `^D` at the log's start; the terminal adds a `\r` to each line.
    # NO_COLOR and TERM=dumb keep colors and the build's progress redraws out.
    # Appended to, so the lines the watchdog adds aren't written over.
    : > "$log"
    # The log is written to until the end; this says when the run began, so
    # an earlier run's crash report isn't taken for this one's.
    began="$log_dir/.began-$stamp"
    : > "$began"
    slept_from=$(sleep_mark)
    NO_COLOR=1 TERM=dumb AMV_WATCH_MAIN_ACTOR=1 \
        script -q /dev/null swift test "$@" < /dev/null >> "$log" 2>&1 &
    runner=$!

    last_progress=-1
    last_change=$SECONDS
    hung=0
    orphaned=0
    slept=0
    while kill -0 "$runner" 2>/dev/null; do
        sleep 5
        count=$(finished)
        if [ "$count" -gt 0 ]; then
            progress="finished $count"
            limit=$stall
            what="no test finished for ${stall} s"
        else
            progress="written $(written)"
            limit=$first_stall
            what="no test finished and nothing was written for ${first_stall} s"
        fi
        if [ "$progress" != "$last_progress" ]; then
            last_progress=$progress
            last_change=$SECONDS
        fi
        if ! kill -0 "$parent" 2>/dev/null; then
            orphaned=1
            echo "run-tests: whatever started the run has gone; stopping it" >> "$log"
            stop_run
            break
        fi
        # Before the stall: a wake jumps the wall clock past it.
        if [ "$(sleep_mark)" != "$slept_from" ]; then
            slept=1
            echo "run-tests: the Mac slept during the run; stopping it" >> "$log"
            stop_run
            break
        fi
        if [ $((SECONDS - last_change)) -ge "$limit" ]; then
            hung=1
            echo "run-tests: $what; sampling before stopping it"
            own=$(descendants "$runner")
            for pid in $own; do
                ps -o pid,ppid,etime,%cpu,rss,state,command -p "$pid" >> "$log_dir/hang-$stamp-processes.txt"
                case "$(ps -o command= -p "$pid")" in
                    *swiftpm-testing-helper*|*AnimationMeetsVideoTests*)
                        sample "$pid" 5 -file "$log_dir/hang-$stamp-$pid.sample.txt" >/dev/null 2>&1 ;;
                esac
            done
            # The tests started and never finished, for whoever reads the hang.
            plain_log > "$clean"
            comm -23 \
                <(grep -oE 'Test [A-Za-z0-9_]+\(\) started' "$clean" | awk '{print $2}' | sort -u) \
                <(grep -oE 'Test [A-Za-z0-9_]+\(\) (passed|failed|skipped)' "$clean" | awk '{print $2}' | sort -u) \
                > "$log_dir/hang-$stamp-unfinished.txt"
            # Event tests waiting on the event lock are unfinished too; the
            # last test to take it, if it hasn't finished, is the one the
            # others wait behind.
            holder="$(grep -oE 'EventTestLock: [A-Za-z0-9_]+\(\) holds the lock' "$clean" | tail -1 | awk '{print $2}')"
            if [ -n "$holder" ] && grep -qxF "$holder" "$log_dir/hang-$stamp-unfinished.txt"; then
                echo "event lock holder: $holder" >> "$log_dir/hang-$stamp-unfinished.txt"
            fi
            # Whether the main actor still answered, and what had the focus:
            # event tests stop if their window isn't the key one.
            grep -E 'MainActorWatch: ' "$clean" | tail -1 >> "$log_dir/hang-$stamp-unfinished.txt"
            echo "front app: $(lsappinfo info -only name "$(lsappinfo front)" 2>/dev/null)" \
                >> "$log_dir/hang-$stamp-unfinished.txt"
            stop_run
            break
        fi
    done
    wait "$runner" 2>/dev/null
    status=$?
    plain_log > "$clean"
    [ "$(sleep_mark)" != "$slept_from" ] && slept=1
    if [ "$slept" -eq 1 ] && ! grep -qE 'Test run with [0-9]+ tests? in [0-9]+ suites? passed' "$clean"; then
        if [ "$restarts" -lt "$sleep_restarts" ]; then
            restarts=$((restarts + 1))
            echo "run-tests: the Mac slept during the run, so it starts again ($restarts of $sleep_restarts)"
            continue
        fi
    else
        slept=0
    fi
    break
done

failures=()
summary="$(grep -E 'Test run with [0-9]+ tests? in [0-9]+ suites? (passed|failed)' "$clean" | tail -1)"
if [ "$slept" -eq 1 ]; then
    failures+=("the Mac slept during each of the run's $((sleep_restarts + 1)) attempts (SLEEP_RESTARTS=$sleep_restarts)")
fi
if [ "$orphaned" -eq 1 ]; then
    failures+=("whatever started the run went away before it ended")
fi
if [ "$hung" -eq 1 ]; then
    failures+=("the run hung; samples and unfinished tests are in $log_dir/hang-$stamp-*")
fi
if [ -z "$summary" ]; then
    failures+=("no summary: the test process ended without reporting (exit status $status)")
else
    tests="$(printf '%s' "$summary" | sed -E 's/.*Test run with ([0-9]+) tests?.*/\1/')"
    case "$summary" in *" passed "*) ;; *) failures+=("the run failed: $summary");; esac
    if [ "$tests" -lt "$min_tests" ]; then
        failures+=("only $tests tests ran, fewer than MIN_TESTS=$min_tests")
    fi
fi
if [ -n "$required" ]; then
    IFS=',' read -ra suites <<< "$required"
    for suite in "${suites[@]}"; do
        if ! grep -qE "Suite $suite (passed|failed) after" "$clean"; then
            failures+=("required suite $suite didn't run (skipped or missing)")
        fi
    done
fi
# Each with the line after it, which says what the test had to say of it.
grep -E -A1 'recorded an issue' "$clean" | grep -v '^--$' | cut -c1-900 | head -40
# What tests measured, passed or not.
grep -E '^Measured: ' "$clean"
# With no summary the tests didn't build, or their process died: what the
# compiler or the process said last, since the log may not be at hand.
if [ -z "$summary" ]; then
    [ "$hung" -eq 1 ] && { echo "Unfinished:"; cat "$log_dir/hang-$stamp-unfinished.txt"; }
    grep -E '(error|Fatal error): ' "$clean" | sort -u | head -20
    tail -15 "$clean"
    # A process that died: where, from the system's own report of it, which
    # is written a little after. Not waited for when the build failed (it
    # says so when it hasn't) or the run was stopped from here.
    if [ "$hung" -ne 1 ] && [ "$slept" -ne 1 ] && [ "$orphaned" -ne 1 ] \
        && [ "$(uname)" = Darwin ] && grep -q 'Build complete!' "$clean"; then
        for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do
            report="$(find "$HOME/Library/Logs/DiagnosticReports" /Library/Logs/DiagnosticReports \
                \( -name 'swiftpm-testing-helper*.ips' -o -name 'xctest*.ips' \) -newer "$began" 2>/dev/null | head -1)"
            [ -n "$report" ] && break
            sleep 5
        done
        [ -n "$report" ] && cp "$report" "$log_dir/" && python3 - "$report" <<'PY'
import json, sys
body = json.loads(open(sys.argv[1]).read().split("\n", 1)[1])
print("Crash:", body.get("exception"), body.get("termination"), json.dumps(body.get("asi")))
images = body.get("usedImages", [])
for thread in body.get("threads", []):
    if thread.get("triggered"):
        print("Crashed thread:", thread.get("name"), thread.get("queue"))
        for frame in thread.get("frames", [])[:40]:
            image = images[frame["imageIndex"]].get("name") if frame.get("imageIndex", -1) < len(images) else "?"
            print("  ", image, frame.get("symbol"), frame.get("sourceFile", ""), frame.get("sourceLine", ""))
for frame in body.get("lastExceptionBacktrace", [])[:30]:
    print("  exception:", frame.get("symbol"))
PY
    fi
fi

if [ "${#failures[@]}" -gt 0 ]; then
    printf 'run-tests: FAILED\n' >&2
    printf '  - %s\n' "${failures[@]}" >&2
    exit 1
fi
if [ -n "${AMV_VERDICT_FILE:-}" ]; then
    echo PASS > "$AMV_VERDICT_FILE"
fi
echo "run-tests: passed — $summary"
