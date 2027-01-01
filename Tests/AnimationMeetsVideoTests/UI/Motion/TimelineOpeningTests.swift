import AppKit
import CoreMedia
import QuartzCore
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// Nested timelines opening out of their clips, and closing into them.
@MainActor
struct TimelineOpeningTests {
    /// A timeline of one color, or, gone into, another.
    @MainActor @Observable
    private final class Window {
        var isInside = false
        @ObservationIgnored let zoom = TimelineOpening()
    }

    private struct WindowView: View {
        let window: Window
        var body: some View {
            VStack(spacing: 0) {
                Color.white.frame(height: 100)
                (window.isInside ? Color(.sRGB, red: 0, green: 0, blue: 1) : Color(.sRGB, red: 1, green: 0, blue: 0))
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { window.zoom.frame = $0 }
            }
        }
    }

    private let clip = UUID()
    private static let timeline = CGRect(x: 0, y: 100, width: 600, height: 200)
    private static let place = ClipPlace(
        frame: CGRect(x: 200, y: 150, width: 120, height: 40), tracks: CGRect(x: 100, y: 120, width: 500, height: 180)
    )

    private func harness() async throws -> (StageHarness, Window) {
        let window = Window()
        let harness = StageHarness(WindowView(window: window), size: CGSize(width: 600, height: 300))
        harness.stage.clipPlace = { [clip] in $0 == clip ? Self.place : nil }
        try await waitUntil("the timeline is laid out") { window.zoom.frame == Self.timeline }
        return (harness, window)
    }

    // MARK: Shapes

    @Test func itGoesFromTheClipToThePanel() {
        let shape = ZoomShape(clip: CGRect(x: 200, y: 50, width: 120, height: 40), timeline: CGRect(x: 0, y: 0, width: 600, height: 200))
        #expect(shape.frame(at: 0) == shape.clip)
        #expect(shape.frame(at: 1) == shape.timeline)
        #expect(shape.scale(at: 1) == 1)
    }

    /// However long or short the clip, no part of its frame is left bare.
    @Test(arguments: [CGSize(width: 2, height: 56), CGSize(width: 120, height: 40), CGSize(width: 600, height: 12)])
    func thePictureAlwaysFillsItsFrame(_ size: CGSize) {
        let shape = ZoomShape(clip: CGRect(origin: CGPoint(x: 30, y: 60), size: size), timeline: CGRect(x: 0, y: 0, width: 600, height: 200))
        for part in stride(from: 0.0, through: 1, by: 0.1) {
            let frame = shape.frame(at: part), scale = shape.scale(at: part)
            #expect(600 * scale >= frame.width - 0.001 && 200 * scale >= frame.height - 0.001, "at \(part)")
        }
    }

    /// Drawn closer, the timeline left keeps the clip where it is.
    @Test func theTimelineLeftClosesInOnTheClip() {
        let bounds = CGRect(x: 0, y: 0, width: 600, height: 200)
        let shape = ZoomShape(clip: CGRect(x: 400, y: 20, width: 100, height: 40), timeline: bounds)
        let transform = CATransform3DGetAffineTransform(shape.approach(in: bounds))
        // A layer is transformed about its middle.
        let middle = CGPoint(x: 450 - 300, y: 40 - 100).applying(transform)
        #expect(abs(middle.x - 150) < 0.001 && abs(middle.y + 60) < 0.001)
        #expect(abs(transform.a - 1.25) < 0.001)
    }

    // MARK: Going in and out

    @Test func goingInShowsTheTimelineAtOnceAndEnds() async throws {
        let (harness, window) = try await harness()
        window.zoom.enter(clip, on: harness.stage, isShown: { window.isInside }) { window.isInside = true }
        #expect(window.isInside && window.zoom.isZooming)
        #expect(harness.stage.moves.first?.frame == Self.timeline)
        try await waitUntil("it is open") { !window.zoom.isZooming }
        #expect(harness.stage.moves.isEmpty)
    }

