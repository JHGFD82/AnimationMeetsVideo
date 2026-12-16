import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Repeated looks one after another (F186 in code-review-notes.md): what
/// reaches each is drawn before it, or a frame Core Image draws in tiles
/// works out all of the earlier ones again for every tile of every pass.
@Suite(.serialized) struct RepeatedLooksTests {
    /// Seconds to draw a frame of a disc with `looks`, the second of two,
    /// so kernels are compiled.
    private func seconds(_ looks: [String], side: Double) async throws -> Double {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.timelines[0].frameSize = CGSize(width: side, height: side)
        let shape = project.addShapeLayer(.ellipse, to: t, duration: CMTime(value: 1, timescale: 1))
        let placed = try #require(shape)
        for look in looks {
            let added = project.addEffect(EffectKind(package: look), toClip: placed.clipID, in: t)
            try #require(added != nil, "Couldn't add \(look)")
        }
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t)
        let generator = AVAssetImageGenerator(asset: composed.composition)
        generator.videoComposition = composed.videoComposition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        _ = try await generator.image(at: .zero)
        let start = ContinuousClock.now
        _ = try await generator.image(at: CMTime(value: 12, timescale: 24))
        let took = ContinuousClock.now - start
        return Double(took.components.seconds) + Double(took.components.attoseconds) / 1e18
    }

    /// Three in a row cost about what they do apart. Before, this took over
    /// 20 times as long as the three apart; the bound leaves room for a
    /// busy Mac, which slows both.
    @Test func looksInARowCostWhatTheyDoApart() async throws {
        let looks = ["glow", "longShadow", "lightRays"]
        var apart = 0.0
        for look in looks { apart += try await seconds([look], side: 1920) }
        let together = try await seconds(looks, side: 1920)
        print("RepeatedLooksTests: apart \(apart) s, in a row \(together) s")
        #expect(together < max(apart, 0.05) * 8)
    }

    /// An 8K frame's margins make its canvas exactly as large as a
    /// texture may be, which is avoided (F190), but never at the cost of
    /// the frame's own edge.
    @Test func aCanvasOfTheLargestTextureIsTrimmedInItsMargins() {
        let frame = CGRect(x: 0, y: 0, width: 8192, height: 4320)
        let canvas = CGRect(x: -4096, y: -2160, width: 16_384, height: 8640)
        #expect(PackageLookRenderer.kept(canvas, around: frame) == canvas.insetBy(dx: 2, dy: 0))
        let smaller = canvas.insetBy(dx: 10, dy: 0)
        #expect(PackageLookRenderer.kept(smaller, around: frame) == smaller)
        let bare = CGRect(x: 0, y: 0, width: 16_384, height: 16_384)
        #expect(PackageLookRenderer.kept(bare, around: bare) == bare)
    }
}
