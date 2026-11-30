#!/bin/sh
# Puts the Python that scripts and expressions run on into the app bundle
# (docs/python-scripting.md, "Which Python"): a relocatable CPython from
# python-build-standalone, pinned below by release, version and SHA-256,
# so everyone on one version of the app has one Python and an expression
# gives the same keyframes on every Mac.
#
# The archive is kept in build/python/ between builds and checked against
# its SHA-256 every time. It is trimmed of what the helper can't use
# (IDLE, Tk, ensurepip and the test suite), copied to the destination and
# each binary in it signed, before build-app.sh signs the app around it.
#
# The license notices of what that Python links in (OpenSSL, SQLite,
# libffi, zstd and the rest) aren't in that archive, only in the "full"
# one of the same release, pinned beside it by its own SHA-256 and kept
# beside it. Only its PYTHON.json and licenses/ are unpacked:
# scripts/python-notices.py, run by the trimmed Python, copies the
# notices of what is still in it to Contents/Resources/Licenses/Python/,
# with an INDEX.txt, and fails if they differ from
# scripts/python-notices.lock (code-review-notes.md, F61).
#
# Usage:
#   scripts/fetch-python.sh --pin [release]
#       Looks up a release (the latest, or one such as 20251014), takes its
#       newest CPython 3.14 (PYTHON_MINOR to choose another) and the two
#       archives' SHA-256s from the release's own checksums, and writes
#       them to scripts/python-pin. The pin is committed: change it in a
#       commit of its own, after the helper's tests pass on the new Python
#       (AMV_PYTHON=build/AnimationMeetsVideo.app/Contents/Resources/Python/bin/python3
#       swift test --filter "PythonHelper|Confinement", and its Python tests)
#       and its notices are read and locked with --update-notices.
#   scripts/fetch-python.sh
#       Bundles the pinned Python into the app, always at
#       Contents/Resources/Python: build/AnimationMeetsVideo.app, which
#       build-app.sh makes (and runs this for), and signs the app again.
#       Before the app is built, it only fetches and checks the archives
#       and the notices.
#       A Python already on the Mac can't be bundled (it isn't
#       relocatable); choose it in the app's Settings > Scripting instead.
#   scripts/fetch-python.sh --update-notices
#       As with no arguments, but writes the notices it finds to
#       scripts/python-notices.lock instead of failing when they differ.
#       Read the lock's diff before committing it with the pin.
# Exit status 3: nothing is pinned yet, and nothing was copied.
set -eu

cd "$(dirname "$0")/.."

# The pinned archive, kept in scripts/python-pin, which --pin writes and
# is committed, so every checkout bundles the same Python. Setting these in
# the environment overrides the file, for trying a release.
pin_file="scripts/python-pin"
pinned_value() {
    if [ -f "$pin_file" ]; then sed -n "s/^$1=\\([^[:space:]]*\\)$/\\1/p" "$pin_file" | head -n 1; fi
}
release="${PYTHON_RELEASE:-$(pinned_value release)}"   # The release tag, such as 20251014.
version="${PYTHON_VERSION:-$(pinned_value version)}"   # The CPython version, such as 3.14.0.
sha256="${PYTHON_SHA256:-$(pinned_value sha256)}"      # The archive's SHA-256, in hex.
sha256_full="${PYTHON_SHA256_FULL:-$(pinned_value sha256_full)}"  # The full archive's, for the notices.

releases="${PYTHON_RELEASES_API:-https://api.github.com/repos/astral-sh/python-build-standalone/releases}"
suffix="aarch64-apple-darwin-install_only_stripped.tar.gz"
full_suffix="aarch64-apple-darwin-pgo+lto-full.tar.zst"

