import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Closing a project stops its analysis (code-review-notes.md, F132).
/// The worker held the analysis while it ran, so every asset still
/// queued was analyzed after the window had gone, and each result was
/// written into a package whose lock had been let go.
@MainActor
@Suite(.serialized) struct ClosingStopsWorkTests {
    @Test func closingAProjectStopsItsAnalysis() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-closing-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Cut.amv", directoryHint: .isDirectory)
        try ProjectStore.preparePackage(at: url)
        try await ProjectStore.save(EditingProject.empty, to: url)
        let session = ProjectSession()
        #expect(await session.open(url))

        let gate = Gate()
        let started = Counter()
        let analysis = session.analysis
        analysis.backend.scoreFrames = { _, _ in
            started.add()
            await gate.wait()
            return ChangeScoreTrack(timescale: 600, times: [0, 1], scores: [0, 1])
        }
        analysis.backend.captureReference = { _, _ in throw NSError(domain: "test", code: 1) }
        analysis.backend.capturePictures = { _, _, _ in ReferenceThumbnails(frames: []) }
        analysis.backend.detectBeats = { _, _ in BeatTrack.none() }
        let written = Counter()
        analysis.backend.perform = { package, body in written.add(); try body(package) }

        var project = session.project
        let ids = [UUID(), UUID()]
        project.clips = ids.map {
            MediaClip(
                id: $0, name: "a.mov", kind: .video, url: URL(fileURLWithPath: "/dev/null"),
                duration: CMTime(seconds: 1, preferredTimescale: 600), frameRate: 24, colorSpace: .rec709, codecName: "Test"
            )
        }
        analysis.update(with: project)
        try await waitUntil("the first asset's scoring to start") { started.value == 1 }
        let writesBefore = written.value

        session.close()
        gate.open()
        try await Task.sleep(for: .milliseconds(300))

        #expect(started.value == 1)
        #expect(written.value == writesBefore)
        #expect(analysis.tracks.isEmpty)
    }
}

/// Counts calls from any thread.
final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}
