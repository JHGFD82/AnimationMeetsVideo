import AVFoundation
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// An export of the same timeline says the same thing every time: the
/// sound of a clip at twice its speed ends on the same frame, as a movie
/// and as the mix (F142 in docs/code-review-notes.md). On a busy Mac it
/// didn't: beside 14 busy processes the mix mostly rang on 676 frames
/// longer (to 1.0325 s, past `ExportReachTests`' 30 ms) and the movie
/// sometimes did, while alone both ended at 1.0184 s every time. Failing
/// until that is found, so run only when asked, as many exports as
/// `EXPORT_TAIL_RUNS` says, with load beside it to see it:
/// `EXPORT_TAIL_RUNS=8 swift test --filter ExportTailRepeatTests`.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["EXPORT_TAIL_RUNS"] != nil))
struct ExportTailRepeatTests {
    @Test func aSpedUpClipsSoundEndsOnTheSameFrameEveryExport() async throws {
        let runs = Int(ProcessInfo.processInfo.environment["EXPORT_TAIL_RUNS"] ?? "") ?? 8
        let test = try #require(ExportReachTests.cases.first { $0.name == "at twice its speed" })
        var ends: [String: Set<Int>] = [:]
        for _ in 1...runs {
            for kind in ["movie", "mix"] {
                let directory = FileManager.default.temporaryDirectory.appending(path: "amv-tail-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: directory) }
                let project = try await ExportReachTests.project(test, in: directory)
                let exported: URL
                if kind == "movie" {
                    exported = directory.appending(path: "export.mov")
                    _ = try await CompositionExporter.export(project: project, timelineID: project.rootTimelineID, preset: .proRes422, to: exported)
                } else {
                    exported = directory.appending(path: "export.wav")
                    try await AudioExport.exportMix(project: project, timelineID: project.rootTimelineID, loudness: .asMixed, to: exported)
                }
                let last = try await ExportReachTests.windows(of: exported).loud.last ?? -1
                ends[kind, default: []].insert(Int((last * 48_000).rounded()))
            }
        }
        // The last frame heard above -60 dB of the tone, each way.
        #expect(ends["movie"]?.count == 1, "the movie's sound ended on frames \(ends["movie"]?.sorted() ?? [])")
        #expect(ends["mix"]?.count == 1, "the mix's sound ended on frames \(ends["mix"]?.sorted() ?? [])")
        #expect(ends["movie"] == ends["mix"], "movie \(ends["movie"]?.sorted() ?? []), mix \(ends["mix"]?.sorted() ?? [])")
    }
}
