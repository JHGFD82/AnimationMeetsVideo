import Foundation
import UniformTypeIdentifiers

/// Backups of projects kept outside them, in a folder beside the
/// project's package, as After Effects keeps its auto-saves: if a
/// project's package is deleted or damaged, a backup brings it back.
/// Each project's backups have a folder of their own there, named for its
/// package, which no other project in the same folder can share.
///
/// A backup is an `.amvbackup` package holding what a project needs to be
/// opened on its own: its `project.json`, its `Media/`, its
/// `Reference/` (the original files' pictures, sound and scores, which
/// can't be made again once a file is replaced), its `Scripts/`, and
/// `backup.json`, which
/// says where the project was and when this was taken. Media the project
/// refers to in place stays where it is and isn't copied. The cache and
/// the package's own autosaves are left out; they can be made again.
///
/// Each file is copied from the previous backup when it is unchanged, so
/// on an APFS volume it is a clone that takes no space: only the first
/// backup on a disk copies the project's media for real, and later ones
/// cost what changed. Being on the project's own volume, backups cost
/// nothing, but don't survive that disk failing.
///
/// A backup's `Media/` is excluded from Time Machine and other backup
/// tools: they don't keep clones shared, so each backup's footage would
/// be stored again in full, and they already back up the same files in
/// the project's own package.
///
/// Opening a backup never touches the project it came from: it becomes a
/// new project beside it, "Name from backup 2026-10-24 14.30".
enum ProjectBackups {
    static let fileExtension = "amvbackup"
    /// The backup type the app bundle declares (`Packaging/Info.plist`).
    static let typeIdentifier = "com.jhgfd.animationmeetsvideo.backup"
    static let type: UTType = UTType(typeIdentifier)
        ?? UTType(filenameExtension: fileExtension, conformingTo: .package)
        ?? .package
    static let infoFileName = "backup.json"
    /// Backups kept per project; the oldest go first.
    static let kept = 10
    /// The folder beside a project's package that its backups go in.
    static let folderName = "Animation Meets Video Backups"

    /// What a backup says about itself.
    struct Info: Codable, Equatable {
        /// The project package it was taken of.
        var originalProject: String
        var projectName: String
        /// When it was taken, as ISO 8601 text, so the file reads plainly.
        var created: String
        var formatVersion = 1

        init(originalProject: String, projectName: String, createdAt: Date) {
            self.originalProject = originalProject
            self.projectName = projectName
            created = createdAt.ISO8601Format()
        }

        var createdAt: Date {
            (try? Date(created, strategy: .iso8601)) ?? .distantPast
        }
    }

    /// The folder of backups beside the package at `packageURL`, shared
    /// by the projects in the same folder.
    static func location(forPackage packageURL: URL) -> URL {
        packageURL.standardizedFileURL.deletingLastPathComponent()
            .appending(path: folderName, directoryHint: .isDirectory)
    }

    /// The folder the package's own backups are kept in: one in
    /// `location(forPackage:)` named for the package, so two projects can
    /// only share it by having had the same file name in the same folder.
    static func folder(forPackage packageURL: URL) -> URL {
        let name = packageURL.standardizedFileURL.deletingPathExtension().lastPathComponent
        return location(forPackage: packageURL).appending(path: name.isEmpty ? "Untitled" : name, directoryHint: .isDirectory)
    }

    /// Where to look for a project's backups: its own folder, or the
    /// backups folder beside it before it has one (or after it was renamed,
    /// when its backups are under the old name), or the project's folder
    /// before there are any.
    static func folderToBrowse(forPackage packageURL: URL) -> URL {
        func isFolder(_ url: URL) -> Bool {
            var isFolder: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && isFolder.boolValue
        }
        let own = folder(forPackage: packageURL), shared = location(forPackage: packageURL)
        return isFolder(own) ? own : isFolder(shared) ? shared : packageURL.standardizedFileURL.deletingLastPathComponent()
    }

    // MARK: - Writing

