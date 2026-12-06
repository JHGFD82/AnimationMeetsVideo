import CoreMedia
import Foundation
import UniformTypeIdentifiers

struct ProjectLoadResult {
    var project: EditingProject
    /// Media files referenced by the project that couldn't be opened. Their
    /// assets and clips stay in the project, offline (see `offlineMedia`).
    var missingMedia: [URL]
    /// The assets whose file couldn't be opened, kept from what the project
    /// saved about them so that saving doesn't lose them or their clips.
    var offlineMedia: [UUID] = []
    /// Assets whose file differs from the one the project last accepted, so
    /// it was swapped outside the app and needs a sync check.
    var changedMedia: [UUID] = []
    /// Saved change scores found in `Reference/`, by asset ID. Assets with no
    /// entry haven't been analyzed yet.
    var changeScores: [UUID: ChangeScoreTrack] = [:]
    /// Saved beats found in `Reference/`, by asset ID, likewise.
    var beats: [UUID: BeatTrack] = [:]
    /// Saved reference data of each asset's original file, by asset ID.
    var references: [UUID: AssetReference] = [:]
    /// Assets whose reference thumbnails are saved. The pictures themselves
    /// are read with `readThumbnails` when needed.
    var assetsWithThumbnails: Set<UUID> = []
    /// The file each loaded score and beat result was computed from. Results
    /// whose record is missing or no longer fits the asset's file are not
    /// loaded at all; `rejectedAnalysis` says why, and they are analyzed again.
    var analysisSources = AnalysisSources()
    /// The original footage's saved scores, by asset ID, for aligning a
    /// replacement. Not loaded for an asset whose original was forgotten.
    var originalScores: [UUID: ChangeScoreTrack] = [:]
    var rejectedAnalysis: [UUID: [AnalysisKind: AnalysisRejection]] = [:]
    /// What became of music on timelines other than Main, for a file from
    /// before music was the whole project's.
    var musicConversion = MusicConversion()
}

/// A media file that saving would copy into the project package.
struct MediaCopyCandidate {
    var clipID: UUID
    var sourceURL: URL
    var byteCount: Int64
    /// True when the copy is an instant copy-on-write clone that uses no
    /// extra disk space (same APFS volume).
    var isClone: Bool
}

enum ProjectStore {
    static let packageExtension = "amv"
    /// The project type the app bundle declares (`Packaging/Info.plist`).
    static let packageTypeIdentifier = "com.jhgfd.animationmeetsvideo.project"
    /// The project package type. Run without the bundle (`swift run`) the
    /// system doesn't know the declared identifier, so the type is made
    /// from the extension instead.
    static let packageType: UTType = UTType(packageTypeIdentifier)
        ?? UTType(filenameExtension: packageExtension, conformingTo: .package)
        ?? .package
    static let projectFileName = "project.json"
    static let mediaFolderName = "Media"
    /// The project's Python scripts (see docs/python-scripting.md): the
    /// person's work, copied by Save As and backups, never deleted.
    static let scriptsFolderName = "Scripts"
    static let referenceFolderName = "Reference"
    static let cacheFolderName = "Cache"
    static let backupsFolderName = "Backups"
    static let lockFileName = ".lock"

    /// Resolves what the user picked to the package directory: either the
    /// package itself or the `project.json` inside it.
    static func packageURL(forSelection url: URL) -> URL {
        url.lastPathComponent == projectFileName ? url.deletingLastPathComponent() : url
    }

