import Foundation
import Testing
@testable import AnimationMeetsVideo

struct PythonNoticesTests {
    /// An index as `scripts/python-notices.py` writes it.
    static let index = """
    Python 3.14.10 (python-build-standalone, aarch64-apple-darwin)

    The Python that runs scripts and expressions in this app includes
    the software below. Each line names a part of it, the licenses
    python-build-standalone gives for it (SPDX identifiers), and the
    files in this folder that hold their texts.

    _hashlib (Apache-2.0): LICENSE.openssl-3.txt
    _sqlite3 (Zlib): LICENSE.sqlite.txt, LICENSE.zlib.txt
    _ssl (Apache-2.0): LICENSE.openssl-3.txt
    cpython (Python-2.0, CNRI-Python): LICENSE.cpython.txt
    zlib (Zlib): LICENSE.zlib.txt
    """

    /// A folder of notices: the index, and a text for each file named,
    /// plus `extra` files the index doesn't name.
    static func folder(index: String? = PythonNoticesTests.index, extra: [String] = []) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "amv-notices-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        if let index { try index.write(to: url.appending(path: "INDEX.txt"), atomically: true, encoding: .utf8) }
        let files = ["LICENSE.openssl-3.txt", "LICENSE.sqlite.txt", "LICENSE.zlib.txt", "LICENSE.cpython.txt"] + extra
        for file in files {
            try "The text of \(file).\n".write(to: url.appending(path: file), atomically: true, encoding: .utf8)
        }
        return url
    }

    @Test func indexLinesAreReadAndItsProseIsPassedOver() {
        let (heading, entries) = PythonNotices.parseIndex(Self.index)
        #expect(heading == "Python 3.14.10 (python-build-standalone, aarch64-apple-darwin)")
        #expect(entries.map(\.component) == ["_hashlib", "_sqlite3", "_ssl", "cpython", "zlib"])
        #expect(entries[1] == .init(component: "_sqlite3", licenses: "Zlib", files: ["LICENSE.sqlite.txt", "LICENSE.zlib.txt"]))
        #expect(entries[3].licenses == "Python-2.0, CNRI-Python")
    }

    @Test func eachFileIsANoticeWithTheModulesThatUseIt() throws {
        let url = try Self.folder()
        defer { try? FileManager.default.removeItem(at: url) }
        let notices = try PythonNotices.load(from: url)
        #expect(notices.heading?.hasPrefix("Python 3.14.10") == true)
        // CPython first, then by name.
        #expect(notices.notices.map(\.name) == ["CPython", "OpenSSL", "SQLite", "zlib"])
        let byFile = Dictionary(uniqueKeysWithValues: notices.notices.map { ($0.file, $0) })
        #expect(byFile["LICENSE.openssl-3.txt"]?.usedBy == ["_hashlib", "_ssl"])
        #expect(byFile["LICENSE.zlib.txt"]?.usedBy == ["_sqlite3", "zlib"])
        #expect(byFile["LICENSE.cpython.txt"]?.usedBy == [])
        #expect(byFile["LICENSE.sqlite.txt"]?.text == "The text of LICENSE.sqlite.txt.\n")
    }

    @Test func aFileTheIndexMissesIsStillShown() throws {
        let url = try Self.folder(extra: ["LICENSE.newlib.txt"])
        defer { try? FileManager.default.removeItem(at: url) }
        let notices = try PythonNotices.load(from: url)
        #expect(notices.notices.contains { $0.file == "LICENSE.newlib.txt" && $0.name == "newlib" && $0.usedBy.isEmpty })
    }

    @Test func withoutAnIndexTheFilesAreStillShown() throws {
        let url = try Self.folder(index: nil)
        defer { try? FileManager.default.removeItem(at: url) }
        let notices = try PythonNotices.load(from: url)
        #expect(notices.heading == nil)
        #expect(notices.notices.count == 4)
    }

    @Test func whatTheAppShowsDependsOnTheBuiltInPython() throws {
        let url = try Self.folder()
        defer { try? FileManager.default.removeItem(at: url) }
        let executable = URL(filePath: "/bin/sh")
        // No built-in Python, as in a development build.
        #expect(PythonNotices.bundled(folder: url, interpreter: nil) == .noBuiltInPython)
        #expect(PythonNotices.bundled(folder: url, interpreter: url.appending(path: "python3")) == .noBuiltInPython)
        // A Python with its notices, and one without them.
        guard case .notices(let notices) = PythonNotices.bundled(folder: url, interpreter: executable) else {
            Issue.record("the notices weren't read")
            return
        }
        #expect(notices.notices.count == 4)
        let empty = FileManager.default.temporaryDirectory.appending(path: "amv-no-notices-\(UUID().uuidString)")
        #expect(PythonNotices.bundled(folder: empty, interpreter: executable) == .missing)
        #expect(PythonNotices.bundled(folder: nil, interpreter: executable) == .missing)
    }

    @Test func knownLibrariesHaveTheirOwnNames() {
        #expect(PythonNotices.displayName(of: "LICENSE.openssl-3.txt") == "OpenSSL")
        #expect(PythonNotices.displayName(of: "LICENSE.zstd.txt") == "Zstandard")
        #expect(PythonNotices.displayName(of: "LICENSE.liblzma.txt") == "liblzma (XZ Utils)")
    }
}
