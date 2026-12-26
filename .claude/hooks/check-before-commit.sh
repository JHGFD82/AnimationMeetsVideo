#!/bin/bash
# PreToolUse hook for Bash: before a `git commit`, build (and test) the
# checkout the commit runs in. Exit 2 blocks the commit and hands the
# errors to Claude. Commits that touch no Swift skip the build.

input=$(cat)
command=$(jq -r '.tool_input.command // ""' <<<"$input")
cwd=$(jq -r '.cwd // ""' <<<"$input")

# Only commands that run `git commit` (also inside `git add … && git commit`).
grep -Eq '(^|[;&|[:space:]])git([[:space:]]+-C[[:space:]]+[^[:space:]]+)?[[:space:]]+commit([[:space:]]|$)' <<<"$command" || exit 0

root=$(git -C "${cwd:-$CLAUDE_PROJECT_DIR}" rev-parse --show-toplevel 2>/dev/null) || exit 0
cd "$root" || exit 0
[ -f Package.swift ] || exit 0

# Nothing Swift changed (docs, scripts, plist): no build needed.
git status --porcelain | grep -Eq '\.swift"?$' || exit 0

# Tests wait on conditions, not on time (F5 in docs/code-review-notes.md):
# new `Task.sleep` lines under Tests/ are refused, except in the event
# harness (a press's length) or on a line saying why real time is meant
# (`// real time: …`). Nor may a test post to the app's event queue: with
# no `NSApp.run`, the queue's wake-up stops the main run loop Swift
# Testing runs on, and the process exits 0 without a summary (F2). Read
# from the changes since HEAD rather than the index, since this runs
# before a `git add … && git commit` stages anything; existing lines
# aren't checked.
added=$( { git diff HEAD -U0 -- Tests ':!Tests/AnimationMeetsVideoTests/Support/EventHarness.swift' | grep -E '^\+[^+]';
           git ls-files --others --exclude-standard -- Tests | grep -v 'Support/EventHarness.swift' | xargs -I{} sed 's/^/+/' {}; } 2>/dev/null)
