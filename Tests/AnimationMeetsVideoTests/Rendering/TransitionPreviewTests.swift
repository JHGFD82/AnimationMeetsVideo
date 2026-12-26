import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The Transition Designer's small pictures, against the timeline as the
/// viewer and the export draw it (docs/transition-designer.md, "The kinds").
@Suite struct TransitionPreviewTests {
    /// A blue clip over a red one, both filling the frame, the blue one
    /// with a transition of a second.
    private struct Scene {
        var project: EditingProject
        var timelineID: UUID
        var clipID: UUID

        init(_ kind: TransitionKind, _ options: TransitionOptions, at edge: TransitionEdge) throws {
            var made = try ColorDesignTests.solid([0.8, 0.2, 0.1, 1], [])
            let main = made.project.rootTimelineID
            let added = made.project.addShapeLayer(.solid, to: main)
            let top = try #require(added).clipID
            made.project.editClip(top, in: main) { clip in
                guard let at = clip.effects.firstIndex(where: { $0.kind == .solid }) else { return }
                clip.effects[at].changeControl(.solidColor) { $0.number = AnimatedValue(ComponentValue(values: [0.1, 0.3, 0.9, 1])) }
                clip.setTransition(ClipTransition(kind: kind, duration: ClipTransition.defaultDuration, options: options), at: edge)
            }
            project = made.project
            timelineID = main
            clipID = top
        }
    }

    private static func color(_ picture: SubjectPicture, x: Double, y: Double) -> [Double] {
        let at = (min(Int(y * Double(picture.height)), picture.height - 1) * picture.width + min(Int(x * Double(picture.width)), picture.width - 1)) * 4
        return [2, 1, 0].map { Double(picture.pixels[at + $0]) / 255 }
    }

    /// Those that change the clip's own picture, both ways, and some that
    /// are drawn from two: a quarter of the way through, every spot of a
    /// grid has the color the timeline has there.
    @Test(arguments: [
        TransitionKind.crossDissolve, .filmDissolve, .wipe, .slide, .zoom, .spin, .push, .iris, .split, .dipToColor,
    ], [TransitionEdge.leading, .trailing])
    func aPreviewIsWhatTheTimelineShows(_ kind: TransitionKind, _ edge: TransitionEdge) async throws {
        var options = kind.defaultOptions
        // One that tells up from down.
        options.direction = .down
        let scene = try Scene(kind, options, at: edge)
        let span = try #require(scene.project.transitionSpan(at: edge, of: scene.clipID, in: scene.timelineID))
        let pair = try #require(await TransitionPreview.pair(at: edge, of: scene.clipID, in: scene.timelineID, of: scene.project))
        let shown = try #require(await MaskPicture(ofTimeline: scene.timelineID, of: scene.project).image(at: span.time(at: 0.25)))
        let preview = TransitionPreview.picture(kind, options, at: edge, progress: 0.25, of: pair)
        #expect(preview.width == TransitionPreview.width && preview.height == 99)
        var different: [String] = []
        for row in 0..<7 {
            for column in 0..<9 {
                let x = (Double(column) + 0.5) / 9, y = (Double(row) + 0.5) / 7
                let a = preview.color(x: x, y: y), b = Self.color(shown, x: x, y: y)
                if zip(a, b).contains(where: { abs($0 - $1) > 0.06 }) { different.append("\(column),\(row): \(a) not \(b)") }
            }
        }
        // A spot or two may be on an edge, which is drawn at another size.
        #expect(different.count <= 3, "\(different)")
    }

    /// The pictures at an open end are the timeline without the clip and
    /// with all of it, whichever way the transition goes.
    @Test func thePicturesAreThoseBesideIt() async throws {
        for edge in [TransitionEdge.leading, .trailing] {
            let scene = try Scene(.crossDissolve, TransitionOptions(), at: edge)
            let pair = try #require(await TransitionPreview.pair(at: edge, of: scene.clipID, in: scene.timelineID, of: scene.project))
            let red = [0.8, 0.2, 0.1], blue = [0.1, 0.3, 0.9]
            func isNear(_ picture: [Float], _ color: [Double]) -> Bool { zip(picture.prefix(3), color).allSatisfy { abs(Double($0) - $1) < 0.03 } }
            #expect(isNear(pair.before, edge == .leading ? red : blue), "\(edge) \(pair.before.prefix(4))")
            #expect(isNear(pair.after, edge == .leading ? blue : red), "\(edge) \(pair.after.prefix(4))")
        }
    }

    /// Every kind starts as the picture before and ends as the one after.
    @Test func everyKindGoesFromOnePictureToTheOther() throws {
        let pair = TransitionPreview.Pair(before: nil, after: Self.plain(200), frameSize: CGSize(width: 64, height: 36))
        #expect(pair.width == TransitionPreview.width && pair.height == 99)
        for kind in TransitionPreview.kinds {
            for edge in [TransitionEdge.leading, .trailing] {
                let start = TransitionPreview.picture(kind, kind.defaultOptions, at: edge, progress: 0, of: pair)
                let end = TransitionPreview.picture(kind, kind.defaultOptions, at: edge, progress: 1, of: pair)
                #expect(start.color(x: 0.5, y: 0.5)[0] < 0.03, "\(kind) \(edge) starts \(start.color(x: 0.5, y: 0.5))")
                #expect(abs(end.color(x: 0.5, y: 0.5)[0] - 200.0 / 255) < 0.03, "\(kind) \(edge) ends \(end.color(x: 0.5, y: 0.5))")
            }
        }
    }

    @Test func aStillOfEachAndAStripOfOne() {
        let pair = TransitionPreview.Pair(before: Self.plain(40), after: Self.plain(200), frameSize: CGSize(width: 1920, height: 1080))
        let request = TransitionPreview.Request(
            pair: pair, edge: .leading, transition: ClipTransition(kind: .wipe, duration: ClipTransition.defaultDuration)
        )
        let stills = TransitionPreview.stills(request)
        #expect(Set(stills.keys) == Set(TransitionKind.allCases.filter { !$0.isAudio }))
        #expect(stills.values.allSatisfy { $0.image != nil })
        let strip = TransitionPreview.Strip(.init(request: request, kind: .crossDissolve))
        #expect(strip.pictures.count == TransitionPreview.Strip.count)
        let middle = strip.picture(at: 0.5).color(x: 0.3, y: 0.3)[0]
        #expect(abs(middle - 120.0 / 255) < 0.02, "\(middle)")
    }

    /// The Effects Library's: each kind on its sample pictures looks like
    /// neither of them, or it would say nothing of what the kind does.
    @Test func theLibrarysPicturesShowEachKindUnderWay() {
        let pair = TransitionSamples.pair()
        let stills = TransitionPreview.stills(TransitionPreview.Request(
            pair: pair, edge: .leading, transition: ClipTransition(kind: .crossDissolve, duration: ClipTransition.defaultDuration)
        ))
        /// The mean difference of a color, of 255.
        func difference(_ picture: TransitionPreview.Picture, _ other: [Float]) -> Double {
            zip(picture.pixels, other).reduce(0) { $0 + abs(Double($1.0) - Double($1.1) * 255) } / Double(picture.pixels.count)
        }
        for (kind, still) in stills {
            let before = difference(still, pair.before), after = difference(still, pair.after)
            #expect(before > 4 && after > 4, "\(kind): \(before) from the one before, \(after) from the one after")
        }
    }

    private static func plain(_ gray: UInt8) -> SubjectPicture {
        SubjectPicture(width: 64, height: 36, pixels: (0..<(64 * 36)).flatMap { _ in [gray, gray, gray, 255] })
    }
}
