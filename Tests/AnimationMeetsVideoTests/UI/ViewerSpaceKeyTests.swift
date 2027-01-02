import AppKit
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// Space in the viewer's window with real events (see `EventHarness`; run
/// with `UI_EVENTS=1`), and docs/viewer-handles.md, "Space": it plays from
/// anywhere in the window but a text field being typed in; held with the
/// pointer over the picture it is the hand, whatever the tool, and a tap
/// there still plays.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct ViewerSpaceKeyTests {
    private static let size = CGSize(width: 1000, height: 500)
    /// The canvas's well, right of a strip that stands in for the rest of
    /// the window (the browser, the timeline).
    private static let strip = 240.0
    private static let well = CGSize(width: size.width - strip, height: size.height)

    @MainActor
    private final class Rig {
        let state = ProjectState(EditingProject.empty)
        let playback = PlaybackModel()
        let playhead = PlayheadState()
        let effects = EffectsPanelState()
        let canvas = ViewerCanvasState()
        let framing = ViewerFraming()
        let frameSize = CGSize(width: 1920, height: 1080)
        var plays = 0
        var typed = ""

        var view: some View { Host(rig: self).environment(state) }

        var mapping: ViewerMapping {
            framing.current ?? framing.mapping(frameSize: frameSize, wellSize: ViewerSpaceKeyTests.well, backingScale: 2)
        }
    }

    private struct Host: View {
        let rig: Rig

        var body: some View {
            let project = rig.state.value
            HStack(spacing: 0) {
                VStack {
                    TextField("Name", text: Binding(get: { rig.typed }, set: { rig.typed = $0 }))
                        .frame(width: 200)
                    Spacer()
                }
                .frame(width: ViewerSpaceKeyTests.strip)
                ViewerCanvas(
                    framing: rig.framing, frameSize: rig.frameSize, playback: rig.playback,
                    handles: ViewerHandlesSource(
                        project: Binding(get: { project }, set: { rig.state.value = $0 }), timelineID: project.rootTimelineID,
                        selection: nil, effectsState: rig.effects, playhead: rig.playhead, state: rig.canvas
                    ),
                    onPlay: {
                        rig.plays += 1
                        return true
                    }
                )
            }
        }
    }

    /// A place in the well, in the window's points.
    private func inWell(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: Self.strip + x, y: y) }

    private func space(_ harness: EventHarness, down: Bool) {
        harness.key(code: 49, characters: " ", type: down ? .keyDown : .keyUp)
    }

    private func zoomIn(_ rig: Rig) {
        rig.framing.apply(rig.mapping.zoomed(to: 2, about: CGPoint(x: Self.well.width / 2, y: Self.well.height / 2)))
    }

    @Test func awayFromThePictureItPlaysAsItGoesDown() async throws {
        let rig = Rig()
        let harness = EventHarness(rig.view, size: Self.size)
        try await harness.settle(200)
        harness.mouse(.mouseMoved, at: CGPoint(x: 100, y: 300))
        try await harness.settle()
        space(harness, down: true)
        try await harness.settle()
        #expect(rig.plays == 1)
        #expect(!rig.canvas.isHandHeld)
        space(harness, down: false)
        try await harness.settle()
        #expect(rig.plays == 1, "the release played again")
    }

    @Test func aTapOverThePicturePlaysAsItComesUp() async throws {
        let rig = Rig()
        let harness = EventHarness(rig.view, size: Self.size)
        try await harness.settle(200)
        harness.mouse(.mouseMoved, at: inWell(300, 250))
        try await harness.settle()
        space(harness, down: true)
        // Read before any wait, so the tap is well inside its time.
        #expect(rig.canvas.isHandHeld)
        #expect(rig.plays == 0)
        space(harness, down: false)
        try await harness.settle()
        #expect(rig.plays == 1)
        #expect(!rig.canvas.isHandHeld)
    }

    @Test func heldOverThePictureItIsTheHandWhateverTheTool() async throws {
        for tool in [ViewerTool.arrow, .brush, .pen] {
            let rig = Rig()
            rig.canvas.pick(tool)
            let harness = EventHarness(rig.view, size: Self.size)
            try await harness.settle(200)
            zoomIn(rig)
            harness.mouse(.mouseMoved, at: inWell(300, 250))
            try await harness.settle()
            let before = rig.mapping.toView(.zero)
            space(harness, down: true)
            try await harness.settle()
            try await harness.press(at: inWell(300, 250), dragTo: inWell(340, 270))
            harness.mouse(.leftMouseUp, at: inWell(340, 270))
            try await harness.settle()
            space(harness, down: false)
            try await harness.settle()
            let after = rig.mapping.toView(.zero)
            #expect(abs(after.x - before.x - 40) <= 1 && abs(after.y - before.y - 20) <= 1, "\(tool) moved \(before) to \(after)")
            #expect(rig.plays == 0, "\(tool) played")
            #expect(rig.state.value.timelines.allSatisfy { $0.layers.isEmpty }, "\(tool) drew")
        }
    }

    /// Drawing with the pen or Trace, neither a tap over the picture nor
    /// Space anywhere else plays the timeline; the other tools leave it be.
    @Test(arguments: [ViewerTool.pen, .trace, .lasso])
    func itNeverPlaysWhileDrawingWithThePenOrTrace(_ tool: ViewerTool) async throws {
        let rig = Rig()
        rig.canvas.pick(tool)
        let harness = EventHarness(rig.view, size: Self.size)
        try await harness.settle(200)
        for place in [CGPoint(x: 100, y: 300), inWell(300, 250)] {
            harness.mouse(.mouseMoved, at: place)
            try await harness.settle()
            space(harness, down: true)
            space(harness, down: false)
            try await harness.settle()
        }
        #expect(rig.plays == (tool == .lasso ? 2 : 0))
        #expect(!rig.canvas.isHandHeld)
    }

    @Test func heldStillPastATapItDoesNotPlay() async throws {
        let rig = Rig()
        let harness = EventHarness(rig.view, size: Self.size)
        try await harness.settle(200)
        harness.mouse(.mouseMoved, at: inWell(300, 250))
        try await harness.settle()
        space(harness, down: true)
        try await harness.settle(Int(ViewerSpaceKey.tapTime * 1000) + 200)
        space(harness, down: false)
        try await harness.settle()
        #expect(rig.plays == 0)
    }

    @Test func typedInAFieldItIsASpace() async throws {
        let rig = Rig()
        let harness = EventHarness(rig.view, size: Self.size)
        try await harness.settle(200)
        try await harness.click(at: CGPoint(x: 100, y: 12))
        try await waitUntil("the field takes the keys") { harness.window.firstResponder is NSText }
        harness.key(code: 0, characters: "a")
        space(harness, down: true)
        space(harness, down: false)
        harness.key(code: 11, characters: "b")
        try await harness.settle()
        #expect(rig.plays == 0)
        #expect(rig.typed == "a b")
    }
}
}
