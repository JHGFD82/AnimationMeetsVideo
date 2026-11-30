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
if [ -n "$sleeps$posts" ]; then
    {
        [ -n "$sleeps" ] && { echo "New Task.sleep in tests, so the commit was blocked: wait for a condition (waitUntil), or say why real time is meant with '// real time: …' on the line."; echo "$sleeps"; }
        [ -n "$posts" ] && { echo "A test posts to the app's event queue, which ends the test process with status 0 (F2): send it with NSApp.sendEvent."; echo "$posts"; }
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

if ! out=$(swift build 2>&1 | plain; exit "${PIPESTATUS[0]}"); then
    errors=$(grep -E 'error:' <<<"$out" | head -20)
    { echo "swift build failed, so the commit was blocked:"; echo "${errors:-$(tail -30 <<<"$out")}"; } >&2
    exit 2
fi

# Through the runner, as CI runs it: it passes a run only on Swift
# Testing's own summary, samples a stall, and keeps the log in
# build/test-logs, so a failure seen once (F142) arrives with its log.
if [ "${AMV_COMMIT_SKIP_TESTS:-0}" != 1 ]; then
    if ! out=$(scripts/run-tests.sh 2>&1 | plain; exit "${PIPESTATUS[0]}"); then
        { echo "The tests failed, so the commit was blocked:"; tail -30 <<<"$out"; } >&2
        exit 2
    fi
fi
exit 0