pin() {
    wanted="${1:-latest}"
    minor="${PYTHON_MINOR:-3.14}"
    if [ "$wanted" = latest ]; then url="$releases/latest"; else url="$releases/tags/$wanted"; fi
    json="$(curl --fail --location --silent --show-error "$url")" || {
        echo "fetch-python.sh: couldn't fetch the release from $url." >&2
        exit 1
    }
    tag="$(printf '%s' "$json" | grep -o '"tag_name": *"[^"]*"' | head -n 1 | sed 's/.*"\([^"]*\)"$/\1/')"
    [ -n "$tag" ] || { echo "fetch-python.sh: couldn't read a release from $url." >&2; exit 1; }
    # The newest CPython of that minor version in the release.
    found_version="$(printf '%s' "$json" \
        | grep -o "\"name\": *\"cpython-$minor\.[0-9]*+$tag-$suffix\"" \
        | sed "s/.*cpython-\\([0-9.]*\\)+.*/\\1/" \
        | sort -t . -k 1,1n -k 2,2n -k 3,3n | tail -n 1)"
    [ -n "$found_version" ] || {
        echo "fetch-python.sh: release $tag has no CPython $minor for Apple silicon ($suffix)." >&2
        exit 1
    }
    # The release's checksums: SHA256SUMS, or in older releases a .sha256
    # beside each archive.
    sums_url="$(printf '%s' "$json" | grep -o '"browser_download_url": *"[^"]*/SHA256SUMS"' | head -n 1 | sed 's/.*"\([^"]*\)"$/\1/')"
    sums=""
    if [ -n "$sums_url" ]; then
        sums="$(curl --fail --location --silent --show-error "$sums_url")"
    fi
    found_sha="$(release_sha "cpython-$found_version+$tag-$suffix" "$suffix")"
    found_full_sha="$(release_sha "cpython-$found_version+$tag-$full_suffix" "$full_suffix")"
    printf '# The Python scripts/fetch-python.sh bundles, written by --pin.\nrelease=%s\nversion=%s\nsha256=%s\nsha256_full=%s\n' \
        "$tag" "$found_version" "$found_sha" "$found_full_sha" > "$pin_file"
    echo "Pinned CPython $found_version, release $tag, SHA-256 $found_sha (full archive $found_full_sha)."
    echo "Written to $pin_file. Run scripts/fetch-python.sh --update-notices and read the lock's diff;"
    echo "commit both once the helper's tests pass on it."
}

# The SHA-256 the release gives for an archive ($1, ending in $2), from
# its SHA256SUMS ($sums) or the archive's own .sha256.
release_sha() {
    if [ -n "$sums" ]; then
        found="$(printf '%s\n' "$sums" | awk -v n="$1" '$2 == n { print $1 }')"
    else
        own_url="$(printf '%s' "$json" | grep -o "\"browser_download_url\": *\"[^\"]*-$2.sha256\"" \
            | grep "cpython-$found_version" | head -n 1 | sed 's/.*"\([^"]*\)"$/\1/')"
        found="$( { [ -n "$own_url" ] && curl --fail --location --silent --show-error "$own_url" | cut -c 1-64; } || true)"
    fi
    if ! printf '%s' "$found" | grep -Eq '^[0-9a-f]{64}$'; then
        echo "fetch-python.sh: release $tag gives no SHA-256 for $1." >&2
        exit 1
    fi
    printf '%s' "$found"
}

if [ "${1:-}" = "--pin" ]; then
    pin "${2:-latest}"
    exit 0
fi

update_notices=""
if [ "${1:-}" = "--update-notices" ]; then
    update_notices="--update-lock"
    shift