    /// Writes a backup of `project`, saved in `packageURL`, into its folder
    /// beside the package, and deletes the oldest there past `kept`.
    /// Returns the backup.
    ///
    /// Only where the disk clones files, as APFS does (decision D12): each
    /// backup holds the project's media, which a clone costs nothing to
    /// keep; elsewhere every backup copied all of it again, up to ten kept,
    /// with saves waiting behind it (code-review-notes.md, F73). There it
    /// throws `NeedsAPFS` and writes nothing. `clones` says whether the
    /// disk of a folder clones; a test stands in for it.
    @discardableResult
    static func write(
        _ project: EditingProject, packageURL: URL, now: Date = Date(),
        clones: (URL) -> Bool = ProjectBackups.volumeClones
    ) throws -> URL {
        guard clones(packageURL.deletingLastPathComponent()) else { throw NeedsAPFS() }
        let fileManager = FileManager.default
        let folder = folder(forPackage: packageURL)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        removeLeftoverPartials(in: folder)
        let previous = backups(in: folder).last

        let name = "\(SafeFileName.make(project.name, fallback: "Project")) \(stamp(now)).\(fileExtension)"
        let destination = uniqueURL(folder.appending(path: name, directoryHint: .isDirectory))
        // Written beside it under a name no listing takes for a backup, and
        // renamed into place once whole, so a backup cut off half-way is
        // never offered.
        let partial = folder.appending(path: ".\(UUID().uuidString).partial", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: partial, withIntermediateDirectories: true)
        do {
            try ProjectStore.encode(project, packageURL: packageURL)
                .write(to: partial.appending(path: ProjectStore.projectFileName), options: .atomic)
            for subfolder in [ProjectStore.mediaFolderName, ProjectStore.referenceFolderName, ProjectStore.scriptsFolderName] {
                try copyTree(subfolder, of: packageURL, into: partial, reusing: previous)
            }
            setMediaExcludedFromBackup(true, in: partial)
            let info = Info(originalProject: packageURL.path, projectName: project.name, createdAt: now)
            try JSONFile.encode(info).write(to: partial.appending(path: infoFileName), options: .atomic)
            try fileManager.moveItem(at: partial, to: destination)
        } catch {
            try? fileManager.removeItem(at: partial)
            throw error
        }

        for old in backups(in: folder).dropLast(kept) {
            try? fileManager.removeItem(at: old)
        }
        return destination
    }

    /// Why no backup was made beside a project on a disk that doesn't
    /// clone files.
    struct NeedsAPFS: LocalizedError {
        var errorDescription: String? {
            "Backups beside a project are made only on an APFS disk, and this project\u{2019}s disk isn\u{2019}t one. The project\u{2019}s own autosaves go on."
        }
    }

    /// Whether the disk `folder` is on clones files; false when it can't
    /// be told.
    static func volumeClones(_ folder: URL) -> Bool {
        (try? folder.resourceValues(forKeys: [.volumeSupportsFileCloningKey]).volumeSupportsFileCloning) ?? false
    }

