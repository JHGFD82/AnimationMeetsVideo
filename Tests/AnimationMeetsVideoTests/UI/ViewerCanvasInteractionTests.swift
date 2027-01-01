import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// The viewer's handles dragged, cancelled and nudged with real events (see
/// `EventHarness`; run with `UI_EVENTS=1`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct ViewerCanvasInteractionTests {
    private static let well = CGSize(width: 1032, height: 612)

    /// A rectangle on a graphic clip under the playhead, selected, in a
    /// viewer's canvas.
    @MainActor
    private final class Rig {
        let state: ProjectState
        let timelineID: UUID
        let clipID: UUID
        let selection: TimelineSelection
        let playback = PlaybackModel()
        let playhead = PlayheadState()
        let effects = EffectsPanelState()
        let canvas = ViewerCanvasState()
        let framing = ViewerFraming()
        let frameSize: CGSize

        init() throws {
            var project = EditingProject.empty
            timelineID = project.rootTimelineID
            let added = project.addShapeLayer(.rectangle, to: timelineID)
            let shape = try #require(added)
            clipID = shape.clipID
            selection = TimelineSelection(timelineID: timelineID, layerID: shape.layerID, timelineClipID: shape.clipID)
            frameSize = try #require(project.timeline(id: timelineID)).frameSize
            state = ProjectState(project)
        }

        var clip: TimelineClip? { state.value.clipAndLayer(clipID, in: timelineID)?.clip }

        var view: some View { Host(rig: self).environment(state) }

        /// A place inside the clip's box, in the canvas's points, where a
        /// press moves the clip: a quarter of the way in from its top left,
        /// clear of the anchor's crosshair at the middle (which a press
        /// there would take first) and of the scale handles on the edges.
        func boxInside() throws -> CGPoint {
            let clip = try #require(self.clip)
            let rect = TransformHandles.pictureRect(of: clip, in: state.value, frameSize: frameSize, pictureSize: nil, at: .zero)
            let mapping = ViewerMapping(frameSize: frameSize, wellSize: ViewerCanvasInteractionTests.well)
            return mapping.toView(CGPoint(x: rect.minX + rect.width / 4, y: rect.minY + rect.height / 4))
        }

        var pixelsPerPoint: Double {
            ViewerMapping(frameSize: frameSize, wellSize: ViewerCanvasInteractionTests.well).pixelsPerPoint
        }
    }

    /// The canvas as the editor holds it: the editor reads the project in
    /// its body, so every edit draws it again and hands the canvas a fresh
    /// binding. A binding kept in a view gives the value from when the view
    /// was last drawn, so built once, the canvas would edit from the clip
    /// as it first was every time.
    private struct Host: View {
        let rig: Rig

        var body: some View {
            let project = rig.state.value
            ViewerCanvas(
                framing: rig.framing, frameSize: rig.frameSize, playback: rig.playback,
                handles: ViewerHandlesSource(
                    project: Binding(get: { project }, set: { rig.state.value = $0 }), timelineID: rig.timelineID,
                    selection: rig.selection, effectsState: rig.effects, playhead: rig.playhead, state: rig.canvas
                )
            )
        }
    }

    private func withHandles(_ shown: Bool, _ body: () async throws -> Void) async rethrows {
        let key = Preferences.viewerHandles
        let remembered = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(shown, forKey: key)
        defer { UserDefaults.standard.set(remembered, forKey: key) }
        try await body()
    }

    private func position(_ clip: TimelineClip?) -> [Double]? {
        clip?.effects.first { $0.kind == .transform }?.control(.position)?.values(at: .zero)
    }

    @Test func nothingMovesWithShowHandlesOff() async throws {
        try await withHandles(false) {
            let rig = try Rig()
            let harness = EventHarness(rig.view, size: Self.well)
            let inside = try rig.boxInside()
            try await harness.press(at: inside, dragTo: CGPoint(x: inside.x + 50, y: inside.y))
            harness.mouse(.leftMouseUp, at: CGPoint(x: inside.x + 50, y: inside.y))
            try await harness.settle(200)
            #expect(rig.clip?.effects.contains { $0.kind == .transform } == false)
        }
    }

    /// A wiggling clip dragged goes on wiggling from where it is put, and
    /// Escape puts back where it wiggled from.
    @Test func aDragOfAWigglingClipMovesWhatItWigglesFrom() async throws {
        try await withHandles(true) {
            let rig = try Rig()
            let added = rig.state.value.addEffect(.transform, toClip: rig.clipID, in: rig.timelineID)
            let transformID = try #require(added)
            let control = try #require(rig.clip?.effect(id: transformID)?.control(.position))
            let made = rig.state.value.setKeyframing(
                .wiggler, driving: .control(effectID: transformID, controlID: control.id), onClip: rig.clipID, in: rig.timelineID
            )
            let wigglerID = try #require(made)
            var refused = 0
            rig.state.onRefused = { _ in refused += 1 }
            let before = try #require(rig.clip), was = try #require(position(before))
            let harness = EventHarness(rig.view, size: Self.well)
            try await harness.settle(200)
            let inside = try rig.boxInside()
            let end = CGPoint(x: inside.x + 60, y: inside.y)
            try await harness.press(at: inside, dragTo: end)
            harness.key(code: 53, characters: "\u{1b}")
            harness.mouse(.leftMouseUp, at: end)
            try await harness.settle(200)
            #expect(rig.clip == before)
            // ⌘ would pick points; without it, guides may catch the drag.
            try await harness.press(at: inside, dragTo: end)
            harness.mouse(.leftMouseUp, at: end)
            try await harness.settle(200)
            let now = try #require(position(rig.clip)), wiggler = try #require(rig.clip?.effect(id: wigglerID))
            #expect(abs(now[0] - was[0] - 60 * rig.pixelsPerPoint) < 12 * rig.pixelsPerPoint)
            let base = try #require(wiggler.keyframing?.base)
            #expect(!base.isAnimated && abs(base.value.values[0] - (now[0] - was[0])) < 1)
            #expect(wiggler.controls == before.effect(id: wigglerID)?.controls)
            #expect(refused == 0)
        }
    }

    @Test func aDragInsideTheBoxMovesTheClipAndAddsATransform() async throws {
        try await withHandles(true) {
            let rig = try Rig()
            let harness = EventHarness(rig.view, size: Self.well)
            try await harness.settle(200)
            let inside = try rig.boxInside()
            let end = CGPoint(x: inside.x + 50, y: inside.y - 20)
            try await harness.press(at: inside, dragTo: end)
            // Held while dragging: the project is as it was.
            #expect(rig.state.held != nil)
            harness.mouse(.leftMouseUp, at: end)
            try await harness.settle(200)
            let moved = try #require(position(rig.clip))
            #expect(abs(moved[0] - 50 * rig.pixelsPerPoint) <= 1)
            #expect(abs(moved[1] + 20 * rig.pixelsPerPoint) <= 1)
            #expect(rig.state.held == nil)
        }
    }

    /// Box Mask picked: its crosshair moves the anchor and leaves the mask
    /// where it is, and a drag inside moves the mask and not the clip.
    @Test func aMasksAnchorAndInsideAreDragged() async throws {
        try await withHandles(true) {
            let rig = try Rig()
            let mask = Effect(kind: EffectKind(package: "rectangleMask"))
            rig.state.value.editClip(rig.clipID, in: rig.timelineID) { $0.effects.append(mask) }
            rig.effects.selectedEffectID = mask.id
            @MainActor func numbers(_ name: String) -> [Double] {
                rig.clip?.effect(id: mask.id)?.control(ControlKind(package: "rectangleMask", control: name))?.values(at: .zero) ?? []
            }
            let harness = EventHarness(rig.view, size: Self.well)
            try await harness.settle(200)
            let mapping = ViewerMapping(frameSize: rig.frameSize, wellSize: Self.well)
            let middle = CGPoint(x: rig.frameSize.width / 2, y: rig.frameSize.height / 2)
            // The mask starts 960 by 540: onto its right edge's middle.
            let edge = mapping.toView(CGPoint(x: middle.x + 480, y: middle.y))
            try await harness.press(at: mapping.toView(middle), dragTo: edge)
            harness.mouse(.leftMouseUp, at: edge)
            try await harness.settle(200)
            #expect(numbers("maskAnchor") == [100, 0] && numbers("maskCenter") == [480, 0])
            let inside = mapping.toView(CGPoint(x: middle.x - 200, y: middle.y - 100))
            let end = CGPoint(x: inside.x + 40, y: inside.y + 25)
            try await harness.press(at: inside, dragTo: end)
            harness.mouse(.leftMouseUp, at: end)
            try await harness.settle(200)
            let moved = numbers("maskCenter")
            try #require(moved.count == 2)
            #expect(abs(moved[0] - 480 - 40 * rig.pixelsPerPoint) <= 1 && abs(moved[1] - 25 * rig.pixelsPerPoint) <= 1)
            #expect(numbers("maskAnchor") == [100, 0])
            #expect(rig.clip?.effects.contains { $0.kind == .transform } == false)
        }
    }

    @Test func aPressThatBarelyMovesChangesNothing() async throws {
        try await withHandles(true) {
            let rig = try Rig()
            let harness = EventHarness(rig.view, size: Self.well)
            try await harness.settle(200)
            let inside = try rig.boxInside()
            try await harness.press(at: inside, dragTo: CGPoint(x: inside.x + 2, y: inside.y), steps: 2)
            harness.mouse(.leftMouseUp, at: CGPoint(x: inside.x + 2, y: inside.y))
            try await harness.settle(200)
            #expect(rig.clip?.effects.contains { $0.kind == .transform } == false)
        }
    }

    @Test func escapePutsBackATransformTheDragAdded() async throws {
        try await withHandles(true) {
            let rig = try Rig()
            let before = rig.clip
            let harness = EventHarness(rig.view, size: Self.well)
            try await harness.settle(200)
            let inside = try rig.boxInside()
            let end = CGPoint(x: inside.x + 60, y: inside.y)
            try await harness.press(at: inside, dragTo: end)
            harness.escape()
            try await harness.settle()
            harness.mouse(.leftMouseUp, at: end)
            try await harness.settle(200)
            #expect(rig.clip == before)
        }
    }

    @Test func playingHidesTheHandlesAndTakesNoPresses() async throws {
        try await withHandles(true) {
            let rig = try Rig()
            let harness = EventHarness(rig.view, size: Self.well)
            rig.playback.togglePlayback()
            try await harness.settle(200)
            // Else a press that moved the box says nothing about playing
            // (it failed once in a whole-suite UI_EVENTS run; F5).
            #expect(rig.playback.isPlaying, "not playing yet when pressed")
            let inside = try rig.boxInside()
            try await harness.press(at: inside, dragTo: CGPoint(x: inside.x + 50, y: inside.y))
            harness.mouse(.leftMouseUp, at: CGPoint(x: inside.x + 50, y: inside.y))
            try await harness.settle(200)
            if rig.playback.isPlaying { rig.playback.togglePlayback() }
            #expect(rig.clip?.effects.contains { $0.kind == .transform } == false)
        }
    }

    @Test func aClickGivesTheKeysAndTheArrowsNudge() async throws {
        try await withHandles(true) {
            let rig = try Rig()
            let harness = EventHarness(rig.view, size: Self.well)
            try await harness.settle(200)
            try await harness.click(at: try rig.boxInside())
            harness.key(code: 124, characters: "\u{F703}")
            try await harness.settle()
            harness.key(code: 125, characters: "\u{F701}", flags: .shift)
            try await harness.settle(200)
            #expect(position(rig.clip) == [1, 10])
            // Tab picks Scale; ↑ scales up.
            harness.key(code: 48, characters: "\t")
            try await harness.settle()
            harness.key(code: 126, characters: "\u{F700}")
            try await harness.settle(200)
            #expect(rig.clip?.effects.first { $0.kind == .transform }?.control(.scale)?.values(at: .zero) == [101, 101])
        }
    }

    /// A selected rectangle's linear fill gradient, its stops at its ends:
    /// the End, not the stop drawn below it, takes the press, and dragging
    /// it 50 points moves it 50 points' worth of pixels, as that many
    /// presses of the arrow would.
    @Test(arguments: [true, false]) func aGradientEndFollowsThePointer(showsHandles: Bool) async throws {
        // Highlighted, it shows its handles whatever Show Handles says.
        try await withHandles(showsHandles) {
            let rig = try Rig()
            let shapeID = try #require(rig.clip?.effects.first?.id)
            var project = rig.state.value
            project.editEffect(shapeID, ofClip: rig.clipID, in: rig.timelineID) { $0.changeControl(.fill) { $0.setPaint(.linear) } }
            rig.state.value = project
            let fillID = try #require(rig.clip?.effects.first?.control(.fill)?.id)
            rig.effects.select(effect: shapeID, control: fillID)
            let harness = EventHarness(rig.view, size: Self.well)
            try await harness.settle(200)
            let clip = try #require(rig.clip)
            let context = HandleContext(
                clip: clip, sourceTime: .zero, frameSize: rig.frameSize, pictureRect: CGRect(origin: .zero, size: rig.frameSize),
                selectedEffectID: shapeID
            )
            let handles = GradientHandles(effectID: shapeID, controlID: fillID).handles(context)
            let end = try #require(handles.first { $0.name == "Gradient End" }?.place)
            let before = try #require(clip.effects.first?.control(.fill)?.gradient(at: .zero)?.end)
            let mapping = ViewerMapping(frameSize: rig.frameSize, wellSize: Self.well)
            let from = mapping.toView(end)
            // Up and in, clear of the box's edge.
            let to = CGPoint(x: from.x - 50, y: from.y - 30)
            try await harness.press(at: from, dragTo: to)
            harness.mouse(.leftMouseUp, at: to)
            try await harness.settle(200)
            let after = try #require(rig.clip?.effects.first?.control(.fill)?.gradient(at: .zero)?.end)
            let bounds = CGSize(width: 960, height: 540)
            let moved = CGSize(width: (after.x - before.x) * bounds.width, height: (after.y - before.y) * bounds.height)
            #expect(abs(moved.width + 50 * rig.pixelsPerPoint) <= 2)
            #expect(abs(moved.height + 30 * rig.pixelsPerPoint) <= 2)
        }
    }

    // MARK: Snapping and guides

    private func withSnapping(_ body: () async throws -> Void) async throws {
        let keys = [Preferences.snapping, Preferences.viewerGuides]
        let remembered = keys.map { UserDefaults.standard.object(forKey: $0) }
        for key in keys { UserDefaults.standard.set(true, forKey: key) }
        defer { for (key, value) in zip(keys, remembered) { UserDefaults.standard.set(value, forKey: key) } }
        try await withHandles(true, body)
    }

    private func guides(_ rig: Rig) -> [TimelineGuide] { rig.state.value.timeline(id: rig.timelineID)?.guides ?? [] }

    /// Moved to 5 points short of a guide the box's left edge lands on it;
    /// Command, pressed then, lets it back to where the pointer is, and
    /// let go brings it onto the guide again.
    @Test func aMoveCatchesOnAGuideAndCommandLiftsIt() async throws {
        try await withSnapping {
            let rig = try Rig()
            let clip = try #require(rig.clip)
            let left = TransformHandles.pictureRect(of: clip, in: rig.state.value, frameSize: rig.frameSize, pictureSize: nil, at: .zero).minX
            let guide = Double(left) - (60 * rig.pixelsPerPoint).rounded()
            var project = rig.state.value
            project.setGuide(TimelineGuide(axis: .vertical, position: guide), in: rig.timelineID)
            rig.state.value = project
            let harness = EventHarness(rig.view, size: Self.well)
            try await harness.settle(200)
            let inside = try rig.boxInside()
            let end = CGPoint(x: inside.x - 55, y: inside.y - 31)
            @MainActor func moved() -> Double? { rig.canvas.drag.flatMap { position($0.clip) }?[0] }
            try await harness.press(at: inside, dragTo: end)
            #expect(try #require(moved()) == guide - Double(left))
            #expect(rig.canvas.drag?.marks.contains { $0.name == "Guide" } == true)
            harness.key(code: 55, characters: "", flags: .command, type: .flagsChanged)
            try await harness.settle()
            #expect(abs(try #require(moved()) + 55 * rig.pixelsPerPoint) <= 1)
            harness.key(code: 55, characters: "", type: .flagsChanged)
            try await harness.settle()
            #expect(try #require(moved()) == guide - Double(left))
            harness.mouse(.leftMouseUp, at: end)
            try await harness.settle(200)
            #expect(position(rig.clip)?[0] == guide - Double(left))
        }
    }

    /// Out from the viewer's edge, moved, onto the middle of the frame, and
    /// off again.
    @Test func aGuideIsDraggedOutMovedAndOff() async throws {
        try await withSnapping {
            let rig = try Rig()
            let harness = EventHarness(rig.view, size: Self.well)
            try await harness.settle(200)
            let mapping = ViewerMapping(frameSize: rig.frameSize, wellSize: Self.well)
            // Clear of everything there is to catch on.
            let spot = mapping.toView(CGPoint(x: rig.frameSize.width * 0.12, y: rig.frameSize.height * 0.9))
            try await harness.press(at: CGPoint(x: 3, y: spot.y), dragTo: spot)
            #expect(guides(rig).isEmpty, "written before it was let go")
            harness.mouse(.leftMouseUp, at: spot)
            try await harness.settle(200)
            let made = try #require(guides(rig).first)
            #expect(made.axis == .vertical)
            #expect(abs(made.position - Double(rig.frameSize.width) * 0.12) <= 1)
            // To 4 points from the middle, where it catches.
            let near = CGPoint(x: mapping.toView(mapping.frameMiddle).x + 4, y: spot.y)
            try await harness.press(at: spot, dragTo: near)
            harness.mouse(.leftMouseUp, at: near)
            try await harness.settle(200)
            #expect(guides(rig) == [TimelineGuide(id: made.id, axis: .vertical, position: Double(rig.frameSize.width) / 2)])
            // Escape leaves it.
            let middle = CGPoint(x: mapping.toView(mapping.frameMiddle).x, y: spot.y)
            try await harness.press(at: middle, dragTo: spot)
            harness.escape()
            harness.mouse(.leftMouseUp, at: spot)
            try await harness.settle(200)
            #expect(guides(rig).first?.position == Double(rig.frameSize.width) / 2)
            try await harness.press(at: middle, dragTo: CGPoint(x: 2, y: spot.y))
            harness.mouse(.leftMouseUp, at: CGPoint(x: 2, y: spot.y))
            try await harness.settle(200)
            #expect(guides(rig).isEmpty)
        }
    }

    /// A guide clicked takes the arrows and Delete, and a handle lying on
    /// one is still the handle's.
    @Test func aGuideTakesTheKeysAndHandlesOnItStayReachable() async throws {
        try await withSnapping {
            let rig = try Rig()
            let clip = try #require(rig.clip)
            let rect = TransformHandles.pictureRect(of: clip, in: rig.state.value, frameSize: rig.frameSize, pictureSize: nil, at: .zero)
            var project = rig.state.value
            project.setGuide(TimelineGuide(axis: .vertical, position: Double(rect.maxX)), in: rig.timelineID)
            rig.state.value = project
            let harness = EventHarness(rig.view, size: Self.well)
            try await harness.settle(200)
            let mapping = ViewerMapping(frameSize: rig.frameSize, wellSize: Self.well)
            let corner = mapping.toView(CGPoint(x: rect.maxX, y: rect.maxY))
            let end = CGPoint(x: corner.x + 40, y: corner.y + 22)
            try await harness.press(at: corner, dragTo: end)
            #expect(rig.canvas.drag?.handle == .scale(.bottomRight))
            harness.escape()
            harness.mouse(.leftMouseUp, at: end)
            try await harness.settle(200)
            try await harness.click(at: CGPoint(x: corner.x, y: mapping.toView(.zero).y + 12))
            harness.key(code: 124, characters: "\u{F703}")
            try await harness.settle()
            harness.key(code: 123, characters: "\u{F702}", flags: .shift)
            try await harness.settle(200)
            #expect(guides(rig).first?.position == Double(rect.maxX) - 9)
            harness.key(code: 51, characters: "\u{7F}")
            try await harness.settle(200)
            #expect(guides(rig).isEmpty)
        }
    }
}
}
