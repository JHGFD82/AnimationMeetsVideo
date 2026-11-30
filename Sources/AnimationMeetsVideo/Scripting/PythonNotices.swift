import Foundation

/// The license notices of the built-in Python, which
/// `scripts/fetch-python.sh` puts in `Contents/Resources/Licenses/Python/`
/// (docs/python-scripting.md, "Its notices"): one `LICENSE.<name>.txt`
/// per library the interpreter has in it, as python-build-standalone
/// ships them, and an `INDEX.txt` saying which Python module uses which.
/// The About window shows them.
struct PythonNotices: Equatable {
    /// One license file: the library it is for and its text.
    struct Notice: Identifiable, Equatable {
        /// Its file name, such as `LICENSE.openssl-3.txt`.
        let file: String
        /// The library's name, such as "OpenSSL".
        let name: String
        /// The Python modules that link it, such as `_ssl`; empty for
        /// CPython itself, and for a file the index doesn't mention.
        let usedBy: [String]
        let text: String

        var id: String { file }
    }

    /// What `INDEX.txt` says the notices are of, such as "Python 3.14.10
    /// (python-build-standalone, aarch64-apple-darwin)"; nil without one.
    let heading: String?
    /// CPython's first, then by name.
    let notices: [Notice]

    /// What the app has to show.
    enum Bundled: Equatable {
        case notices(PythonNotices)
        /// No built-in Python, as in a development build: nothing of it
        /// ships, so there is nothing to give notice of.
        case noBuiltInPython
        /// A built-in Python without its notices, which the build should
        /// have refused (`scripts/build-app.sh`).
        case missing
    }

    /// The folder the build puts them in, in the app; nil outside one.
    static var bundledFolder: URL? {
        guard Bundle.main.bundleURL.pathExtension == "app", let resources = Bundle.main.resourceURL else { return nil }
        return resources.appending(path: "Licenses/Python")
    }

    /// The app's own notices, read from the bundle.
    static func bundled(
        folder: URL? = bundledFolder,
        interpreter: URL? = PythonRuntime.builtInInterpreter
    ) -> Bundled {
        guard let interpreter, FileManager.default.isExecutableFile(atPath: interpreter.path) else {
            return .noBuiltInPython
        }
        guard let folder, let notices = try? load(from: folder), !notices.notices.isEmpty else { return .missing }
        return .notices(notices)
    }

    /// Reads a folder of notices. Every `LICENSE*.txt` in it is shown,
    /// whether the index names it or not, so a file the index misses
    /// still reaches the reader.
    static func load(from folder: URL) throws -> PythonNotices {
        let manager = FileManager.default
        let files = try manager.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasPrefix("LICENSE") && $0.hasSuffix(".txt") }
        let index = (try? String(contentsOf: folder.appending(path: "INDEX.txt"), encoding: .utf8)).map(parseIndex)
        var usedBy: [String: [String]] = [:]
        for entry in index?.entries ?? [] where entry.component != "cpython" {
            for file in entry.files { usedBy[file, default: []].append(entry.component) }
        }
        let notices = try files.map { file in
            let data = try Data(contentsOf: folder.appending(path: file))
            return Notice(
                file: file,
                name: displayName(of: file),
                usedBy: (usedBy[file] ?? []).sorted(),
                text: String(decoding: data, as: UTF8.self)
            )
        }
        return PythonNotices(heading: index?.heading, notices: notices.sorted(by: shownBefore))
    }

    /// A line of `INDEX.txt`: `<component> (<licenses>): <files>`, as
    /// `scripts/python-notices.py` writes it.
    struct IndexEntry: Equatable {
        let component: String
        let licenses: String
        let files: [String]
    }

    /// The index's first line and its entries; lines of other shapes
    /// (its explanation, blank lines) are passed over.
    static func parseIndex(_ text: String) -> (heading: String?, entries: [IndexEntry]) {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var entries: [IndexEntry] = []
        for line in lines {
            guard let open = line.range(of: " ("), let close = line.range(of: "): ", range: open.upperBound..<line.endIndex) else {
                continue
            }
            let component = String(line[..<open.lowerBound])
            guard !component.isEmpty, !component.contains(" ") else { continue }
            let files = line[close.upperBound...]
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { $0.hasPrefix("LICENSE") }
            entries.append(IndexEntry(
                component: component,
                licenses: String(line[open.upperBound..<close.lowerBound]),
                files: files
            ))
        }
        let heading = lines.first.flatMap { $0.isEmpty ? nil : $0 }
        return (heading, entries)
    }

    /// The library a license file is for, by name: `LICENSE.openssl-3.txt`
    /// is OpenSSL. A file not known here is named by what its file name
    /// holds, so a library a new Python brings still shows.
    static func displayName(of file: String) -> String {
        let stem = file.replacingOccurrences(of: "LICENSE.", with: "").replacingOccurrences(of: ".txt", with: "")
        let names = [
            "cpython": "CPython",
            "openssl-3": "OpenSSL",
            "sqlite": "SQLite",
            "zlib": "zlib",
            "zlib-ng": "zlib-ng",
            "libffi": "libffi",
            "mpdecimal": "mpdecimal",
            "expat": "Expat",
            "libedit": "libedit",
            "liblzma": "liblzma (XZ Utils)",
            "libuuid": "libuuid",
            "ncurses": "ncurses",
            "bzip2": "bzip2",
            "zstd": "Zstandard",
        ]
        return names[stem] ?? stem
    }

    private static func shownBefore(_ a: Notice, _ b: Notice) -> Bool {
        let aIsPython = a.file == "LICENSE.cpython.txt", bIsPython = b.file == "LICENSE.cpython.txt"
        if aIsPython != bIsPython { return aIsPython }
        return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
    }
}
