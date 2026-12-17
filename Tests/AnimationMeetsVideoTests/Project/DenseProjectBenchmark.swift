import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Times what a saved project costs outside the interface
/// (`UIResponsivenessBenchmark` times that): opening it, saving it,
/// recording an edit for undo and undoing it, building its composition,
/// drawing an exact frame anywhere in it, making its ProRes copies, and
/// exporting it with and without its background renders and as ProRes
/// 4444, with the process's peak memory after each and the last export's
/// frames counted; and working out the Timeline menu's state. Works on a
/// copy of the package at `AMV_PROJECT` in the temporary folder, so the
/// project is never written. Prints a table; no time is asserted.
///
///     swift build -c release -Xswiftc -enable-testing --build-tests
///     DENSE_BENCHMARK=1 AMV_PROJECT=<package> swift test -c release \
///         -Xswiftc -enable-testing --skip-build --filter DenseProjectBenchmark
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["DENSE_BENCHMARK"] != nil))
struct DenseProjectBenchmark {
    private static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    nonisolated private static func draw(_ time: CMTime, with generator: HandedOver<AVAssetImageGenerator>) async throws {
        _ = try await generator.value.image(at: time)
    }

    private var rows: [String] = []

    private mutating func time(_ what: String, runs: Int = 1, _ body: (Int) async throws -> Void) async rethrows {
        var times: [Double] = []
        for run in 0..<runs {
            let start = ContinuousClock.now
            try await body(run)
            times.append(Self.seconds(.now - start) * 1000)
        }
        times.sort()
        let row = what.padding(toLength: 44, withPad: " ", startingAt: 0)
            + String(format: "%5d %10.2f %10.2f %10.2f %8d", runs, times[0], times[times.count / 2], times[times.count - 1], ProcessMemory.peakMegabytes)
        print("DenseProjectBenchmark: \(row)")
        rows.append(row)
    }

    @Test mutating func run() async throws {
        let source = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["AMV_PROJECT"]))
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-dense-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let package = root.appending(path: "Dense.amv", directoryHint: .isDirectory)
        try FileManager.default.copyItem(at: source, to: package)

        var project = try await ProjectStore.load(from: package).project
        let t = project.rootTimelineID
        let timeline = try #require(project.timeline(id: t))
        let length = timeline.duration.seconds
        let clips = timeline.layers.reduce(0) { $0 + $1.clips.count }
        print("DenseProjectBenchmark: \(clips) clips, \(String(format: "%.1f", length)) s at \(timeline.frameSize), \(timeline.frameRate) fps")

        // The Timeline menu's state, worked out once a frame while a
        // timeline plays (`TimelineMenuStatePublisher`).
        let all = timeline.layers.flatMap(\.clips)
        let picked = TimelineMenuState.Selection(clips: Set(all.prefix(1).map(\.id)), canDelete: true)
        let freezable = Set(all.map(\.id))
        await time("work out the Timeline menu", runs: 200) { run in
            _ = TimelineMenuState.make(
                timeline: timeline, selection: picked, parkedAt: CMTime(seconds: length * Double(run) / 200, preferredTimescale: 600),
                zoomFraction: 0.5, isFitted: false, freezable: freezable
            )
        }

        try await time("open the package", runs: 10) { _ in _ = try await ProjectStore.load(from: package) }
        try await time("save, one name changed", runs: 10) { run in
            project.name = "Dense \(run)"
            try await ProjectStore.save(project, to: package)
        }
        let layer = try #require(timeline.layers.first { $0.kind == .video && !$0.clips.isEmpty })
        let clip = layer.clips[layer.clips.count / 2]
        let history = ProjectHistory(project: project)
        let undo = UndoManager()
        undo.groupsByEvent = false
        history.undoManager = undo
        await time("record an edit for undo", runs: 50) { run in
            project.editClip(clip.id, in: t) { $0.trimEnd = $0.trimStart + CMTime(value: run.isMultiple(of: 2) ? 1 : 2, timescale: 24) }
            undo.beginUndoGrouping()
            history.projectDidChange(project, now: Date(timeIntervalSinceNow: Double(run) * 60))
            undo.endUndoGrouping()
        }
        await time("undo one", runs: 50) { _ in undo.undo() }

        // Its copies, as the editor makes them.
        let copies = ViewerCopies()
        copies.packageURL = package
        var index = ViewerCopyIndex()
        let saved = project
        try await time("make its ProRes copies") { _ in index = try await copies.makeAll(for: saved) }
        try await time("build the composition", runs: 10) { _ in
            _ = try await CompositionExporter.buildComposedTimeline(for: saved, timelineID: t, forPreview: true, viewerCopies: index)
        }
        let composed = try await CompositionExporter.buildComposedTimeline(for: saved, timelineID: t, forPreview: true, viewerCopies: index)
        let drawn = try #require(composed.videoComposition)
        await time("work out its frames' memory", runs: 50) { _ in _ = FrameMemory.most(of: drawn) }
        let generator = AVAssetImageGenerator(asset: composed.composition)
        generator.videoComposition = composed.videoComposition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let frames = Int(length * timeline.frameRate)
        let drawing = HandedOver(value: generator)
        try await time("draw an exact frame, anywhere", runs: 60) { run in
            // Steps through the timeline by a stride that shares nothing
            // with its length, so no two draws are near each other.
            let frame = (run * 397) % max(1, frames - 1)
            try await Self.draw(CMTime(seconds: (Double(frame) + 0.5) / timeline.frameRate, preferredTimescale: 24000), with: drawing)
        }

        let cache = RenderCache(packageURL: package)
        let pieces = try await CompositionExporter.buildComposedTimeline(for: saved, timelineID: t, viewerCopies: index)
        let wanted = pieces.segments.filter(\.needsRender)
        let url = root.appending(path: "export.mov")
        try await time("export ProRes 422, nothing rendered", runs: 3) { _ in
            _ = try await CompositionExporter.export(project: saved, timelineID: t, preset: .proRes422, to: url, viewerCopies: index)
        }
        try await time("render all \(wanted.count) stretches") { _ in
            for piece in wanted { try await SegmentRenderer.render(piece, from: pieces, into: cache) }
        }
        try await time("export ProRes 422, all rendered", runs: 3) { _ in
            _ = try await CompositionExporter.export(project: saved, timelineID: t, preset: .proRes422, to: url, cache: cache, viewerCopies: index)
        }
        try await time("export ProRes 4444", runs: 3) { _ in
            _ = try await CompositionExporter.export(project: saved, timelineID: t, preset: .proRes4444, to: url, viewerCopies: index)
        }
        // What the times above are for: every frame, at full size.
        let written = try await ViewerCopies.frameTimes(of: url).count
        let size = try #require(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        print("DenseProjectBenchmark: the last export holds \(written) frames of \(frames) in \(size >> 20) MB")
        #expect(written == frames)
        copies.packageURL = nil

        print("DenseProjectBenchmark (ms; timeline \(String(format: "%.1f", length)) s; peak memory so far in MB)")
        print("what                                          runs    fastest     median    slowest  peak MB")
        for row in rows { print(row) }
    }
}