fi
if [ $# -gt 0 ]; then
    echo "fetch-python.sh: it takes no folder: the Python always goes into the app. Run it with no arguments, --pin or --update-notices." >&2
    exit 2
fi
# The app, as build-app.sh makes it; build-app.sh names it when it builds
# into another folder.
app="${AMV_APP_BUNDLE:-build/AnimationMeetsVideo.app}"
destination="$app/Contents/Resources/Python"
notices_destination="$app/Contents/Resources/Licenses/Python"

if [ -z "$release" ] || [ -z "$version" ] || [ -z "$sha256" ] || [ -z "$sha256_full" ]; then
    echo "fetch-python.sh: no Python release is pinned yet. Run scripts/fetch-python.sh --pin to pin the latest." >&2
    exit 3
fi

cache="build/python"
mkdir -p "$cache"
# Downloads an archive ($1) of the release into the cache, unless it is
# there already, and checks it against its pinned SHA-256 ($2).
fetch_archive() {
    if [ ! -f "$cache/$1" ]; then
        curl --fail --location --silent --show-error --output "$cache/$1.partial" \
            "https://github.com/astral-sh/python-build-standalone/releases/download/$release/$(printf '%s' "$1" | sed 's/+/%2B/g')"
        mv "$cache/$1.partial" "$cache/$1"
    fi
    found="$(shasum -a 256 "$cache/$1" | cut -d ' ' -f 1)"
    if [ "$found" != "$2" ]; then
        echo "fetch-python.sh: $1 has SHA-256 $found, not the $2 pinned. It was removed; nothing was copied." >&2
        rm -f "$cache/$1"
        exit 1
    fi
}
name="cpython-$version+$release-$suffix"
full_name="cpython-$version+$release-$full_suffix"
fetch_archive "$name" "$sha256"
fetch_archive "$full_name" "$sha256_full"

unpacked="$(mktemp -d)"
trap 'rm -rf "$unpacked"' EXIT
tar -xzf "$cache/$name" -C "$unpacked"
python="$unpacked/python"
minor="$(printf '%s' "$version" | cut -d . -f 1-2)"
stdlib="$python/lib/python$minor"
# The Python goes out with its license (lib/pythonX.Y/LICENSE.txt), or not
# at all; the notices of the libraries built into it come from the full
# archive, below.
if [ ! -f "$stdlib/LICENSE.txt" ]; then
    echo "fetch-python.sh: $name has no lib/python$minor/LICENSE.txt; a bundled Python must carry its license." >&2
    exit 1
fi
rm -rf "$stdlib/idlelib" "$stdlib/tkinter" "$stdlib/turtledemo" "$stdlib/ensurepip" "$stdlib/test"
rm -f "$stdlib"/lib-dynload/_tkinter*.so
rm -rf "$python"/lib/libtcl* "$python"/lib/libtk* "$python"/lib/tcl* "$python"/lib/tk* "$python/lib/itcl"* "$python/lib/thread"*
rm -rf "$python/share" "$python/include"

# The notices: the full archive's PYTHON.json and licenses/ alone,
# unpacked by the Python just checked (its tarfile reads zstd), then
# gathered by that Python, trimmed, so what it has built in is what
# they cover. Tk, stripped above, is named so its absence is checked.
mkdir "$unpacked/full"
"$python/bin/python3" -I - "$cache/$full_name" "$unpacked/full" <<'EOF'
import sys, tarfile
with tarfile.open(sys.argv[1], "r:zst") as archive:
    members = [m for m in archive.getmembers()
               if m.name == "python/PYTHON.json" or m.name.startswith("python/licenses/")]
    if not any(m.name == "python/PYTHON.json" for m in members):
        sys.exit("fetch-python.sh: the full archive has no python/PYTHON.json; its layout changed.")
    if sum(m.name.startswith("python/licenses/LICENSE") for m in members) < 5:
        sys.exit("fetch-python.sh: the full archive's python/licenses/ is missing or nearly empty.")
    archive.extractall(sys.argv[2], members=members, filter="data")
EOF
# shellcheck disable=SC2086 # $update_notices is one flag or none.
"$python/bin/python3" -I scripts/python-notices.py \
    --meta "$unpacked/full/python/PYTHON.json" --python "$python" --version "$version" \
    --stripped _tkinter --out "$unpacked/notices" --lock scripts/python-notices.lock $update_notices
find "$python" -name '__pycache__' -type d -prune -exec rm -rf {} +

if [ ! -d "$app/Contents" ]; then
    echo "Fetched and checked Python $version ($release) and its notices. scripts/build-app.sh puts them into the app."
    exit 0
fi
rm -rf "$destination" "$notices_destination"
mkdir -p "$(dirname "$destination")" "$(dirname "$notices_destination")"
cp -R "$python" "$destination"
cp -R "$unpacked/notices" "$notices_destination"

# Each binary inside is signed before the app is, as nested code must be.
find "$destination" -type f \( -name '*.dylib' -o -name '*.so' -o -perm -u+x \) | while read -r file; do
    if file "$file" | grep -q 'Mach-O'; then
        codesign --force --sign - "$file"
    fi
done

# The app's signature covers its resources, so it is signed again around
# the Python just put in (build-app.sh signs it once more, which is fine).
codesign --force --sign - "$app"

echo "Bundled Python $version ($release) and its notices into $app"