sleeps=$(grep -E 'Task\.sleep\(' <<<"$added" | grep -v '// real time:')
posts=$(grep -E 'postEvent\(' <<<"$added")
# Tests read media off Swift's cooperative pool (F159, F160): with every
# thread of the pool blocked in a read, AVFoundation's reading gets no
# thread and every read in the process stalls for good. An added
# `copyNextSampleBuffer()` line outside `OffPool.run` (or another block
# of its own thread), and not marked `// on the pool: …`, is refused.
reads=$( { git diff HEAD --name-only -- Tests; git ls-files --others --exclude-standard -- Tests; } 2>/dev/null \
    | grep -E '\.swift$' | while IFS= read -r file; do [ -f "$file" ] && awk -f .claude/hooks/on-pool-reads.awk "$file"; done \
    | while IFS= read -r hit; do text=${hit#*:*:}; grep -qxF -- "+$text" <<<"$added" && echo "$hit"; done )
# Timelines are edited, rendered and exported from ProRes copies, so tests
# of that write ProRes (`writeMovie`): an added line asking for H.264 or
# HEVC, or naming it as a clip's codec, says why (`// compressed: …`) or
# goes through `writeCompressedMovie`, for footage as it is imported.
compressed=$(grep -E '\.(h264|hevc)([^A-Za-z0-9_]|$)|codecName: "(H\.264|HEVC)"' <<<"$added" | grep -v '// compressed:')
if [ -n "$sleeps$posts$reads$compressed" ]; then
    {
        [ -n "$sleeps" ] && { echo "New Task.sleep in tests, so the commit was blocked: wait for a condition (waitUntil), or say why real time is meant with '// real time: …' on the line."; echo "$sleeps"; }
        [ -n "$posts" ] && { echo "A test posts to the app's event queue, which ends the test process with status 0 (F2): send it with NSApp.sendEvent."; echo "$posts"; }
        [ -n "$reads" ] && { echo "A test reads samples on Swift's cooperative pool, which can stall every read in the process for good (F159, F160): read inside 'try await OffPool.run { … }', or say why with '// on the pool: …'."; echo "$reads"; }
        [ -n "$compressed" ] && { echo "A test uses compressed footage, which edits and exports never read (docs/rendering.md, 'ProRes clip copies'): write ProRes, or for footage as imported use writeCompressedMovie or say why with '// compressed: …' on the line."; echo "$compressed"; }
    } >&2
    exit 2
fi

# No Swift toolchain here (a Linux container, say): nothing can be built,
# so CI is the first build. Say so rather than block every commit.
if ! command -v swift >/dev/null 2>&1; then
    echo "swift isn't installed here, so the commit wasn't built or tested; CI builds and tests it on push." >&2
    exit 0
fi

# A build started while the app or lldb runs hangs with no output.
if pgrep -f '\.build/.*/AnimationMeetsVideo( |$)' >/dev/null || pgrep -x lldb >/dev/null; then
    echo "Not committing yet: the debug app or lldb is still running, and swift build hangs while it does. Quit it (or kill the one this session launched), then commit again." >&2
    exit 2
fi

plain() { sed $'s/\x1b\\[[0-9;]*m//g'; }

# The hook's own deadline for the build and the tests together, under the
# `timeout` in .claude/settings.json (1800 s): a hook stopped at that
# timeout gives no answer, and the commit goes ahead untested (F150). So
# it stops its own work first, and blocks the commit. Both clocks run on
# while the Mac sleeps and fire as it wakes, so the timeout is kept far
# past the deadline: a sleep ending between the two is a block, not a
# race. Past the deadline the hook takes 30 s at most to stop its work.
deadline=${AMV_COMMIT_DEADLINE:-540}
# Kept awake while it works: the commit F150 let through ran while the
# Mac slept, and the timeout, run out asleep, fired the moment it woke.
# Ends with the hook. -s holds only on AC power, -i only against idle sleep: a
# closed lid on battery still sleeps (F151). -d keeps the display on, so
# the screen doesn't lock under the suite's audio-output tests (F5).
command -v caffeinate >/dev/null 2>&1 && caffeinate -d -i -s -w $$ &
work=$(mktemp -d "${TMPDIR:-/tmp}/amv-commit-check.XXXXXX") || exit 2
child=
stop_child() {
    [ -n "$child" ] || return
    kill -TERM "$child" 2>/dev/null
    # run-tests.sh stops its tests on TERM, within its 5 s tick; past
    # 30 s it is stopped regardless.
    local waited=0
    while kill -0 "$child" 2>/dev/null && [ "$waited" -lt 30 ]; do sleep 1; waited=$((waited + 1)); done
    kill -KILL "$child" 2>/dev/null
    wait "$child" 2>/dev/null
    child=
}
trap 'stop_child; echo "The commit check was stopped before it answered, so the commit was blocked." >&2; rm -rf "$work"; exit 2' TERM HUP INT

# Runs a command in the background, its output in $work/out, until it
# ends or the deadline passes. Returns its status, or 124 on the deadline.
bounded() {
    "$@" < /dev/null > "$work/out" 2>&1 &
    child=$!
    while kill -0 "$child" 2>/dev/null; do
        if [ "$SECONDS" -ge "$deadline" ]; then
            stop_child
            return 124
        fi
        sleep 1
    done
    wait "$child"
    local status=$?
    child=
    return "$status"
}

out_of_time() {
    { echo "$1 gave no answer within the commit check's ${deadline} s, so the commit was blocked (it was stopped). Commit again to retry; a cold build may need it."
      plain < "$work/out" | sed -n 1p; plain < "$work/out" | tail -n +2 | tail -15; } >&2
    rm -rf "$work"
    exit 2
}

bounded swift build
status=$?
[ "$status" -eq 124 ] && out_of_time "swift build"
if [ "$status" -ne 0 ]; then
    out=$(plain < "$work/out")
    errors=$(grep -E 'error:' <<<"$out" | head -20)
    { echo "swift build failed, so the commit was blocked:"; echo "${errors:-$(tail -30 <<<"$out")}"; } >&2
    rm -rf "$work"
    exit 2
fi

# Through the runner, as CI runs it: it passes a run only on Swift
# Testing's own summary, samples a stall, and keeps the log in
# build/test-logs, so a failure seen once (F142) arrives with its log.
# A pass is the runner's PASS in the verdict file and nothing else: a run
# stopped, cut short or ended any other way blocks the commit.
if [ "${AMV_COMMIT_SKIP_TESTS:-0}" != 1 ]; then
    verdict="$work/verdict"
    bounded env AMV_VERDICT_FILE="$verdict" scripts/run-tests.sh
    status=$?
    [ "$status" -eq 124 ] && out_of_time "The tests"
    if [ "$status" -ne 0 ] || [ "$(cat "$verdict" 2>/dev/null)" != PASS ]; then
        { echo "The tests failed, so the commit was blocked:"; plain < "$work/out" | tail -30; } >&2
        rm -rf "$work"
        exit 2
    fi
fi
rm -rf "$work"
exit 0
