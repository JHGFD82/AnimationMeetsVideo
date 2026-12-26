import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The viewer's transform box against the frame the compositor draws: the
/// box the handles put round a clip (`TransformHandles`, in the frame's
/// pixels, which `ViewerMapping` takes to the screen) holds exactly the
/// pixels the clip covers in the composition, for footage fitted into a
/// frame of another shape, footage turned in its track, a shape and a
/// nested timeline, each moved, scaled and turned about an anchor that
/// isn't its middle (code-review-plan.md, phase 7, "Geometry").
@Suite struct HandlesOverDrawnPictureTests {
    private let time = CMTime(value: 12, timescale: 24)

    /// Moved, scaled unevenly and turned, about an anchor off the middle.
    private let moved: [(ControlKind, [Double])] = [(.position, [9, -5]), (.scale, [62, 48]), (.rotation, [23])]
    private let anchor = Vector2(x: 14, y: -9)

    @Test func footageFittedIntoAnotherShapeOfFrame() async throws {
        var fixture = try DrawingFixture(frame: CGSize(width: 120, height: 120))
        defer { fixture.cleanUp() }
        let placed = try await fixture.addClip(luma: 220)
        try await expectBoxMatches(&fixture, clipID: placed.clipID)
    }

    @Test func footageTurnedInItsTrack() async throws {
        var fixture = try DrawingFixture(frame: CGSize(width: 128, height: 72))
        defer { fixture.cleanUp() }
        let url = fixture.directory.appending(path: "turned.mov")
        // A quarter turn: stored 128×72, shown 72×128.
        try await writeMovie(to: url, segments: [(luma: 220, frames: 48)], transform: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 72, ty: 0))
        let media = MediaClip(
            name: "turned.mov", kind: .video, url: url, duration: CMTime(value: 48, timescale: 24),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        let imported = fixture.project.importClip(media, intoTimeline: fixture.timelineID)
        let placed = try #require(imported)
        try await expectBoxMatches(&fixture, clipID: placed.clipID)
    }

    @Test func aShape() async throws {
        var fixture = try DrawingFixture(frame: CGSize(width: 128, height: 72))
        defer { fixture.cleanUp() }
        let added = fixture.project.addShapeLayer(.rectangle, to: fixture.timelineID)
        let placed = try #require(added)
        try await expectBoxMatches(&fixture, clipID: placed.clipID, keepingStack: true)
    }

    @Test func aNestedTimelineOfAnotherShape() async throws {
        var fixture = try DrawingFixture(frame: CGSize(width: 128, height: 72))
        defer { fixture.cleanUp() }
        let inner = try await fixture.addClip(luma: 220)
        let nesting = fixture.project.nestClips([inner.clipID], in: fixture.timelineID, named: "Nested")
        let nested = try #require(nesting)
        let index = try #require(fixture.project.timelines.firstIndex { $0.id == nested.timelineID })
        // Square, so it is fitted into the wide frame with bars beside it,
        // and filled edge to edge by a shape, whose box is the frame: the
        // footage alone would be fitted into it with clear bars, which the
        // box rightly takes in.
        fixture.project.timelines[index].frameSize = CGSize(width: 72, height: 72)
        let filler = fixture.project.addShapeLayer(.rectangle, to: nested.timelineID)
        let fillerID = try #require(filler).clipID
        fixture.project.editClip(fillerID, in: nested.timelineID) { clip in
            clip.effects[0].changeControl(.shapeSize) { $0.number = AnimatedValue(ComponentValue(values: [72, 72])) }
        }
        try await expectBoxMatches(&fixture, clipID: nested.clipID)
    }

    // MARK: Helpers

