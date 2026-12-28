import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// How often an export's sound read stalls for sound that ends with the
/// timeline, whose time-pitch stage has as little as 40 ms to drain in
/// (F249 in docs/code-review-notes.md): read as the timeline holds it, and
/// drained past its end, as exports read it.
///
///     EXPORT_SOUND_STALL=<reads> swift test --filter ExportSoundStallProbe
///
/// `EXPORT_SOUND_STALL_WIDTH` (4) reads are made at once. Run it alone:
/// each stalled read is left behind, holding a thread.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["EXPORT_SOUND_STALL"] != nil))
struct ExportSoundStallProbe {
    @Test func readsOfSoundEndingWithTheTimeline() async throws {
        let environment = ProcessInfo.processInfo.environment
        let reads = Int(environment["EXPORT_SOUND_STALL"] ?? "") ?? 60
        let width = max(1, Int(environment["EXPORT_SOUND_STALL_WIDTH"] ?? "") ?? 4)
        let cases = ExportReachTests.cases.filter { $0.name.contains("cut to make room") }
        try #require(!cases.isEmpty)
        for test in cases {
            let directory = FileManager.default.temporaryDirectory.appending(path: "amv-sound-stall-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let project = try await ExportReachTests.project(test, in: directory)
            for drainsPastEnd in [false, true] {
                var stalled = 0
                for start in stride(from: 0, to: reads, by: width) {
                    stalled += try await withThrowingTaskGroup(of: Bool.self) { group in
                        for _ in start..<min(start + width, reads) {
                            group.addTask { try await Self.stalls(project, drainsPastEnd: drainsPastEnd) }
                        }
                        return try await group.reduce(0) { $0 + ($1 ? 1 : 0) }
                    }
                }
                print("ExportSoundStallProbe: \(test.name), \(drainsPastEnd ? "drained past the end" : "as the timeline holds it"): \(stalled) of \(reads) reads stalled")
                if drainsPastEnd { #expect(stalled == 0, "\(test.name): \(stalled) of \(reads) reads stalled") }
            }
        }
    }

    /// Whether a read of the project's mix stalled, at first or again.
    private static func stalls(_ project: EditingProject, drainsPastEnd: Bool) async throws -> Bool {
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        var mix = try await TapFreeMix.prepare(
            composed, curves: MixCurves(MixCurves.of(project)), sampleRate: 48_000, drainsPastEnd: drainsPastEnd
        )
        mix.patience = .seconds(5)
        return try await SampleReading.run { [mix] _ in
            do {
                return try mix.read { _, _, _, _ in }.retries > 0
            } catch is CompositionError {
                return true
            }
        }
    }
}
