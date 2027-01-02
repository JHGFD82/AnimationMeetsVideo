#!/bin/sh
# Builds and opens the trial of the system's version browser
# (docs/time-machine.md, step 0). It touches no real project: it makes a
# small one in "~/Version Browser Trial", with report.txt beside it. The
# window says what to do, step by step; send on what Copy Report copies.
# Throw that folder away when done.
#
# Usage: scripts/version-browser-trial/run.sh
#        scripts/version-browser-trial/run.sh --auto <folder>
# --auto does what can be done with nobody there, in <folder>, and ends:
# 0 when it got to the end, 3 when it hung. It takes the focus.
set -eu

here="$(cd "$(dirname "$0")" && pwd)"
build="$here/../../build/version-browser-trial"
app="$build/VersionBrowserTrial.app"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$here/Info.plist" "$app/Contents/Info.plist"
xcrun swiftc -parse-as-library -target arm64-apple-macos27.0 "$here/Trial.swift" \
    -o "$app/Contents/MacOS/VersionBrowserTrial"
codesign --force --timestamp=none --sign - "$app"

if [ "${1:-}" = "--auto" ]; then
    mkdir -p "$2"
    exec "$app/Contents/MacOS/VersionBrowserTrial" --auto "$(cd "$2" && pwd)"
fi
open "$app"
echo "Opened the trial. Its report is in ~/Version Browser Trial/report.txt"
