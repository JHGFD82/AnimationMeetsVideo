import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// The Mask Designer over the whole editor with real events (see
/// `EventHarness`; run with `UI_EVENTS=1`): the viewer goes on working
/// under its card, and nothing else does (docs/mask-designer.md, "The
/// designer").
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct MaskDesignerInteractionTests {
    @MainActor @Observable
    fileprivate final class Rig {
        let state: ProjectState
        let history: ProjectHistory
        let undoManager = UndoManager()
        let fixture: InkFixture
        let playback = PlaybackModel()
        let canvas = ViewerCanvasState()
        let graphs = KeyframeGraphHUDs()
        var selection: TimelineSelection?

        init() async throws {
            fixture = try await InkFixture()
            state = ProjectState(fixture.project)
            history = ProjectHistory(project: fixture.project)
            history.undoManager = undoManager
            history.current = { [unowned state] in state.value }
            history.restore = { [unowned state] in state.value = $0 }
            ClickKeys.install()
        }

        var clip: TimelineClip? { state.value.clipAndLayer(fixture.clipID, in: fixture.timelineID)?.clip }

        func close() {
            graphs.closeAll()
            playback.clearItem()
            fixture.cleanUp()
        }
    }

    fileprivate struct Host: View {
        @Bindable var rig: Rig
        @State private var renderer = RenderScheduler()
        @State private var imports = MediaImports()
        @State private var beatMatch = BeatMatchController()
        @State private var motionDesign = MotionDesignController()
        @State private var skim = BrowserSkim()
        @State private var sceneSplitter = SceneSplitter()
        @State private var usesFinder = UsesFinder()

        var body: some View {
            TimelineEditorSurface(
                stored: Binding(get: { rig.state.value }, set: { value in
                    rig.state.value = value
                    rig.history.projectDidChange(value)
                }),
                timelineID: rig.fixture.timelineID, selectTimeline: { _ in }, selection: $rig.selection,
                playback: rig.playback, analysis: AssetAnalysis(), canvasState: rig.canvas, sharedGraphs: rig.graphs
            ) { EmptyView() }
            .environment(rig.state)
            .environment(\.projectHistory, rig.history)
            .environment(renderer).environment(imports).environment(beatMatch).environment(motionDesign)
            .environment(skim).environment(sceneSplitter).environment(usesFinder)
        }
    }

    private static let size = CGSize(width: 1300, height: 900)

    private func opened(_ rig: Rig) async throws -> (EventHarness, DraftCard) {
        let harness = EventHarness(Host(rig: rig), size: Self.size)
        try await waitUntil("the surface to take the graphs") { rig.graphs.playback != nil }
        try await harness.settle(400)
        rig.graphs.openMaskDesigner(KeyframeDesignerKey(timelineID: rig.fixture.timelineID, clipID: rig.fixture.clipID))
        try await waitUntil("the card to open") { rig.graphs.designerCard != nil }
        let card = try #require(rig.graphs.designerCard)
        try await waitUntil("the card and the viewer to be placed") { !card.frame.isNull && !card.liveFrame.isNull }
        try await harness.settle(500)
        return (harness, card)
    }

    /// The part of the viewer the card leaves uncovered.
    private func uncovered(_ card: DraftCard) -> CGRect {
        CGRect(x: card.liveFrame.minX, y: card.liveFrame.minY, width: card.liveFrame.width, height: min(card.liveFrame.maxY, card.frame.minY) - card.liveFrame.minY)
    }

    @Test func aMarqueeDrawnUnderItIsAPartOfItsMask() async throws {
        let rig = try await Rig()
        defer { rig.close() }
        let (harness, card) = try await opened(rig)
        let mask = try #require(rig.graphs.maskDesign?.maskID)
        #expect(rig.selection?.timelineClipID == rig.fixture.clipID)

        rig.canvas.tool = .marquee
        try await harness.settle(200)
        let viewer = uncovered(card)
        #expect(viewer.height > 150)
        let a = CGPoint(x: viewer.midX - 40, y: viewer.midY - 30), b = CGPoint(x: viewer.midX + 40, y: viewer.midY + 30)
        try await harness.press(at: a, dragTo: b)
        harness.mouse(.leftMouseUp, at: b)
        try await harness.settle(300)
        let parts = rig.clip?.effects.maskParts(of: mask) ?? []
        #expect(parts.map(\.kind.rawValue) == ["rectangleMask"])
        #expect(rig.graphs.designerSession?.canUndo == true)
        #expect(!rig.undoManager.canUndo)
    }

    /// Drags over the uncovered middle of the viewer: round it for a lasso.
    private func draw(_ harness: EventHarness, _ card: DraftCard, by dx: CGFloat, loops: Bool = false) async throws {
        let viewer = uncovered(card), c = CGPoint(x: viewer.midX + dx, y: viewer.midY)
        let corners = [(-30, -30), (30, -30), (30, 30), (-30, 30), (-30, -26)].map { CGPoint(x: c.x + CGFloat($0.0), y: c.y + CGFloat($0.1)) }
        if loops {
            try await harness.press(at: corners[0], dragTo: corners[1])
            for corner in corners.dropFirst(2) { harness.mouse(.leftMouseDragged, at: corner) }
            harness.mouse(.leftMouseUp, at: corners[4])
        } else {
            try await harness.press(at: corners[0], dragTo: corners[2])
            harness.mouse(.leftMouseUp, at: corners[2])
        }
        try await harness.settle(300)
    }

    /// A mask with nothing in it is started from the card: Rectangle picks
    /// the tool, and each shape drawn is a part of its own.
    @Test func aMaskIsStartedFromTheCardAndEachShapeIsAPart() async throws {
        let rig = try await Rig()
        defer { rig.close() }
        let (harness, card) = try await opened(rig)
        let mask = try #require(rig.graphs.maskDesign?.maskID)
        // The third way to draw, as `maskDesignerStart` shows it.
        try await harness.click(at: CGPoint(x: card.frame.minX + 503, y: card.frame.minY + 215))
        try await waitUntil("the tool to be picked") { rig.canvas.tool == .marquee }
        #expect(rig.canvas.marquee == .rectangle && rig.canvas.maskJoin == .add)
        try await harness.settle(200)
        try await draw(harness, card, by: -40)
        try await draw(harness, card, by: 40)
        let parts = rig.clip?.effects.maskParts(of: mask) ?? []
        #expect(parts.map(\.kind.rawValue) == ["rectangleMask", "rectangleMask"])
        #expect(parts.allSatisfy { $0.part?.mode == .add })
        // A shape would be a clip of its own, so its key picks nothing.
        rig.canvas.pick(.shape)
        #expect(rig.canvas.tool == .marquee)
        rig.graphs.closeDesigner()
        try await waitUntil("the tools to be as before") { rig.canvas.tool == .arrow && rig.canvas.maskJoin == nil }
    }

    /// After Redraw, a lasso is the part's shape on that drawing; the next
    /// one is a part again.
    @Test func aLassoAfterRedrawIsTheSamePart() async throws {
        let rig = try await Rig()
        defer { rig.close() }
        let (harness, card) = try await opened(rig)
        let mask = try #require(rig.graphs.maskDesign?.maskID)
        rig.canvas.pick(.lasso)
        try await harness.settle(200)
        try await draw(harness, card, by: -40, loops: true)
        let part = try #require(rig.clip?.effects.maskParts(of: mask).first)
        #expect(part.kind == .pathMask)
        let playhead = try #require(rig.canvas.playhead)
        rig.canvas.redrawing = .init(effectID: part.id, time: playhead.time)
        try await draw(harness, card, by: 40, loops: true)
        let redrawn = rig.clip?.effects.maskParts(of: mask) ?? []
        #expect(redrawn.map(\.id) == [part.id])
        #expect(redrawn.first?.control(.path)?.number != part.control(.path)?.number)
        #expect(rig.canvas.redrawing == nil)
        try await draw(harness, card, by: -40, loops: true)
        #expect(rig.clip?.effects.maskParts(of: mask).count == 2)
    }

    /// Drawing with the pen under the card: each point is a step of the
    /// card's to undo, and ⌘A picks them all with the pointer over the
    /// picture, whatever was pressed last.
    @Test func thePensPointsAreUndoneAndPickedTogether() async throws {
        let rig = try await Rig()
        defer { rig.close() }
        let (harness, card) = try await opened(rig)
        let mask = try #require(rig.graphs.maskDesign?.maskID)
        func points() -> Int {
            rig.clip?.effects.maskParts(of: mask).first?.control(.path)?.freePath(at: .zero).vertices.count ?? 0
        }
        rig.canvas.pick(.pen)
        try await harness.settle(200)
        let viewer = uncovered(card), c = CGPoint(x: viewer.midX, y: viewer.midY)
        let corners = [(-40, -40), (40, -37), (40, 40), (-40, 40)].map { CGPoint(x: c.x + CGFloat($0.0), y: c.y + CGFloat($0.1)) }
        for corner in corners {
            // A mask's points line up with nothing: the second is let go
            // three points below the first.
            harness.mouse(.leftMouseDown, at: corner)
            try await harness.settle(30)
            #expect(rig.canvas.snapMarks.isEmpty)
            harness.mouse(.leftMouseUp, at: corner)
            try await harness.settle(150)
        }
        #expect(points() == 4)
        harness.key(code: 6, characters: "z", flags: .command)
        try await harness.settle(150)
        #expect(points() == 3)
        harness.key(code: 6, characters: "z", flags: [.command, .shift])
        try await harness.settle(150)
        #expect(points() == 4)
        try await harness.click(at: corners[0])
        try await harness.settle(200)
        let part = try #require(rig.clip?.effects.maskParts(of: mask).first)
        harness.mouse(.mouseMoved, at: c)
        try await harness.settle(100)
        harness.key(code: 0, characters: "a", flags: .command)
        try await harness.settle(100)
        #expect(rig.canvas.pickedPoints(of: part.id, count: 4).count == 4)

        // Worked on in the card since, with keyframes there to pick too.
        rig.graphs.onEdit { $0.redrawShape(of: part.id, at: .zero, ofClip: rig.fixture.clipID, in: rig.fixture.timelineID) }
        rig.canvas.pickPoints([], of: part.id, count: 4)
        try await harness.settle(200)
        try await harness.click(at: CGPoint(x: card.frame.midX, y: card.frame.maxY - 12))
        harness.mouse(.mouseMoved, at: CGPoint(x: c.x + 3, y: c.y + 3))
        try await harness.settle(100)
        harness.key(code: 0, characters: "a", flags: .command)
        try await harness.settle(100)
        #expect(rig.canvas.pickedPoints(of: part.id, count: 4).count == 4)
    }

    /// The second picture of the strip, under the card's grip, its bar and
    /// the clip's time.
    @Test func aClickOnTheStripGoesToThatDrawing() async throws {
        let rig = try await Rig()
        defer { rig.close() }
        let (harness, card) = try await opened(rig)
        let drawings = try #require(rig.graphs.maskDesign?.drawings)
        try await waitUntil("the drawings to be found") { drawings.isDone }
        #expect(drawings.all.count == 3)
        #expect(drawings.current == .zero)
        try await harness.settle(200)
        let tile = MaskDrawingStrip.tileSize(of: CGSize(width: InkFigure.width, height: InkFigure.height)).width
        let x = card.frame.minX + Design.Space.step + tile + Design.Space.tight + tile / 2
        try await harness.click(at: CGPoint(x: x, y: card.frame.minY + DraftCard.gripHeight + 39 + MaskDrawingStrip.height / 2))
        try await waitUntil("the playhead to go there") { drawings.current == CMTime(value: 3, timescale: 24) }
    }

    /// A click on the timeline, dimmed beside the card, changes nothing.
    @Test func theRestOfTheEditorIsLeftAlone() async throws {
        let rig = try await Rig()
        defer { rig.close() }
        let (harness, card) = try await opened(rig)
        let before = rig.state.value, selection = rig.selection
        // Left of the viewer or, with no browser shown, in the header.
        let point = card.liveFrame.minX > 40 ? CGPoint(x: card.liveFrame.minX / 2, y: card.liveFrame.midY) : CGPoint(x: 60, y: 12)
        try await harness.click(at: point)
        #expect(rig.state.value == before)
        #expect(rig.selection == selection)
        #expect(rig.graphs.designerCard === card)
    }

    @Test func commandReturnKeepsAndCommandPeriodPutsBack() async throws {
        for keeps in [true, false] {
            let rig = try await Rig()
            defer { rig.close() }
            let (harness, _) = try await opened(rig)
            let mask = try #require(rig.graphs.maskDesign?.maskID)
            if keeps { rig.graphs.onEdit { $0.addMaskPart(.pathMask, to: mask, ofClip: rig.fixture.clipID, in: rig.fixture.timelineID) } }
            try await harness.settle(200)
            harness.key(code: keeps ? 36 : 47, characters: keeps ? "\r" : ".", flags: .command)
            try await waitUntil("the card to close") { rig.graphs.designerCard == nil }
            #expect((rig.clip?.effect(id: mask) != nil) == keeps)
        }
    }
}
}
