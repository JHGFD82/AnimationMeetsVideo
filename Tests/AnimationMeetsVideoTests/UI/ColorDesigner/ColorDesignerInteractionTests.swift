import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// The Color Designer's wheels and eyedropper, with real events (see
/// `EventHarness`; run with `UI_EVENTS=1`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct ColorDesignerInteractionTests {
    @MainActor
    private final class Rig {
        let state: ProjectState
        let hud = KeyframeGraphHUDs()
        let key: KeyframeDesignerKey
        let colorID: UUID

        init() throws {
            let made = try ColorDesignTests.solid()
            key = KeyframeDesignerKey(timelineID: made.project.rootTimelineID, clipID: made.clipID)
            colorID = made.ids[0]
            state = ProjectState(made.project)
            hud.update(project: made.project)
            hud.onEdit = { [weak self] change in
                guard let self else { return }
                change(&state.value)
                hud.update(project: state.value)
            }
        }

        func balance(_ wheel: WheelBalance.Wheel) -> WheelBalance {
            WheelBalance(wheel, state.value.clipAndLayer(key.clipID, in: key.timelineID)?.clip.effect(id: colorID)?.control(wheel.kind)?.values(at: .zero) ?? [])
        }
    }

    @Test func aWheelIsDraggedAndMovedByTheArrows() async throws {
        let rig = try Rig()
        let size = CGSize(width: 160, height: 220)
        let harness = EventHarness(ColorWheel(hud: rig.hud, key: rig.key, colorID: rig.colorID, wheel: .gain), size: size)
        try await harness.settle(300)
        // The disc fills the width, between the name and the slider.
        let middle = CGPoint(x: 80, y: 112)
        let to = CGPoint(x: middle.x + 40, y: middle.y - 24)
        try await harness.press(at: middle, dragTo: to)
        harness.mouse(.leftMouseUp, at: to)
        try await harness.settle(200)
        let dragged = rig.balance(.gain).place
        #expect(dragged.x > 0.3 && dragged.y > 0.15, "\(dragged)")
        #expect(rig.balance(.gain).values[0] == 1)
        harness.key(code: 123, characters: "\u{F702}", flags: .shift)
        try await harness.settle(100)
        let moved = rig.balance(.gain).place
        #expect(abs(moved.x - dragged.x + 0.1) < 0.01 && abs(moved.y - dragged.y) < 0.01, "\(moved)")
        // Delete takes the lean out.
        harness.key(code: 51, characters: "\u{7F}")
        try await harness.settle(100)
        #expect(rig.balance(.gain).isNeutral)
    }

    /// Escape during a drag puts the wheel back.
    @Test func escapePutsAWheelBack() async throws {
        let rig = try Rig()
        let harness = EventHarness(ColorWheel(hud: rig.hud, key: rig.key, colorID: rig.colorID, wheel: .lift), size: CGSize(width: 160, height: 220))
        try await harness.settle(300)
        let middle = CGPoint(x: 80, y: 112), to = CGPoint(x: 80, y: 150)
        try await harness.press(at: middle, dragTo: to)
        #expect(!rig.balance(.lift).isNeutral)
        harness.escape()
        try await harness.settle(100)
        harness.mouse(.leftMouseUp, at: to)
        try await harness.settle(200)
        #expect(rig.balance(.lift).isNeutral)
    }

    /// A click takes the spot in the frame it is over; the arrows and
    /// Return do without one; Escape gives up.
    @Test func theEyedropperTakesASpot() async throws {
        let state = ViewerCanvasState()
        var taken: [CGPoint] = []
        func pick() { state.colorPick = ViewerCanvasState.ColorPick(prompt: "Click something gray") { taken.append($0) } }
        let mapping = ViewerMapping(frameSize: CGSize(width: 1920, height: 1080), wellSize: CGSize(width: 712, height: 441))
        let harness = EventHarness(PickHost(state: state, mapping: mapping), size: mapping.wellSize)
        pick()
        try await harness.settle(300)
        // Three quarters across the frame and a quarter down.
        try await harness.click(at: mapping.toView(CGPoint(x: 1440, y: 270)))
        try await harness.settle(100)
        let clicked = try #require(taken.first)
        #expect(abs(clicked.x - 0.75) < 0.01 && abs(clicked.y - 0.25) < 0.01)
        #expect(state.colorPick == nil)

        pick()
        try await harness.settle(300)
        harness.key(code: 124, characters: "\u{F703}", flags: .shift)
        try await harness.settle(100)
        harness.key(code: 36, characters: "\r")
        try await harness.settle(100)
        #expect(taken.count == 2 && abs((taken.last?.x ?? 0) - 0.55) < 0.01 && abs((taken.last?.y ?? 0) - 0.5) < 0.01, "\(taken)")

        pick()
        try await harness.settle(300)
        harness.escape()
        try await harness.settle(100)
        #expect(state.colorPick == nil && taken.count == 2)
    }

    private struct PickHost: View {
        let state: ViewerCanvasState
        let mapping: ViewerMapping
        @State private var playback = PlaybackModel()

        var body: some View {
            ZStack {
                Color.black
                if let pick = state.colorPick {
                    ColorPickOverlay(state: state, pick: pick, mapping: mapping, playback: playback, showsOtherPicture: false)
                }
            }
        }
    }
}
}
