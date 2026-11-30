"""Gathers the license notices of what the bundled Python ships.

Run by scripts/fetch-python.sh with the bundled interpreter itself, after
the bundle is trimmed (code-review-notes.md, F61):

    <python>/bin/python3 -I scripts/python-notices.py \
        --meta <full archive>/python/PYTHON.json \
        --python <the trimmed Python> --version <pinned version> --stripped _tkinter \
        --out <folder for the notices> --lock scripts/python-notices.lock \
        [--update-lock]

The install_only archive the app bundles carries only CPython's own
license. The notices of what the build links in (OpenSSL, SQLite, libffi,
zstd and the rest) are in the "full" archive of the same release, in
python/licenses/, and python/PYTHON.json says which extension module
links which library under which license. This reads that file, takes
every extension the trimmed Python still has, and copies each one's
license files, byte for byte, to --out with an INDEX.txt.

An extension counts as shipped when it is built into the interpreter
(sys.builtin_module_names, which is how python-build-standalone builds
most of them on macOS, though PYTHON.json says in_core: false), is in
lib-dynload, or PYTHON.json says in_core. Run by any other interpreter,
builtin_module_names would be that one's, so the script refuses to.

It fails, rather than shipping too few notices, when:
- PYTHON.json isn't the pinned Python's, or its format version is new;
- an extension links a library statically but has no license listed;
- a license is copyleft (GPL, LGPL, AGPL), or a license file is missing;
- something meant to be stripped (--stripped) is still there;
- a module backed by a licensed library imports, but its extension
  isn't counted as shipped;
- the result differs from the committed --lock, which lists each
  extension, its licenses and each file's SHA-256. A new pin that
  changes the notices then shows as a diff of the lock, made with
  --update-lock (scripts/fetch-python.sh --update-notices) and
  committed with the pin.
"""

import argparse
import hashlib
import importlib
import json
import pathlib
import re
import sys

# PYTHON.json format versions this has been checked against. A new one
# may move or rename what is read here; look at it before adding it.
KNOWN_FORMATS = {"8"}
TARGET = "aarch64-apple-darwin"
COPYLEFT = re.compile(r"\b(A?GPL|LGPL)", re.IGNORECASE)
# Modules whose extension links a library with a license of its own:
# if the module imports, that extension must be among those shipped.
BACKED = {
    "ssl": "_ssl", "hashlib": "_hashlib", "sqlite3": "_sqlite3",
    "zlib": "zlib", "bz2": "_bz2", "lzma": "_lzma",
    "compression.zstd": "_zstd", "decimal": "_decimal", "ctypes": "_ctypes",
    "pyexpat": "pyexpat", "curses": "_curses", "readline": "readline",
    "uuid": "_uuid",
}