    /// As when the Pattern Designer is already open.
    @Test func aTimelineNotLetInLeavesNoPicture() async throws {
        let (harness, window) = try await harness()
        window.zoom.enter(clip, on: harness.stage, isShown: { window.isInside }) {}
        try await waitUntil("the picture goes", limit: .seconds(30)) { harness.stage.moves.isEmpty }
        #expect(!window.isInside)
    }

    @Test func withNoClipToComeFromItIsOnlyThere() async throws {
        let (harness, window) = try await harness()
        for clip in [nil, UUID()] {
            window.isInside = false
            window.zoom.enter(clip, on: harness.stage, isShown: { true }) { window.isInside = true }
            #expect(window.isInside && harness.stage.moves.isEmpty)
        }
        window.zoom.leave(into: [], on: harness.stage) { window.isInside = false }
        #expect(!window.isInside && harness.stage.moves.isEmpty)
        window.zoom.leave(into: [clip], on: nil) { window.isInside = true }
        #expect(window.isInside && harness.stage.moves.isEmpty)
    }

    @Test func goingOutEndsToo() async throws {
        let (harness, window) = try await harness()
        window.isInside = true
        window.zoom.leave(into: [UUID(), clip], on: harness.stage) { window.isInside = false }
        #expect(!window.isInside && window.zoom.isZooming)
        // Anywhere in the window.
        #expect(harness.stage.moves.first?.frame == CGRect(x: 0, y: 0, width: 600, height: 300))
        try await waitUntil("it is closed") { harness.stage.moves.isEmpty }
    }

    /// Going out again before it has opened.
    @Test func oneMoveTakesTheOthersPlace() async throws {
        let (harness, window) = try await harness()
        window.zoom.enter(clip, on: harness.stage, isShown: { window.isInside }) { window.isInside = true }
        window.zoom.leave(into: [clip], on: harness.stage) { window.isInside = false }
        #expect(harness.stage.moves.count == 1)
        try await waitUntil("the last ends") { harness.stage.moves.isEmpty }
        #expect(!window.isInside)
    }

    @Test func theClipLeftSelectedComesFirst() {
        func clip(_ source: ClipSource, at seconds: Int64) -> TimelineClip {
            TimelineClip(source: source, startOffset: CMTime(value: seconds, timescale: 1), trimStart: .zero, trimEnd: CMTime(value: 1, timescale: 1))
        }
        let inner = UUID()
        let first = clip(.timeline(inner), at: 0), other = clip(.media(UUID()), at: 2), second = clip(.timeline(inner), at: 4)
        var timeline = EditingProject.empty.timelines[0]
        timeline.layers = [TimelineLayer(customName: nil, kind: .video, clips: [first, other, second])]
        #expect(timeline.clips(playing: inner, first: nil) == [first.id, second.id])
        #expect(timeline.clips(playing: inner, first: second.id) == [second.id, first.id])
        #expect(timeline.clips(playing: inner, first: other.id) == [first.id, second.id])
    }

    // MARK: Looking

    /// Partway, written out with the snapshots.
    @Test func partwayItIsAWindowOntoTheTimeline() async throws {
        let (harness, _) = try await harness()
        let picture = try #require(harness.stage.picture(of: Self.timeline))
        let move = try #require(harness.stage.begin(in: Self.timeline))
        defer { move.end() }
        let shape = ZoomShape(clip: move.local(Self.place.frame), timeline: move.layer.bounds)
        let card = ZoomCard(shape, picture: picture, on: move)
        card.stand(at: 0.5)
        guard let seen = try LayerPictures.picture(of: move.layer, size: Self.timeline.size) else { return }
        try LayerPictures.keep(seen, "timeline-zoom-half")
        // Half way: from 100 to 460 across, and 25 to 145 down.
        let inside = try seen.shown(x: 300.0 / 600, y: 80.0 / 200), outside = try seen.shown(x: 560.0 / 600, y: 180.0 / 200)
        #expect(inside.red > 0.8, "\(inside)")
        #expect(outside.red < 0.1, "\(outside)")
        #expect(try seen.shown(x: 50.0 / 600, y: 80.0 / 200).red < 0.1)
    }
}
