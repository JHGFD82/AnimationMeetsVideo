import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Files that go, come back or change while a project is open
/// (code-review-notes.md, F34, F75 and F76).
@MainActor
@Suite(.serialized) struct MissingFileTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "amv-missing-\(UUID().uuidString)")

    private func cleanUp() { try? FileManager.default.removeItem(at: root) }

    private func makeMovie() async throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appending(path: "shot.mov")
        try await ReviewFixtures.writeMovie(to: url, picture: .held(hold: 1), timing: .constant(CMTime(value: 1, timescale: 24)), count: 24)
        return url
    }

    /// How a clip plays its file.
    enum Use: String, CaseIterable { case plain, spedUp, input }

    /// A project whose root timeline plays the movie at `url` as `use`.
    private func project(playing url: URL, as use: Use) async throws -> EditingProject {
        var project = EditingProject.empty
        let media = try await MediaImporter.importClip(at: url, packageURL: nil)
        let root = project.rootTimelineID
        let stays = project.importClip(try await other(), intoTimeline: root)
        if use == .input {
            project.addMedia(media)
            var matte = Effect(kind: .matte)
            matte.input = EffectInput(source: .asset(media.id))
            project.editClip(try #require(stays).clipID, in: root) { $0.effects = [matte] }
        } else {
            let found = project.importClip(media, intoTimeline: root)
            let placed = try #require(found)
            if use == .spedUp { project.editClip(placed.clipID, in: root) { $0.time.speed = AnimatedValue(200) } }
        }
        return project
    }

    /// A second movie, which stays.
    private func other() async throws -> MediaClip {
        let url = root.appending(path: "stays.mov")
        try await ReviewFixtures.writeMovie(to: url, picture: .held(hold: 1), timing: .constant(CMTime(value: 1, timescale: 24)), count: 24)
        return try await MediaImporter.importClip(at: url, packageURL: nil)
    }

    private func files(in composed: ComposedTimeline) -> Set<String> {
        Set(composed.composition.tracks.flatMap(\.segments).compactMap { $0.isEmpty ? nil : $0.sourceURL?.lastPathComponent })
    }

    @Test(arguments: Use.allCases)
    func aFileThatGoesWhileOpenPlaysAsAGapAndStopsExportsByName(_ use: Use) async throws {
        defer { cleanUp() }
        let url = try await makeMovie()
        let project = try await project(playing: url, as: use)
        let timeline = project.rootTimelineID
        let controller = MediaReplacementController()
        // Read and kept, as once it has been watched.
        let whole = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: timeline, forPreview: true)
        #expect(files(in: whole).contains("shot.mov"))

        try FileManager.default.removeItem(at: url)
        // An export before the file check has noticed.
        #expect(project.missingMedia(in: timeline) == ["shot"])
        let failure = await #expect(throws: CompositionError.self) {
            _ = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: timeline)
        }
        #expect(failure?.errorDescription?.contains("shot") == true)

        await controller.checkForChanges { project }
        #expect(controller.missingMedia.count == 1)
        let gap = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: timeline, forPreview: true)
        #expect(!files(in: gap).contains("shot.mov"))
    }

    /// Through its movie, which is still there when the file isn't.
    @Test func aMatroskaFileThatGoesWhileOpenPlaysAsAGap() async throws {
        defer { cleanUp() }
        let file = try matroska()
        let project = try await project(playing: file, as: .plain)
        let timeline = project.rootTimelineID
        _ = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: timeline, forPreview: true)

        try FileManager.default.removeItem(at: file)
        let controller = MediaReplacementController()
        await controller.checkForChanges { project }
        let gap = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: timeline, forPreview: true)
        #expect(files(in: gap) == ["stays.mov"])
    }

    private func matroska() throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appending(path: "episode.mkv")
        try FileManager.default.copyItem(at: TestFixtures.openGOP("h264", in: "mkv"), to: file)
        return file
    }

    @Test func aMatroskaFileOfflineAtOpeningPlaysOnceItIsBack() async throws {
        defer { cleanUp() }
        let file = try matroska()
        let package = root.appending(path: "Project.amv")
        try await ProjectStore.save(try await project(playing: file, as: .plain), to: package)
        // As a drive not plugged in: where the file is when it's back is a
        // path the app has made no movie for since it started.
        let away = root.appending(path: "away.mkv"), home = root.appending(path: "drive.mkv")
        let json = package.appending(path: ProjectStore.projectFileName)
        try String(contentsOf: json, encoding: .utf8)
            .replacingOccurrences(of: "episode.mkv", with: "drive.mkv").write(to: json, atomically: true, encoding: .utf8)
        try FileManager.default.moveItem(at: file, to: away)
        let opened = try await ProjectStore.load(from: package)
        let project = opened.project
        #expect(opened.offlineMedia.count == 1)
        let controller = MediaReplacementController()
        controller.markMissing(opened.offlineMedia)

        // Half copied, it can't be read yet, and stays missing.
        let whole = try Data(contentsOf: away)
        try whole.prefix(200).write(to: home)
        await controller.checkForChanges(in: { project }, packageURL: package)
        #expect(controller.missingMedia.count == 1)

        try FileManager.default.removeItem(at: home)
        try FileManager.default.moveItem(at: away, to: home)
        await controller.checkForChanges(in: { project }, packageURL: package)
        #expect(controller.missingMedia.isEmpty)
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID, forPreview: true)
        #expect(files(in: composed).count == 2)
        #expect(MediaFile.readableURL(for: home).path.contains("Project.amv"))
    }

    @Test func aChangedMatroskaFileIsNeverReadThroughItsOldMovie() async throws {
        defer { cleanUp() }
        let file = try matroska()
        let package = root.appending(path: "Project.amv")
        try ProjectStore.preparePackage(at: package)
        let folder = MatroskaMedia.folder(in: package)
        let old = try MatroskaMedia.prepare(file, in: folder)
        #expect(MatroskaMedia.referenceMovie(for: file) == old)

        // Cut short, so that no movie of it can be made.
        let whole = try Data(contentsOf: file)
        try whole.prefix(200).write(to: file)
        #expect(MatroskaMedia.referenceMovie(for: file) == nil)

        // Whole again: made without reopening the project.
        try (whole + Data([0xEC, 0x81, 0x00])).write(to: file)
        let made = try #require(MatroskaMedia.referenceMovie(for: file))
        #expect(made != old)
    }

    /// An export whose file goes partway says which, not how a read failed.
    @Test func aFileGoneDuringAnExportIsNamed() async throws {
        defer { cleanUp() }
        let url = try await makeMovie()
        let project = try await project(playing: url, as: .plain)
        let failed = CompositionError.exportFailed("Cannot Decode")
        func said() -> String? {
            (ExportPreflight.cause(of: failed, in: project, timelineID: project.rootTimelineID) as? CompositionError)?.errorDescription
        }
        #expect(said() == "Cannot Decode")
        try FileManager.default.removeItem(at: url)
        #expect(said()?.contains("shot") == true)
    }
}
