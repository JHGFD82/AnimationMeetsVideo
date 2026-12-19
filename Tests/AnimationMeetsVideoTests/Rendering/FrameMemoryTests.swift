import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Frames too large for the Mac's memory are drawn smaller by the viewer
/// and refused by an export, before any is drawn (F125 in
/// code-review-notes.md). Only worked out here; `LimitsProbe` draws them.
struct FrameMemoryTests {
    private let gigabyte = 1_073_741_824.0

    /// Discs with `looks` on each of `layers`.
    private func project(side: Double, layers: Int, looks: [String]) throws -> EditingProject {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.timelines[0].frameSize = CGSize(width: side, height: side)
        for _ in 0..<layers {
            let shape = project.addShapeLayer(.ellipse, to: t, duration: CMTime(value: 1, timescale: 1))
            let placed = try #require(shape)
            for look in looks {
                let added = project.addEffect(EffectKind(package: look), toClip: placed.clipID, in: t)
                try #require(added != nil, "Couldn't add \(look)")
            }
        }
        return project
    }

    private func composed(_ project: EditingProject, forPreview: Bool = true) async throws -> ComposedTimeline {
        try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID, forPreview: forPreview)
    }

    private func gigabytes(_ project: EditingProject, scale: Double = 1) async throws -> Double {
        let drawing = try #require(try await composed(project).videoComposition)
        return FrameMemory.most(of: drawing, scale: scale) / gigabyte
    }

    /// Against what `LimitsProbe` measured: 10.0 GB and 8.2 GB.
    @Test func theEstimateIsNearWhatWasMeasured() async throws {
        let shadows = try await gigabytes(project(side: 4096, layers: 2, looks: ["longShadow"]))
        #expect(shadows > 8 && shadows < 15)
        let stacked = try await gigabytes(project(side: 4096, layers: 1, looks: ["longShadow", "lightRays"]))
        #expect(stacked > 6 && stacked < 12)
    }

    @Test func itGrowsWithEachLimitAndShrinksWithScale() async throws {
        let one = try await gigabytes(project(side: 2048, layers: 1, looks: ["lightRays"]))
        let larger = try await gigabytes(project(side: 4096, layers: 1, looks: ["lightRays"]))
        let more = try await gigabytes(project(side: 2048, layers: 4, looks: ["lightRays"]))
        let half = try await gigabytes(project(side: 2048, layers: 1, looks: ["lightRays"]), scale: 0.5)
        #expect(larger > one * 3.5)
        #expect(more > one * 2)
        #expect(half < one / 3)
    }

    /// What an adjustment layer holds counts, as it is drawn all the same.
    @Test func layersUnderAnAdjustmentLayerCount() async throws {
        let bare = try project(side: 4096, layers: 3, looks: ["longShadow"])
        var adjusted = bare
        let added = adjusted.addAdjustmentLayer(to: adjusted.rootTimelineID, duration: CMTime(value: 1, timescale: 1))
        let placed = try #require(added)
        let look = adjusted.addEffect(EffectKind(package: "glow"), toClip: placed.clipID, in: adjusted.rootTimelineID)
        try #require(look != nil)
        let without = try await gigabytes(bare), with = try await gigabytes(adjusted)
        #expect(with > without)
    }

    /// Ordinary work is left alone on the smallest Mac.
    @Test func a4KFrameWithAHeavyLookIsDrawnInFull() async throws {
        var project = try project(side: 2160, layers: 1, looks: ["longShadow"])
        project.timelines[0].frameSize = CGSize(width: 3840, height: 2160)
        try await FrameMemory.$memory.withValue(8 * gigabyte) {
            let composed = try await composed(project)
            #expect(composed.largestScale == 1)
            try FrameMemory.check(composed)
        }
    }

    /// The largest frame with deep stacks: about 64 GB, on a Mac with 32.
    @Test func theViewerDrawsAFrameTooLargeSmaller() async throws {
        let project = try project(side: 16_384, layers: 4, looks: ["longShadow", "lightRays"])
        let (composed, limit) = try await FrameMemory.$memory.withValue(32 * gigabyte) {
            (try await self.composed(project), FrameMemory.viewerLimit)
        }
        #expect(composed.largestScale < 1)
        let drawing = try #require(composed.videoComposition(scaledBy: 1))
        let width = Double(drawing.renderSize.width)
        #expect(width == 16_384 * composed.largestScale)
        #expect(FrameMemory.most(of: drawing, scale: composed.largestScale) <= limit)
        // One asked for smaller still is drawn as asked.
        #expect(composed.videoComposition(scaledBy: 1.0 / 128)?.renderSize.width == 128)
    }

    /// A background render of one stretch isn't refused for another's frames.
    @Test func onlyTheStretchAskedAboutIsChecked() async throws {
        var project = try project(side: 16_384, layers: 4, looks: ["longShadow", "lightRays"])
        let later = project.addShapeLayer(.ellipse, to: project.rootTimelineID, duration: CMTime(value: 3, timescale: 1))
        _ = try #require(later)
        let composed = try await composed(project, forPreview: false)
        let second = CMTime(value: 1, timescale: 1)
        try FrameMemory.$memory.withValue(32 * gigabyte) {
            try FrameMemory.check(composed, in: CMTimeRange(start: CMTime(value: 2, timescale: 1), duration: second))
            #expect(throws: CompositionError.self) {
                try FrameMemory.check(composed, in: CMTimeRange(start: .zero, duration: second))
            }
        }
    }

    @Test func anExportOfItIsRefusedWithWhy() async throws {
        let project = try project(side: 16_384, layers: 4, looks: ["longShadow", "lightRays"])
        let url = FileManager.default.temporaryDirectory.appending(path: "too-large-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            try await FrameMemory.$memory.withValue(32 * gigabyte) {
                _ = try await CompositionExporter.export(project: project, timelineID: project.rootTimelineID, preset: .proRes422, to: url)
            }
            Issue.record("It was exported")
        } catch CompositionError.framesTooLarge {
            #expect(ErrorAdvice.sentence(for: CompositionError.framesTooLarge).contains("more memory than this Mac has"))
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
        // Before a movie's copies are made, too.
        await #expect(throws: CompositionError.self) {
            try await FrameMemory.$memory.withValue(32 * gigabyte) {
                try await ExportPreflight.checkFrames(project, timelineID: project.rootTimelineID)
            }
        }
    }
}