    /// Deletes what backups cut off in `folder` left: the app quitting
    /// while one copied (quitting doesn't wait for it), a crash or a power
    /// cut. Hidden and never listed, they were never deleted either, and
    /// off APFS each holds a real copy of the media (code-review-notes.md,
    /// F127). The folder is this project's alone, and its backups are
    /// written one at a time, so none of them is under way.
    static func removeLeftoverPartials(in folder: URL) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasPrefix(".") && name.hasSuffix(".partial") {
            try? FileManager.default.removeItem(at: folder.appending(path: name, directoryHint: .isDirectory))
        }
    }

    /// The backups in `folder`, oldest first by when each says it was taken.
    /// Not by name: names begin with the project's, so after renaming it
    /// every new backup sorted first and was deleted as the oldest as soon
    /// as it was written, and their local times don't sort across the hour
    /// repeated when clocks go back.
    static func backups(in folder: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names
            .filter { $0.hasSuffix(".\(fileExtension)") && !$0.hasPrefix(".") }
            .map { name -> (url: URL, taken: Date) in
                let url = folder.appending(path: name, directoryHint: .isDirectory)
                return (url, (try? readInfo(of: url).createdAt) ?? .distantPast)
            }
            .sorted { ($0.taken, $0.url.lastPathComponent) < ($1.taken, $1.url.lastPathComponent) }
            .map(\.url)
    }

    /// Copies `subfolder` of the package into the backup, each file from
    /// the previous backup instead when it holds the same file (same size
    /// and modification date), which on APFS is a clone that takes no space.
    private static func copyTree(_ subfolder: String, of packageURL: URL, into backup: URL, reusing previous: URL?) throws {
        let fileManager = FileManager.default
        let source = packageURL.appending(path: subfolder, directoryHint: .isDirectory)
        guard let walker = fileManager.enumerator(
            at: source, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let sourcePath = source.standardizedFileURL.resolvingSymlinksInPath().path
        for case let file as URL in walker {
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
            guard values.isRegularFile == true, !file.lastPathComponent.hasSuffix(".partial") else { continue }
            let path = file.standardizedFileURL.resolvingSymlinksInPath().path
            let relative = subfolder + "/" + path.dropFirst(sourcePath.count + 1)
            let target = backup.appending(path: relative)
            try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let previous, let earlier = sameFile(previous.appending(path: relative), as: values) {
                try fileManager.copyItem(at: earlier, to: target)
            } else {
                try fileManager.copyItem(at: file, to: target)
            }
        }
    }

    /// Marks or unmarks the package's `Media/` as excluded from backup,
    /// when it has one.
    static func setMediaExcludedFromBackup(_ excluded: Bool, in packageURL: URL) {
        var media = packageURL.appending(path: ProjectStore.mediaFolderName, directoryHint: .isDirectory)
        guard FileManager.default.fileExists(atPath: media.path) else { return }
        var values = URLResourceValues()
        values.isExcludedFromBackup = excluded
        try? media.setResourceValues(values)
    }

    /// `candidate`, when it is the same file as one with `values`.
    private static func sameFile(_ candidate: URL, as values: URLResourceValues) -> URL? {
        guard let other = try? candidate.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              other.fileSize == values.fileSize, other.contentModificationDate == values.contentModificationDate
        else { return nil }
        return candidate
    }

    // MARK: - Restoring

    static func readInfo(of backup: URL) throws -> Info {
        try JSONDecoder().decode(Info.self, from: Data(contentsOf: backup.appending(path: infoFileName)))
    }

    /// The name a restored project gets: "Name from backup 2026-10-24 14.30".
    static func restoredName(for info: Info) -> String {
        "\(SafeFileName.make(info.projectName, fallback: "Project")) from backup \(stamp(info.createdAt, seconds: false))"
    }

    /// Where a restored project goes when nothing else is asked: beside the
    /// project the backup was taken of, if that folder is still there.
    static func defaultRestoreFolder(for info: Info) -> URL? {
        let folder = URL(fileURLWithPath: info.originalProject).deletingLastPathComponent()
        return FileManager.default.isWritableFile(atPath: folder.path) ? folder : nil
    }

    /// Makes the backup a new project in `folder`, named for the backup so
    /// it is never mistaken for the original, which is left untouched.
    /// Returns the new package.
    static func restore(_ backup: URL, into folder: URL) throws -> URL {
        let fileManager = FileManager.default
        let info = try readInfo(of: backup)
        let name = restoredName(for: info)
        let destination = uniqueURL(folder.appending(path: "\(name).\(ProjectStore.packageExtension)", directoryHint: .isDirectory))
        try fileManager.copyItem(at: backup, to: destination)
        do {
            try fileManager.removeItem(at: destination.appending(path: infoFileName))
            try makeNewProject(in: destination, named: destination.deletingPathExtension().lastPathComponent)
            // The copy carries the backup's exclusion, but a project's
            // media is the person's work and should be backed up.
            setMediaExcludedFromBackup(false, in: destination)
            try ProjectStore.preparePackage(at: destination)
            ProjectStore.markAsPackage(destination)
        } catch {
            try? fileManager.removeItem(at: destination)
            throw error
        }
        return destination
    }

    /// Sets the name in a package's `project.json` and gives it an ID of
    /// its own, so the restored project and the original are told apart
    /// by ID as well as by place; the rest is untouched and is written in
    /// the app's own form at its next save.
    private static func makeNewProject(in packageURL: URL, named name: String) throws {
        let file = packageURL.appending(path: ProjectStore.projectFileName)
        guard var object = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any] else { return }
        object["name"] = name
        object["id"] = UUID().uuidString
        try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
            .write(to: file, options: .atomic)
    }

    // MARK: - Names

    private static func stamp(_ date: Date, seconds: Bool = true) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = seconds ? "yyyy-MM-dd HH.mm.ss" : "yyyy-MM-dd HH.mm"
        return formatter.string(from: date)
    }

    /// `url`, or with " 2", " 3" and on before its extension when taken.
    private static func uniqueURL(_ url: URL) -> URL {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: url.path) else { return url }
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var number = 2
        while true {
            let candidate = url.deletingLastPathComponent().appending(path: "\(base) \(number).\(ext)", directoryHint: .isDirectory)
            if !fileManager.fileExists(atPath: candidate.path) { return candidate }
            number += 1
        }
    }
}
