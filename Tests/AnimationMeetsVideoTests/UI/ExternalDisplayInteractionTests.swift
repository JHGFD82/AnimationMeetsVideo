import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// The external display's picture with real events (see `EventHarness`; run
/// with `UI_EVENTS=1`): the pen puts points where it is clicked, and
/// scrolling and pinching move and zoom the picture.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct ExternalDisplayInteractionTests {
    private static let screen = CGSize(width: 1280, height: 720)

    /// The editor's side of it: an empty timeline with the pen picked.
    @MainActor
    private final class Rig {
        let state: ProjectState
        let history: ProjectHistory
        let timelineID: UUID
        let canvas = ViewerCanvasState()
        let playhead = PlayheadState()
        let effects = EffectsPanelState()
        let playback = PlaybackModel()
        let splitter = SceneSplitter()
        let framing = ViewerFraming(fitMargin: 0)
        /// The framing the pressed view maps with, when not `framing`.
        var shown: ViewerFraming?
        var open: ((UUID) -> Void)?
        var selection: TimelineSelection?
        let frameSize: CGSize

        init() throws {
            let project = EditingProject.empty
            timelineID = project.rootTimelineID
            frameSize = try #require(project.timeline(id: timelineID)).frameSize
            state = ProjectState(project)
            history = ProjectHistory(project: project)
            history.current = { [unowned state] in state.value }
            history.restore = { [unowned state] in state.value = $0 }
            canvas.tool = .pen
            canvas.select = { [unowned self] in selection = $0 }
            canvas.follow(playhead: playhead, effects: effects)
        }

        var view: some View {
            ExternalViewerContent(
                project: Binding(get: { self.state.value }, set: { value in
                    self.state.value = value
                    self.history.projectDidChange(value)
                }),
                primaryTimelineID: .constant(timelineID),
                primarySelection: Binding(get: { self.selection }, set: { self.selection = $0 }),
                sharedPlayback: playback, canvasState: canvas, musicUses: MusicUses(), analysis: AssetAnalysis(), onClose: {}, framing: framing
            )
            .environment(state).environment(\.projectHistory, history).environment(TapeScrubber()).environment(splitter)
        }

        var points: [CGPoint] {
            state.value.timeline(id: timelineID)?.layers.lazy.flatMap(\.clips).flatMap(\.effects)
                .first { PathHandles.applies(to: $0) }?.control(.path)?.freePath(at: .zero).vertices.map(\.point) ?? []
        }

        /// The frame pixel, from the frame's middle, at `point` in the view.
        func place(_ point: CGPoint) throws -> CGPoint {
            let at = try #require((shown ?? framing).current).toFrame(point)
            return CGPoint(x: at.x - frameSize.width / 2, y: at.y - frameSize.height / 2)
        }
    }

    private func clicks(_ places: [CGPoint], on rig: Rig, _ harness: EventHarness) async throws {
        var wanted: [CGPoint] = []
        for place in places {
            wanted.append(try rig.place(place))
            try await harness.click(at: place)
        }
        print("wanted", wanted, "got", rig.points)
        #expect(rig.points.count == wanted.count)
        for (point, want) in zip(rig.points, wanted) {
            #expect(hypot(point.x - want.x, point.y - want.y) <= 1.5)
        }
    }

    /// Where the picture is drawn in `window`, from its top left.
    private func picture(in window: NSWindow) throws -> CGRect {
        func find(_ view: NSView) -> ViewerLayerHostView? { view as? ViewerLayerHostView ?? view.subviews.lazy.compactMap(find).first }
        let content = try #require(window.contentView), layer = try #require(find(content))
        var frame = layer.convert(layer.bounds, to: content)
        if !content.isFlipped { frame.origin.y = content.bounds.height - frame.maxY }
        return frame
    }

    /// The picture is drawn where the canvas maps its presses.
    private func expectPicture(in window: NSWindow, at framing: ViewerFraming) throws {
        let drawn = try picture(in: window), mapped = try #require(framing.current).pictureRect
        #expect(abs(drawn.minX - mapped.minX) < 1 && abs(drawn.minY - mapped.minY) < 1)
        #expect(abs(drawn.width - mapped.width) < 1 && abs(drawn.height - mapped.height) < 1)
    }

    // The zoomed in one keeps clear of the frame's middle, which points
    // snap to.
    private static let places = [CGPoint(x: 311, y: 190), CGPoint(x: 903, y: 171), CGPoint(x: 1010, y: 505), CGPoint(x: 420, y: 560)]

    @Test func thePenPutsPointsWhereItIsClicked() async throws {
        let rig = try Rig()
        let harness = EventHarness(rig.view, size: Self.screen)
        try await harness.settle(300)
        try await clicks(Self.places, on: rig, harness)
    }

    @Test func thePenPutsPointsWhereItIsClickedZoomedIn() async throws {
        let rig = try Rig()
        let harness = EventHarness(rig.view, size: Self.screen)
        try await harness.settle(300)
        rig.framing.apply(try #require(rig.framing.current).zoomed(by: 2.3, about: CGPoint(x: 300, y: 100)))
        try await harness.settle(100)
        try await clicks(Self.places, on: rig, harness)
    }

    @Test func scrollingMovesThePicture() async throws {
        let rig = try Rig()
        let harness = EventHarness(rig.view, size: Self.screen)
        try await harness.settle(300)
        let before = try #require(rig.framing.current).pictureRect
        harness.scroll(by: CGVector(dx: 40, dy: 25), at: CGPoint(x: 600, y: 300))
        try await harness.settle(100)
        let after = try #require(rig.framing.current).pictureRect
        #expect(abs(after.minX - before.minX - 40) < 1 && abs(after.minY - before.minY - 25) < 1)
        try expectPicture(in: harness.window, at: rig.framing)
    }

    @Test func pinchingZoomsAboutThePointer() async throws {
        let rig = try Rig()
        let harness = EventHarness(rig.view, size: Self.screen)
        try await harness.settle(300)
        let at = CGPoint(x: 400, y: 300)
        let before = try #require(rig.framing.current), spot = before.toFrame(at)
        try await harness.pinch(by: [0.1, 0.2, 0.2], at: at)
        let after = try #require(rig.framing.current)
        #expect(after.effectiveZoom > before.effectiveZoom * 1.3)
        let now = after.toFrame(at)
        #expect(hypot(now.x - spot.x, now.y - spot.y) < 2)
        try expectPicture(in: harness.window, at: rig.framing)
    }

    /// A press whose release never came doesn't keep the picture from
    /// being scrolled and pinched from then on.
    @Test func aPressWithNoReleaseLeavesScrollingAlone() async throws {
        let rig = try Rig()
        let harness = EventHarness(rig.view, size: Self.screen)
        try await harness.settle(300)
        harness.mouse(.leftMouseDown, at: Self.places[0])
        try await harness.settle(100)
        #expect(rig.canvas.isPenPressed)
        let before = try #require(rig.framing.current).pictureRect
        harness.scroll(by: CGVector(dx: 30, dy: 0), at: CGPoint(x: 600, y: 300))
        #expect(abs(try #require(rig.framing.current).pictureRect.minX - before.minX - 30) < 1)
        // With the button held a lasso's does: it works by the picture's
        // place as it began.
        rig.canvas.isButtonDown = { true }
        rig.canvas.isMaskPressed = true
        harness.scroll(by: CGVector(dx: 30, dy: 0), at: CGPoint(x: 600, y: 300))
        #expect(abs(try #require(rig.framing.current).pictureRect.minX - before.minX - 30) < 1)
        harness.mouse(.leftMouseUp, at: Self.places[0])
        try await harness.settle(200)
    }

    @Test func pinchingWorksInTheViewer() async throws {
        let rig = try Rig()
        let harness = EventHarness(
            ViewerCanvas(framing: rig.framing, frameSize: rig.frameSize, playback: rig.playback), size: Self.screen
        )
        try await harness.settle(300)
        rig.framing.note(rig.framing.mapping(frameSize: rig.frameSize, wellSize: Self.screen, backingScale: 2))
        let before = try #require(rig.framing.current).effectiveZoom
        try await harness.pinch(by: [0.2, 0.3], at: CGPoint(x: 400, y: 300))
        #expect(try #require(rig.framing.current).effectiveZoom > before * 1.3)
    }

    /// The scene splitter's picture is here while the splitter is open.
    @Test func theSplittersPictureShowsWhileItIsOpen() async throws {
        let rig = try Rig()
        let harness = EventHarness(rig.view, size: Self.screen)
        func isShown() -> Bool {
            func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
            return harness.window.contentView.map(all)?.contains {
                ($0 as? PlayerContainerView)?.playerLayer.player === rig.splitter.skim.player
            } ?? false
        }
        try await harness.settle(300)
        #expect(!isShown())
        let footage = MediaClip(
            name: "Skate", kind: .video, url: URL(fileURLWithPath: "/nonexistent/skate.mov"), duration: CMTime(value: 10, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        var project = EditingProject.empty
        project.addMedia(footage)
        rig.splitter.update(project: project)
        rig.splitter.openForPreview(SceneSplitter.Focus(assetID: footage.id, start: .zero, end: footage.duration))
        rig.splitter.hover(atSeconds: 3)
        try await waitUntil("the splitter's picture to show") { isShown() }
        rig.splitter.close()
        try await waitUntil("the timeline's picture to come back") { !isShown() }
    }

    // MARK: Beside the editor

    /// The editor's window as far as the display goes: it holds the
    /// timeline shown and the selection itself, as `EditorView` does, with
    /// a viewer of its own at another size.
    private struct Editor: View {
        let rig: Rig
        let display: ExternalDisplayController
        @Bindable var state: ProjectState
        @State private var timelineID: UUID
        @State private var selection: TimelineSelection?
        @State private var framing = ViewerFraming()

        init(rig: Rig, display: ExternalDisplayController) {
            self.rig = rig
            self.display = display
            state = rig.state
            _timelineID = State(initialValue: rig.timelineID)
        }

        var body: some View {
            ViewerCanvas(
                framing: framing, frameSize: rig.frameSize, playback: rig.playback,
                handles: ViewerHandlesSource(
                    project: $state.value, timelineID: timelineID, selection: selection, effectsState: rig.effects, playhead: rig.playhead, state: rig.canvas
                )
            )
            .onAppear {
                rig.canvas.select = { selection = $0 }
                rig.open = { timelineID = $0 }
                display.start(
                    on: NSScreen.main!, part: CGRect(origin: CGPoint(x: 700, y: 200), size: ExternalDisplayInteractionTests.screen), project: $state.value,
                    projectState: state, primaryTimelineID: $timelineID, primarySelection: $selection, sharedPlayback: rig.playback,
                    canvasState: rig.canvas, musicUses: MusicUses(), renderer: RenderScheduler(), tapeScrubber: nil, analysis: AssetAnalysis(),
                    history: rig.history, undoManager: nil
                )
            }
            .onChange(of: selection) { rig.selection = selection }
        }
    }

    private func withEditor(_ body: (Rig, ExternalDisplayController, EventHarness) async throws -> Void) async throws {
        let rig = try Rig(), display = ExternalDisplayController()
        rig.shown = display.framing
        let editor = EventHarness(Editor(rig: rig, display: display).environment(rig.state).environment(\.projectHistory, rig.history), size: CGSize(width: 480, height: 300))
        try await editor.settle(300)
        defer { display.stop() }
        let harness = EventHarness(window: try #require(display.window))
        try await harness.settle(300)
        try await body(rig, display, harness)
    }

    @Test func besideTheEditorThePenPutsPointsWhereItIsClicked() async throws {
        try await withEditor { rig, _, harness in
            try await clicks(Self.places, on: rig, harness)
        }
    }

    @Test func besideTheEditorScrollingAndPinchingWork() async throws {
        try await withEditor { rig, display, harness in
            let before = try #require(display.framing.current)
            harness.scroll(by: CGVector(dx: 40, dy: 25), at: CGPoint(x: 600, y: 300))
            try await harness.settle(100)
            let moved = try #require(display.framing.current)
            #expect(abs(moved.pictureRect.minX - before.pictureRect.minX - 40) < 1)
            try expectPicture(in: harness.window, at: display.framing)
            try await harness.pinch(by: [0.2, 0.3], at: CGPoint(x: 400, y: 300))
            #expect(try #require(display.framing.current).effectiveZoom > before.effectiveZoom * 1.3)
            try expectPicture(in: harness.window, at: display.framing)
            try await clicks([CGPoint(x: 311, y: 190), CGPoint(x: 903, y: 171)], on: rig, harness)
        }
    }

    /// Over the menu bar and the Dock while the app is active, and among
    /// the other windows while another app is; menus stay over it.
    @Test func theDisplayIsOverTheMenuBarWhileTheAppIsActive() async throws {
        try await withEditor { _, display, _ in
            let window = try #require(display.window)
            NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
            #expect(window.level.rawValue > NSWindow.Level.mainMenu.rawValue)
            #expect(window.level.rawValue < NSWindow.Level.popUpMenu.rawValue)
            #expect(window.level.rawValue > Int(CGWindowLevelForKey(.dockWindow)))
            // A popover from its bar is over it too.
            let popover = NSPopover(), shown = NSViewController()
            shown.view = NSView(frame: CGRect(x: 0, y: 0, width: 80, height: 40))
            popover.contentViewController = shown
            popover.show(relativeTo: CGRect(x: 100, y: 100, width: 10, height: 10), of: try #require(window.contentView), preferredEdge: .maxY)
            let over = try #require(shown.view.window)
            #expect(over.level.rawValue >= window.level.rawValue)
            #expect(over.parent === window)
            popover.close()
            NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
            #expect(window.level == .normal)
        }
    }

    /// The timeline the editor opens and the clip it selects reach the
    /// display, which isn't part of the editor's window.
    @Test func theDisplayFollowsTheTimelineTheEditorOpens() async throws {
        try await withEditor { rig, _, harness in
            let made = rig.state.value.addTimeline(name: "Other", frameSize: rig.frameSize, frameRate: 24, colorSpace: .rec709)
            rig.open?(made)
            try await harness.settle(200)
            try await harness.click(at: Self.places[0])
            #expect(rig.state.value.timeline(id: made)?.layers.flatMap(\.clips).count == 1)
            #expect(rig.points.isEmpty)
        }
    }
}
}