    /// Gives the clip the move, the anchor and (unless `keepingStack`, then
    /// after its stack) a Transform, draws the frame, and checks that every
    /// pixel clear of the box's edges is lit inside the box and dark
    /// outside it.
    private func expectBoxMatches(
        _ fixture: inout DrawingFixture, clipID: UUID, keepingStack: Bool = false,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let existing = fixture.project.timeline(id: fixture.timelineID)?.layers.flatMap(\.clips).first { $0.id == clipID }?.effects ?? []
        fixture.setTransform(moved, ofClip: clipID)
        let anchor = anchor
        fixture.project.editClip(clipID, in: fixture.timelineID) { clip in
            if keepingStack { clip.effects = existing + clip.effects }
            clip.anchorPoint = AnimatedValue(anchor)
        }
        let timeline = try #require(fixture.project.timeline(id: fixture.timelineID))
        let clip = try #require(timeline.layers.flatMap(\.clips).first { $0.id == clipID })
        let sourceTime = clip.shownSourceTime(atTimelineTime: time, frame: timeline.frameDuration)

        // The box as the viewer works it out.
        var pictureSize: CGSize?
        if case .media(let id) = clip.source, let media = fixture.project.mediaClip(id: id) {
            pictureSize = await MediaFile.pictureSize(of: media)
        }
        let rect = TransformHandles.pictureRect(
            of: clip, in: fixture.project, frameSize: timeline.frameSize, pictureSize: pictureSize, at: sourceTime
        )
        let context = HandleContext(clip: clip, sourceTime: sourceTime, frameSize: timeline.frameSize, pictureRect: rect, selectedEffectID: nil)
        let corners = TransformHandles.corners(TransformHandles.fold(clip, context), rect)

        // The frame as the compositor draws it.
        let composed = try await fixture.build()
        let drawn = try await DrawnFrame(composed, at: time, size: timeline.frameSize)

        var inside = 0, outside = 0, wrong: [String] = []
        for y in 0..<drawn.height {
            for x in 0..<drawn.width {
                let point = CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)
                let edge = Self.distanceInside(point, corners)
                // The edge's own pixels are part covered, and resampled.
                guard abs(edge) > 1.5 else { continue }
                let lit = drawn.level(x, y) > 110
                if edge > 0 { inside += 1 } else { outside += 1 }
                if lit != (edge > 0) { wrong.append("(\(x), \(y))") }
            }
        }
        #expect(inside > 200, "the box holds \(inside) pixels", sourceLocation: sourceLocation)
        #expect(outside > 200, "\(outside) pixels outside the box", sourceLocation: sourceLocation)
        #expect(wrong.isEmpty, "\(wrong.count) pixels disagree with the box \(corners): \(wrong.prefix(12))", sourceLocation: sourceLocation)
    }

    /// How far `point` is inside the convex polygon `corners` (negative
    /// outside): the nearest edge's distance.
    private static func distanceInside(_ point: CGPoint, _ corners: [CGPoint]) -> Double {
        // The winding, so inside is positive whichever way round they go.
        var area = 0.0
        for i in corners.indices {
            let a = corners[i], b = corners[(i + 1) % corners.count]
            area += Double(a.x * b.y - b.x * a.y)
        }
        let sign = area >= 0 ? 1.0 : -1.0
        var nearest = Double.infinity
        for i in corners.indices {
            let a = corners[i], b = corners[(i + 1) % corners.count]
            let dx = Double(b.x - a.x), dy = Double(b.y - a.y)
            let length = max((dx * dx + dy * dy).squareRoot(), 1e-9)
            let cross = (dx * Double(point.y - a.y) - dy * Double(point.x - a.x)) / length
            nearest = min(nearest, cross * sign)
        }
        return nearest
    }
}

/// A frame of a composition as 8-bit RGBA, rows from the top.
private struct DrawnFrame {
    let width: Int
    let height: Int
    private let pixels: [UInt8]

    init(_ composed: ComposedTimeline, at time: CMTime, size: CGSize) async throws {
        let generator = AVAssetImageGenerator(asset: composed.composition)
        generator.videoComposition = composed.videoComposition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.maximumSize = size
        let image = try await generator.image(at: time).image
        width = image.width
        height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try #require(CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        self.pixels = pixels
    }

    /// The brightest channel at a pixel, counted from the top left.
    func level(_ x: Int, _ y: Int) -> Int {
        let i = (y * width + x) * 4
        return Int(max(pixels[i], pixels[i + 1], pixels[i + 2]))
    }
}
