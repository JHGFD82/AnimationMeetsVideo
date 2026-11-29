import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// A saved project whose media was copied into its package, with some
/// reference data beside it. `folder` is where in `root` the package goes.
private struct BackupSandbox {
    let root: URL
    let packageURL: URL
    let project: EditingProject
    let assetID: UUID

    init(folder: String? = nil) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-backup-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        self.root = root
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let footage = root.appending(path: "footage.mov")
        try Data("not really video".utf8).write(to: footage)
        let parent = folder.map { root.appending(path: $0, directoryHint: .isDirectory) } ?? root
        packageURL = parent.appending(path: "Test.amv", directoryHint: .isDirectory)

        var project = EditingProject.empty
        project.name = "Test"
        let asset = MediaClip(
            name: "footage.mov", kind: .video, url: footage,
            duration: CMTime(seconds: 10, preferredTimescale: 600),
            frameRate: 24, colorSpace: .rec709, codecName: "Stub"
        )
        _ = project.importClip(asset, intoTimeline: project.rootTimelineID)
        assetID = asset.id
        try ProjectStore.preparePackage(at: packageURL)
        self.project = try await ProjectStore.save(project, to: packageURL, copying: [asset.id])
        let reference = packageURL.appending(path: "\(ProjectStore.referenceFolderName)/\(asset.id.uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: reference, withIntermediateDirectories: true)
        try Data("pictures".utf8).write(to: reference.appending(path: "thumbnails.bin"))
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: root)
    }
}