    /// Throws `notAProject` unless the folder contains a project file.
    static func validatePackage(at packageURL: URL) throws {
        let fileURL = packageURL.appending(path: projectFileName)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw ProjectStoreError.notAProject(packageURL.lastPathComponent)
        }
    }

    // MARK: Package layout

    /// Gets `packageURL` ready to be saved into, once `ask` has answered
    /// every question about the save: nothing on disk changes before it
    /// returns, so a cancel (nil) leaves the destination exactly as it
    /// was. Then an existing package being replaced goes to the Trash and
    /// the package is prepared. Returns `ask`'s answer. `creatingPackage`
    /// is false for a save into the package already open, which mustn't
    /// be made again where it was if it has just been moved (F123).
    @MainActor
    static func prepareSaveDestination<Answer: Sendable>(
        at packageURL: URL, replacingExisting: Bool, creatingPackage: Bool = true, after ask: () -> Answer?
    ) async throws -> Answer? {
        guard let answer = ask() else { return nil }
        if replacingExisting {
            try await trashPackage(at: packageURL, checkingLock: true)
        }
        try preparePackage(at: packageURL, creating: creatingPackage)
        return answer
    }

    /// Creates the package directory and its standard subfolders. Safe to
    /// call on an existing package. Not `creating`, the package must be
    /// there already, and `PackageNotFound` is thrown when it isn't:
    /// for a save into the package open, which made the package again
    /// where it had been when it was moved between the save's check and
    /// its write (code-review-notes.md, F123).
    static func preparePackage(at packageURL: URL, creating: Bool = true) throws {
        let fileManager = FileManager.default
        for folder in [mediaFolderName, referenceFolderName, cacheFolderName, backupsFolderName] {
            let url = packageURL.appending(path: folder, directoryHint: .isDirectory)
            if creating {
                try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
            } else {
                try makeFolder(url, inPackage: packageURL)
            }
        }

        // The cache is disposable and shouldn't be backed up or synced.
        var cacheURL = packageURL.appending(path: cacheFolderName, directoryHint: .isDirectory)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? cacheURL.setResourceValues(values)

        let ignoreURL = packageURL.appending(path: ".gitignore")
        if !fileManager.fileExists(atPath: ignoreURL.path) {
            try "\(cacheFolderName)/\n\(backupsFolderName)/\n\(lockFileName)\n\(ViewStateFile.fileName)\n".write(to: ignoreURL, atomically: true, encoding: .utf8)
        } else {
            // One written before the view state was kept doesn't list it.
            try ignore(ViewStateFile.fileName, in: packageURL)
        }
        markAsPackage(packageURL)
    }

    /// Adds `name` to the package's `.gitignore` when it doesn't list it.
    /// A package without one is left so; the person's own lines stay.
    static func ignore(_ name: String, in packageURL: URL) throws {
        let ignoreURL = packageURL.appending(path: ".gitignore")
        guard let text = try? String(contentsOf: ignoreURL, encoding: .utf8) else { return }
        let listed = text.split(whereSeparator: \.isNewline).contains { line in
            let entry = line.trimmingCharacters(in: .whitespaces)
            return entry == name || entry == "/" + name
        }
        guard !listed else { return }
        let separator = text.isEmpty || text.hasSuffix("\n") ? "" : "\n"
        try (text + separator + name + "\n").write(to: ignoreURL, atomically: true, encoding: .utf8)
    }

    /// Sets the folder's package flag, so Finder and open and save panels
    /// show it as one item even where no installed app declares `.amv`.
    /// The flag is file metadata that some copies drop (zip, git, some
    /// sync services), so it's set again on every open and save.
    static func markAsPackage(_ packageURL: URL) {
        var url = packageURL
        var values = URLResourceValues()
        values.isPackage = true
        try? url.setResourceValues(values)
    }
}

enum ProjectStoreError: LocalizedError {
    case noTimelines
    case notAProject(String)
    case unsupportedVersion(Int?)
    /// A project file with something in it this version doesn't recognize,
    /// and where (see `StrictJSON`).
    case invalidFile(String)
    case invalidTime(String)
    case locked(String?)
    /// A project on a volume without file locks, which can't be replaced
    /// safely: it may be open on another Mac.
    case cantLock(String)

    var errorDescription: String? {
        switch self {
        case .noTimelines:
            "The project file doesn't contain any timelines."
        case .notAProject(let name):
            "“\(name)” isn't an Animation Meets Video project (no project.json inside)."
        case .unsupportedVersion(let version):
            if let version, version > ProjectFile.currentVersion {
                "This project was saved by a newer version of the app (format version \(version))."
            } else if let version {
                "This project uses format version \(version), which this version of the app can't open."
            } else {
                "This project file has no supported format version."
            }
        case .invalidFile(let detail):
            "The project can't be opened. \(detail)"
        case .locked(let holder):
            if let holder {
                "This project is already open in \(holder). Close it there first."
            } else {
                "This project is already open in another window or app. Close it there first."
            }
        case .cantLock(let name):
            "\u{201C}\(name)\u{201D} is on a disk that can\u{2019}t lock files, so there\u{2019}s no telling whether it\u{2019}s open on another Mac, and it isn\u{2019}t replaced. Choose another name or place."
        case .invalidTime(let text):
            "“\(text)” isn't a valid time. Use a rational number of seconds such as 1001/24000s or 5s."
        }
    }
}

extension DecodingError {
    /// A decoding failure that got past `StrictJSON`, which should not
    /// happen, worded like its errors.
    var sentenceForProject: String {
        func path(_ codingPath: [CodingKey]) -> String {
            var text = ""
            for key in codingPath {
                if let index = key.intValue {
                    text += "[\(index)]"
                } else {
                    text = StrictJSON.join(text, key.stringValue)
                }
            }
            return text.isEmpty ? "the top level of the file" : text
        }
        switch self {
        case .keyNotFound(let key, let context):
            return "Missing \"\(key.stringValue)\" at \(path(context.codingPath))."
        case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context):
            return "\(context.debugDescription) at \(path(context.codingPath))."
        @unknown default:
            return "The file couldn't be read."
        }
    }
}
