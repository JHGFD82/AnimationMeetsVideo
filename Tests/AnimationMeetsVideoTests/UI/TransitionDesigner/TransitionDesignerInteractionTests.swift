import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// The Transition Designer's curve and the center on the picture, with real
/// events (see `EventHarness`; run with `UI_EVENTS=1`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct TransitionDesignerInteractionTests {
    @MainActor
    private final class Rig {
        let state: ProjectState
        let hud = KeyframeGraphHUDs()
        let key: KeyframeDesignerKey
        let edge: TransitionEdge
        var sought: [CMTime] = []

        init(_ edge: TransitionEdge = .leading) throws {
            var made = try ColorDesignTests.solid([0.2, 0.4, 0.6, 1], [])
            made.project.editClip(made.clipID, in: made.project.rootTimelineID) {
                $0.setTransition(ClipTransition(kind: .iris, duration: ClipTransition.defaultDuration), at: edge)
            }
            self.edge = edge
            key = KeyframeDesignerKey(timelineID: made.project.rootTimelineID, clipID: made.clipID)
            state = ProjectState(made.project)
            hud.update(project: made.project)
            hud.onEdit = { [weak self] change in
                guard let self else { return }
                change(&state.value)
                hud.update(project: state.value)
            }
            hud.onSeek = { [weak self] in self?.sought.append($0) }
        }

        var span: TransitionSpan? { state.value.transitionSpan(at: edge, of: key.clipID, in: key.timelineID) }
        var curve: TransitionCurve? { state.value.clipAndLayer(key.clipID, in: key.timelineID)?.clip.transition(at: edge)?.curve }
    }

    private static let size = CGSize(width: 700, height: 370)

    /// Where a place on the curve is in the chart: over its row of tools,
    /// and under the ruler, the loop bar and the row of clips.
    private static func spot(_ x: Double, _ y: Double, _ rig: Rig) throws -> CGPoint {
        let project = rig.state.value, head = DesignerTimeStrip.height
        let timeline = try #require(project.timeline(id: rig.key.timelineID))
        let span = try #require(project.transitionSpan(at: rig.edge, of: rig.key.clipID, in: rig.key.timelineID))
        let viewport = TimelineViewport(showing: TransitionCurveChart.window(of: span), of: timeline, width: size.width)
        // Its row of tools is under a groove, 2 points high.
        let height = size.height - TransitionCurveChart.toolsHeight - 2 - head
        let at = TransitionCurveChart.Plot(of: span, in: viewport, height: height, edge: rig.edge).screen(CGPoint(x: x, y: y))
        return CGPoint(x: at.x, y: at.y + head)
    }

    @Test(arguments: [TransitionEdge.leading, .trailing])
    func aPressOnTheLineAddsAPointThatFollows(_ edge: TransitionEdge) async throws {
        let rig = try Rig(edge)
        let harness = EventHarness(TransitionCurveChart(hud: rig.hud, key: rig.key, edge: edge), size: Self.size)
        try await harness.settle(300)
        let to = try Self.spot(0.5, 0.8, rig)
        try await harness.press(at: try Self.spot(0.5, 0.5, rig), dragTo: to)
        harness.mouse(.leftMouseUp, at: to)
        try await harness.settle(200)
        let curve = try #require(rig.curve)
        #expect(curve.points.count == 3)
        #expect(abs(curve.value(at: 0.5) - 0.8) < 0.03, "\(curve.points)")

        // Up shows more of the clip: further along a way in, less far
        // along a way out.
        harness.key(code: 126, characters: "\u{F700}", flags: .shift)
        try await harness.settle(150)
        let raised = try #require(rig.curve?.points[1].value)
        #expect(abs(raised - (edge == .leading ? 0.9 : 0.7)) < 0.03, "\(raised)")
        harness.key(code: 51, characters: "\u{7F}")
        try await harness.settle(150)
        #expect(rig.curve?.points.count == 2)
    }

    @Test func escapePutsTheCurveBack() async throws {
        let rig = try Rig()
        let harness = EventHarness(TransitionCurveChart(hud: rig.hud, key: rig.key, edge: .leading), size: Self.size)
        try await harness.settle(300)
        let to = try Self.spot(0.3, 0.9, rig)
        try await harness.press(at: try Self.spot(0.5, 0.5, rig), dragTo: to)
        #expect(rig.curve != .linear)
        harness.escape()
        try await harness.settle(100)
        harness.mouse(.leftMouseUp, at: to)
        try await harness.settle(200)
        #expect(rig.curve == .linear, "\(rig.curve?.points ?? [])")
    }

    /// A plain drag of an end moves that end of the transition, by as much
    /// as the pointer, and leaves the curve alone. Each step is written to
    /// the project here, as in the app once the drag is let go
    /// (`ProjectState.letGo`), where they added up.
    @Test func anEndDraggedMovesTheTransitionsEnd() async throws {
        let rig = try Rig()
        let harness = EventHarness(TransitionCurveChart(hud: rig.hud, key: rig.key, edge: .leading), size: Self.size)
        try await harness.settle(300)
        let before = try #require(rig.span)
        let to = try Self.spot(0.5, 1, rig)
        try await harness.press(at: try Self.spot(1, 1, rig), dragTo: to)
        harness.mouse(.leftMouseUp, at: to)
        try await harness.settle(200)
        let after = try #require(rig.span)
        #expect(after.start == before.start)
        #expect(abs(after.duration.seconds - before.duration.seconds / 2) < 0.05, "\(after)")
        #expect(rig.curve == .linear)
    }

    /// An end pulled with Option gets a handle, and a press beside the line moves the
    /// playhead there.
    @Test func anEndIsPulledWithOptionAndThePlayheadIsMoved() async throws {
        let rig = try Rig()
        let harness = EventHarness(TransitionCurveChart(hud: rig.hud, key: rig.key, edge: .leading), size: Self.size)
        try await harness.settle(300)
        // Option-arrows, as an Option-drag does: a tested event can't hold
        // the key down for `NSEvent.modifierFlags`, which a drag reads.
        try await harness.click(at: try Self.spot(0, 0, rig))
        try await harness.settle(150)
        for _ in 0..<4 {
            harness.key(code: 124, characters: "\u{F703}", flags: [.option, .shift])
            try await harness.settle(150)
        }
        let handle = try #require(rig.curve?.points[0].outHandle)
        #expect(abs(handle.dx - 0.4) < 0.03 && handle.dy == 0, "\(handle)")
        #expect(rig.sought.isEmpty)
        try await harness.click(at: try Self.spot(0.75, 0.2, rig))
        try await harness.settle(150)
        #expect(rig.sought.last.map { abs($0.seconds - 0.75) < 0.03 } == true, "\(rig.sought)")
        #expect(rig.curve?.points.count == 2)
    }

    /// What has the keyboard, for a key that did nothing: how many keys
    /// each view that has claimed some takes (the ruler 2, the chart 9).
    private static func keyboard(_ harness: EventHarness, _ rig: Rig) -> String {
        let claims = KeyClaim.ClaimView.all.allObjects.filter { $0.window === harness.window && $0.isActive }.map(\.keys.count)
        let responder = harness.window.firstResponder.map { String(describing: type(of: $0)) } ?? "nothing"
        return "claims \(claims), first responder \(responder), window key \(harness.window.isKeyWindow), sought \(rig.sought.map(\.seconds))"
    }

    /// Tab goes along the curve, and Return adds a point after what it is
    /// on, also when the ruler over the curve had the keyboard.
    @Test(arguments: [false, true])
    func theKeysPickAndAddPoints(_ afterTheRuler: Bool) async throws {
        let rig = try Rig()
        let harness = EventHarness(TransitionCurveChart(hud: rig.hud, key: rig.key, edge: .leading), size: Self.size)
        try await harness.settle(300)
        let before = Self.keyboard(harness, rig)
        if afterTheRuler {
            try await harness.click(at: CGPoint(x: try Self.spot(0.5, 0, rig).x, y: DesignerRuler.height / 2))
            #expect(rig.sought.count == 1)
        }
        let ruler = Self.keyboard(harness, rig)
        // Picks the start.
        try await harness.click(at: try Self.spot(0, 0, rig))
        try await harness.settle(150)
        #expect(rig.curve == .linear)
        let picked = Self.keyboard(harness, rig)
        harness.key(code: 36, characters: "\r")
        try await harness.settle(150)
        let added = try #require(rig.curve?.points)
        #expect(added.count == 3 && abs(added[1].time - 0.5) < 1e-6, "\(added); at first \(before); after the ruler \(ruler); after the point \(picked)")
        harness.key(code: 48, characters: "\u{19}", flags: .shift)
        try await harness.settle(150)
        harness.key(code: 124, characters: "\u{F703}", flags: [.option, .shift])
        try await harness.settle(150)
        // Back on the start, which grew a handle.
        #expect(rig.curve?.points[0].outHandle != nil && rig.curve?.points.count == 3, "\(rig.curve?.points ?? [])")
    }

    /// The center goes where it is dragged, stops at the middle, and moves
    /// by the arrows.
    @Test func theCenterIsDraggedOnThePicture() async throws {
        let spot = Spot()
        let mapping = ViewerMapping(frameSize: CGSize(width: 1920, height: 1080), wellSize: CGSize(width: 712, height: 441))
        let harness = EventHarness(PointHost(spot: spot, mapping: mapping), size: mapping.wellSize)
        try await harness.settle(300)
        let from = mapping.toView(CGPoint(x: 960, y: 540)), to = mapping.toView(CGPoint(x: 480, y: 810))
        try await harness.press(at: from, dragTo: to)
        harness.mouse(.leftMouseUp, at: to)
        try await harness.settle(200)
        #expect(abs(spot.at.x - 0.25) < 0.01 && abs(spot.at.y - 0.75) < 0.01 && spot.ends == 1, "\(spot.at)")
        harness.key(code: 124, characters: "\u{F703}", flags: .shift)
        try await harness.settle(100)
        #expect(abs(spot.at.x - 0.3) < 0.01 && abs(spot.at.y - 0.75) < 0.01, "\(spot.at)")
        // Near the middle it is in it.
        let near = mapping.toView(CGPoint(x: 966, y: 536)), now = mapping.toView(CGPoint(x: spot.at.x * 1920, y: spot.at.y * 1080))
        try await harness.press(at: now, dragTo: near)
        harness.mouse(.leftMouseUp, at: near)
        try await harness.settle(200)
        #expect(spot.at == CGPoint(x: 0.5, y: 0.5), "\(spot.at)")
    }

    @MainActor @Observable
    final class Spot {
        var at = CGPoint(x: 0.5, y: 0.5)
        var ends = 0

        var handle: ViewerCanvasState.PointHandle {
            ViewerCanvasState.PointHandle(name: "Center", at: { self.at }, drag: { self.at = $0 }, end: { self.ends += 1 }, set: { self.at = $0 })
        }
    }

    private struct PointHost: View {
        let spot: Spot
        let mapping: ViewerMapping
        @State private var playback = PlaybackModel()

        var body: some View {
            ZStack {
                Color.black
                PointHandleOverlay(handle: spot.handle, mapping: mapping, playback: playback, showsOtherPicture: false)
            }
        }
    }
}
}