def fail(message):
    sys.exit(f"python-notices: {message}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--meta", type=pathlib.Path, required=True)
    parser.add_argument("--python", type=pathlib.Path, required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--stripped", action="append", default=[])
    parser.add_argument("--out", type=pathlib.Path, required=True)
    parser.add_argument("--lock", type=pathlib.Path, required=True)
    parser.add_argument("--update-lock", action="store_true")
    args = parser.parse_args()

    if pathlib.Path(sys.prefix).resolve() != args.python.resolve():
        fail(f"run it with {args.python}/bin/python3, not {sys.executable}: "
             "what is built in is read from the running interpreter.")

    meta = json.loads(args.meta.read_text())
    root = args.meta.parent  # PYTHON.json's paths are relative to python/.
    if str(meta.get("version")) not in KNOWN_FORMATS:
        fail(f"PYTHON.json format {meta.get('version')!r} is new; check what it says before adding it to KNOWN_FORMATS.")
    if meta.get("python_version") != args.version:
        fail(f"PYTHON.json is for Python {meta.get('python_version')}, not the {args.version} pinned.")
    if meta.get("target_triple") != TARGET:
        fail(f"PYTHON.json is for {meta.get('target_triple')}, not {TARGET}.")
    if meta.get("python_version") != ".".join(map(str, sys.version_info[:3])):
        fail(f"running Python {sys.version.split()[0]}, but PYTHON.json describes {meta.get('python_version')}.")

    minor = ".".join(map(str, sys.version_info[:2]))
    dynload = args.python / f"lib/python{minor}/lib-dynload"
    loadable = {p.name.split(".")[0] for p in dynload.glob("*.so")}
    builtin = set(sys.builtin_module_names)
    extensions = meta["build_info"]["extensions"]

    undescribed = loadable - set(extensions)
    if undescribed:
        fail(f"lib-dynload has extensions PYTHON.json doesn't describe: {sorted(undescribed)}")

    # name -> (licenses, license paths, public domain)
    shipped = {"cpython": (list(meta["licenses"]), [meta["license_path"]], False)}
    for name, variants in sorted(extensions.items()):
        if len(variants) != 1:
            fail(f"{name} has {len(variants)} variants in PYTHON.json; which one is built isn't known.")
        info = variants[0]
        present = bool(info.get("in_core")) or name in builtin or name in loadable
        if name in args.stripped:
            if present:
                fail(f"{name} is still in the bundle, though fetch-python.sh strips it.")
            continue
        if not present:
            continue
        licenses = info.get("licenses") or []
        paths = info.get("license_paths") or []
        public_domain = bool(info.get("license_public_domain"))
        static = [link["name"] for link in info.get("links", []) if link.get("path_static")]
        if not licenses and not paths and not public_domain:
            if static:
                fail(f"{name} links {static} statically, but PYTHON.json gives no license for it.")
            continue  # CPython's own code, under LICENSE.cpython.txt.
        if licenses and not paths:
            fail(f"{name} is under {licenses}, but PYTHON.json gives no license file.")
        for license in licenses:
            if COPYLEFT.search(license):
                fail(f"{name} is under {license}, which the app can't ship; strip it in fetch-python.sh.")
        shipped[name] = (licenses, paths, public_domain)

    for module, extension in sorted(BACKED.items()):
        if extension in args.stripped:
            continue
        try:
            importlib.import_module(module)
        except ImportError:
            continue
        if extension not in shipped:
            fail(f"{module} imports, but {extension} isn't counted as shipped, so its notice would be missing.")

    licenses_dir = (root / "licenses").resolve()
    notices = sorted(p.name for p in licenses_dir.iterdir() if p.name.upper().startswith("NOTICE"))
    if notices:
        fail(f"the archive has NOTICE files {notices}; Apache-2.0 asks for them to be shipped too.")

    # file name -> (bytes, [(extension, licenses)])
    files = {}
    lock = []
    for name, (licenses, paths, public_domain) in sorted(shipped.items()):
        terms = ",".join(licenses) or "public-domain"
        for path in paths:
            source = (root / path).resolve()
            if source.parent != licenses_dir:
                fail(f"{name}'s license {path} isn't in python/licenses/.")
            if not source.is_file() or source.stat().st_size < 200:
                fail(f"{name}'s license {path} is missing or too short to be one.")
            data = source.read_bytes()
            files.setdefault(source.name, (data, []))[1].append((name, terms))
            lock.append(f"{name}\t{terms}\t{source.name}\t{hashlib.sha256(data).hexdigest()}")
        if not paths:
            lock.append(f"{name}\t{terms}\t-\t-")

    lock_text = "".join(line + "\n" for line in sorted(lock))
    if args.update_lock:
        args.lock.write_text(lock_text)
    elif not args.lock.is_file() or args.lock.read_text() != lock_text:
        fail(f"the notices differ from {args.lock}. Look at what changed, then run "
             "scripts/fetch-python.sh --update-notices and commit the lock with the pin.")

    args.out.mkdir(parents=True, exist_ok=True)
    index = [
        f"Python {meta['python_version']} (python-build-standalone, {TARGET})",
        "",
        "The Python that runs scripts and expressions in this app includes",
        "the software below. Each line names a part of it, the licenses",
        "python-build-standalone gives for it (SPDX identifiers), and the",
        "files in this folder that hold their texts.",
        "",
    ]
    for file_name, (data, _) in sorted(files.items()):
        (args.out / file_name).write_bytes(data)
    for name, (licenses, paths, public_domain) in sorted(shipped.items()):
        terms = ", ".join(licenses) or "public domain"
        texts = ", ".join(pathlib.Path(p).name for p in paths) or "no text needed"
        index.append(f"{name} ({terms}): {texts}")
    (args.out / "INDEX.txt").write_text("\n".join(index) + "\n")
    print(f"python-notices: {len(files)} license files for {len(shipped)} components in {args.out}")


if __name__ == "__main__":
    main()