@Suite struct ProjectBackupsTests {
    @Test func aBackupHoldsWhatTheProjectNeedsToOpenOnItsOwn() async throws {
        let sandbox = try await BackupSandbox()
        defer { sandbox.cleanUp() }
        let backup = try ProjectBackups.write(sandbox.project, packageURL: sandbox.packageURL)

        #expect(backup.pathExtension == ProjectBackups.fileExtension)
        // In a folder named for the package, in the backups folder beside it.
        #expect(backup.deletingLastPathComponent().lastPathComponent == "Test")
        #expect(backup.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL
            == sandbox.root.appending(path: ProjectBackups.folderName, directoryHint: .isDirectory).standardizedFileURL)
        let fileManager = FileManager.default
        #expect(fileManager.fileExists(atPath: backup.appending(path: ProjectStore.projectFileName).path))
        #expect(fileManager.fileExists(atPath: backup.appending(path: "Media/footage.mov").path))
        #expect(fileManager.fileExists(atPath: backup.appending(path: "Reference/\(sandbox.assetID.uuidString)/thumbnails.bin").path))
        let info = try ProjectBackups.readInfo(of: backup)
        #expect(info.projectName == "Test")
        #expect(info.originalProject == sandbox.packageURL.path)
    }

    @Test func onlyABackupsMediaIsLeftOutOfOtherBackups() async throws {
        let sandbox = try await BackupSandbox()
        defer { sandbox.cleanUp() }
        func isExcluded(_ package: URL) throws -> Bool {
            let media = package.appending(path: ProjectStore.mediaFolderName, directoryHint: .isDirectory)
            return try #require(media.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup as Bool?)
        }
        let backup = try ProjectBackups.write(sandbox.project, packageURL: sandbox.packageURL)
        #expect(try isExcluded(backup))
        #expect(try !isExcluded(sandbox.packageURL))
        // The rest of the backup is still backed up.
        let reference = backup.appending(path: ProjectStore.referenceFolderName, directoryHint: .isDirectory)
        #expect(try reference.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == false)

        let restored = try ProjectBackups.restore(backup, into: sandbox.root)
        #expect(try !isExcluded(restored))
    }

    @Test func browsingStartsInTheProjectsFolderOnceItHasOne() async throws {
        let sandbox = try await BackupSandbox()
        defer { sandbox.cleanUp() }
        let before = ProjectBackups.folderToBrowse(forPackage: sandbox.packageURL)
        #expect(before.standardizedFileURL == sandbox.root.standardizedFileURL)

        let backup = try ProjectBackups.write(sandbox.project, packageURL: sandbox.packageURL)
        let after = ProjectBackups.folderToBrowse(forPackage: sandbox.packageURL)
        #expect(after.standardizedFileURL == backup.deletingLastPathComponent().standardizedFileURL)
        // Another project's backups aren't where this one's are looked for.
        let other = ProjectBackups.folderToBrowse(forPackage: sandbox.root.appending(path: "Other.amv", directoryHint: .isDirectory))
        #expect(other.standardizedFileURL == ProjectBackups.location(forPackage: sandbox.packageURL).standardizedFileURL)
    }

    @Test func onlyTheNewestAreKept() async throws {
        let sandbox = try await BackupSandbox()
        defer { sandbox.cleanUp() }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for minute in 0..<(ProjectBackups.kept + 2) {
            try ProjectBackups.write(
                sandbox.project, packageURL: sandbox.packageURL,
                now: start.addingTimeInterval(Double(minute) * 60)
            )
        }
        let kept = ProjectBackups.backups(in: ProjectBackups.folder(forPackage: sandbox.packageURL))
        #expect(kept.count == ProjectBackups.kept)
        // The two oldest went.
        let newestFirstMinute = try ProjectBackups.readInfo(of: try #require(kept.first)).createdAt
        #expect(newestFirstMinute == start.addingTimeInterval(120))
    }

    /// Off APFS every backup copied all the media again (F73), so backups
    /// are made only where the disk clones files (D12): elsewhere nothing
    /// is written, and the reason says so.
    @Test func noBackupIsMadeWhereTheDiskDoesntClone() async throws {
        let sandbox = try await BackupSandbox()
        defer { sandbox.cleanUp() }
        #expect(throws: ProjectBackups.NeedsAPFS.self) {
            try ProjectBackups.write(sandbox.project, packageURL: sandbox.packageURL, clones: { _ in false })
        }
        let folder = ProjectBackups.location(forPackage: sandbox.packageURL)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(ProjectBackups.NeedsAPFS().localizedDescription.contains("APFS"))
        // The test's own disk clones, as the Mac's internal one does.
        #expect(ProjectBackups.volumeClones(sandbox.root))
    }

    /// A backup cut off while it copied, as by quitting, left a hidden
    /// partial folder that nothing listed or deleted, holding a copy of
    /// the media off APFS (code-review-notes.md, F127). The next backup
    /// deletes it, and leaves the backups that are whole.
    @Test func aBackupCutOffIsClearedByTheNext() async throws {
        let sandbox = try await BackupSandbox()
        defer { sandbox.cleanUp() }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let earlier = try ProjectBackups.write(sandbox.project, packageURL: sandbox.packageURL, now: start)
        let folder = ProjectBackups.folder(forPackage: sandbox.packageURL)
        let cutOff = folder.appending(path: ".\(UUID().uuidString).partial", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: cutOff.appending(path: "Media"), withIntermediateDirectories: true)
        try Data("half a copy".utf8).write(to: cutOff.appending(path: "Media/footage.mov"))

        let later = try ProjectBackups.write(sandbox.project, packageURL: sandbox.packageURL, now: start.addingTimeInterval(60))
        #expect(!FileManager.default.fileExists(atPath: cutOff.path))
        #expect(ProjectBackups.backups(in: folder) == [earlier, later])
    }

    /// Backups begin with the project's name, and were kept by name: once
    /// the project was renamed to sort earlier, each new backup was deleted
    /// as the oldest as soon as it was written.
    @Test func aRenamedProjectsNewBackupIsKept() async throws {
        let sandbox = try await BackupSandbox()
        defer { sandbox.cleanUp() }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var project = sandbox.project
        project.name = "Zeta"
        for minute in 0..<ProjectBackups.kept {
            try ProjectBackups.write(project, packageURL: sandbox.packageURL, now: start.addingTimeInterval(Double(minute) * 60))
        }
        project.name = "Alpha"
        let newest = try ProjectBackups.write(project, packageURL: sandbox.packageURL, now: start.addingTimeInterval(3_600))
        let kept = ProjectBackups.backups(in: ProjectBackups.folder(forPackage: sandbox.packageURL))
        #expect(FileManager.default.fileExists(atPath: newest.path))
        #expect(kept.last == newest)
        #expect(kept.count == ProjectBackups.kept)
    }

    /// Projects of the same name in different folders keep their backups
    /// apart, so the busier one can't push out the other's.
    @Test func sameNamedProjectsElsewhereKeepTheirOwnBackups() async throws {
        let first = try await BackupSandbox(folder: "A")
        defer { first.cleanUp() }
        let second = try await BackupSandbox(folder: "B")
        defer { second.cleanUp() }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        try ProjectBackups.write(first.project, packageURL: first.packageURL, now: start)
        for minute in 1...(ProjectBackups.kept + 2) {
            try ProjectBackups.write(
                second.project, packageURL: second.packageURL, now: start.addingTimeInterval(Double(minute) * 60)
            )
        }

        let firsts = ProjectBackups.backups(in: ProjectBackups.folder(forPackage: first.packageURL))
        #expect(firsts.count == 1)
        #expect(try firsts.first.map(ProjectBackups.readInfo(of:))?.originalProject == first.packageURL.path)
        #expect(ProjectBackups.backups(in: ProjectBackups.folder(forPackage: second.packageURL)).count == ProjectBackups.kept)
    }

    @Test func restoringMakesANewProjectAndLeavesTheOriginal() async throws {
        let sandbox = try await BackupSandbox()
        defer { sandbox.cleanUp() }
        let originalJSON = try Data(contentsOf: sandbox.packageURL.appending(path: ProjectStore.projectFileName))
        let backup = try ProjectBackups.write(sandbox.project, packageURL: sandbox.packageURL)
        let info = try ProjectBackups.readInfo(of: backup)
        #expect(ProjectBackups.defaultRestoreFolder(for: info)?.standardizedFileURL.path == sandbox.root.standardizedFileURL.path)

        let restored = try ProjectBackups.restore(backup, into: sandbox.root)
        #expect(restored.lastPathComponent.hasPrefix("Test from backup "))
        #expect(restored.pathExtension == ProjectStore.packageExtension)
        #expect(!FileManager.default.fileExists(atPath: restored.appending(path: ProjectBackups.infoFileName).path))
        #expect(try Data(contentsOf: sandbox.packageURL.appending(path: ProjectStore.projectFileName)) == originalJSON)

        // Fake footage: found when the file is there, as the real importer
        // would read it.
        let loaded = try await ProjectStore.load(from: restored) { url in
            guard FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileNoSuchFile) }
            return MediaClip(
                name: url.lastPathComponent, kind: .video, url: url,
                duration: CMTime(seconds: 10, preferredTimescale: 600),
                frameRate: 24, colorSpace: .rec709, codecName: "Stub"
            )
        }
        #expect(loaded.project.name == restored.deletingPathExtension().lastPathComponent)
        #expect(loaded.project.id != sandbox.project.id)
        #expect(loaded.missingMedia.isEmpty)
        let media = try #require(loaded.project.clips.first?.url)
        #expect(ProjectStore.isInside(media, package: restored))
    }
}
