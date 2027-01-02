import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// Trace in the viewer with real events (see `EventHarness`; run with
/// `UI_EVENTS=1`), over a movie of a drawn figure
/// (docs/mask-designer.md, "Tracing an outline"): clicks, and the pointer
/// moving between them, in the viewer and past its edge.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct TraceInteractionTests {
    fileprivate static let well = CGSize(width: 1032, height: 612)
    /// Round the viewer in the window, for the pointer to leave it.
    fileprivate static let margin = 60.0

    @MainActor
    final class Rig {
        let state: ProjectState
        let history: ProjectHistory
        let undoManager = UndoManager()
        let fixture: InkFixture
        let playback = PlaybackModel()
        let playhead = PlayheadState()
        let effects = EffectsPanelState()
        let canvas = ViewerCanvasState()
        let framing = ViewerFraming()
        var selection: TimelineSelection?

        init(_ tool: ViewerTool = .trace) async throws {
            fixture = try await InkFixture()
            state = ProjectState(fixture.project)
            history = ProjectHistory(project: fixture.project)
            history.undoManager = undoManager
            history.current = { [unowned state] in state.value }
            history.restore = { [unowned state] in state.value = $0 }
            selection = fixture.selection
            ClickKeys.install()
            canvas.tool = tool
            canvas.select = { [unowned self] in selection = $0 }
        }

        var view: some View { Host(rig: self).environment(state).environment(\.projectHistory, history) }

        var backingScale = 2.0

        func harness() -> EventHarness {
            let well = TraceInteractionTests.well, margin = TraceInteractionTests.margin
            let harness = EventHarness(view, size: CGSize(width: well.width + 2 * margin, height: well.height + 2 * margin))
            backingScale = Double(harness.window.backingScaleFactor)
            return harness
        }

        /// Where a place in the figure's picture is in the window.
        func view(_ point: CGPoint) -> CGPoint {
            let at = framing.mapping(
                frameSize: CGSize(width: InkFigure.width, height: InkFigure.height), wellSize: TraceInteractionTests.well, backingScale: backingScale
            ).toView(point)
            return CGPoint(x: at.x + TraceInteractionTests.margin, y: at.y + TraceInteractionTests.margin)
        }

        var control: EffectControl? {
            state.value.clipAndLayer(fixture.clipID, in: fixture.timelineID)?.clip.effects.first { $0.kind == .pathMask }?.control(.path)
        }

        /// What the mask covers at `time`, in the picture.
        func covered(at time: CMTime = .zero) -> SubjectMatte? {
            control.map { control in
                let middle = CGVector(dx: InkFigure.width / 2, dy: InkFigure.height / 2)
                return InkFigure.matte(TraceTool.moved(control.freePath(at: time), by: middle))
            }
        }
    }

    fileprivate struct Host: View {
        let rig: Rig

        var body: some View {
            let project = rig.state.value
            ViewerCanvas(
                framing: rig.framing, frameSize: CGSize(width: InkFigure.width, height: InkFigure.height), playback: rig.playback,
                handles: ViewerHandlesSource(
                    project: Binding(get: { project }, set: { value in
                        rig.state.value = value
                        rig.history.projectDidChange(rig.state.value)
                    }),
                    timelineID: rig.fixture.timelineID, selection: rig.selection, effectsState: rig.effects, playhead: rig.playhead,
                    state: rig.canvas
                ),
                onPlay: { true }
            )
            .frame(width: TraceInteractionTests.well.width, height: TraceInteractionTests.well.height)
            .padding(TraceInteractionTests.margin)
        }
    }

    /// A click beside a line puts its point where it is clicked, not on the
    /// line within reach; one all but on the line goes onto it.
    @Test func aClickStaysWhereItIsMade() async throws {
        let rig = try await Rig(), harness = rig.harness(), trace = rig.canvas.trace
        try await harness.settle(400)
        // The figure's right side, and 12 pixels in from it: well within
        // the reach.
        let on = InkFigure.outline(center: InkFixture.centers[0])[0], beside = CGPoint(x: on.x - 12, y: on.y)
        try await click(beside, rig, harness)
        let point = try #require(trace.clicking?.points.first)
        #expect(TraceTool.distance(CGPoint(x: point.x + 0.5, y: point.y + 0.5), beside) < 1.5, "\(point) for \(beside)")
        trace.cancelClicking()
        // Four points on screen are under three pixels here.
        try await click(CGPoint(x: on.x - 3, y: on.y), rig, harness)
        let snapped = try #require(trace.clicking?.points.first)
        // Onto the line's near side, half its width from its middle.
        #expect(snapped.x > (on.x - 3).rounded(.down) && abs(snapped.x + 0.5 - on.x) < 2, "\(snapped) for \(on)")
    }

    /// Show Lines Found colors what counts as a line, over the picture,
    /// and follows the sensitivity.
    @Test func theLinesFoundAreShown() async throws {
        let key = Preferences.traceSensitivity, kept = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(kept, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        let rig = try await Rig(), harness = rig.harness(), trace = rig.canvas.trace
        try await harness.settle(300)
        #expect(trace.shownLines == nil)
        trace.showsLines = true
        try await waitUntil("the lines") { trace.shownLines != nil }
        let first = try #require(trace.shownLines?.image)
        #expect(first.width == InkFigure.width)
        if SnapshotSupport.isEnabled, let content = harness.window.contentView {
            try await harness.settle(200)
            try SnapshotSupport.capture(content, "trace-lines")
        }
        UserDefaults.standard.set(1.0, forKey: key)
        try await waitUntil("the fainter lines") { trace.shownLines.map { $0.image !== first } ?? false }
        trace.showsLines = false
        try await waitUntil("no lines") { trace.shownLines == nil }
    }

    /// The pointer moved, with no button down, to each of `points`.
    private func move(_ points: some Sequence<CGPoint>, _ rig: Rig, _ harness: EventHarness) async throws {
        for point in points {
            harness.mouse(.mouseMoved, at: rig.view(point))
            try await harness.settle(8)
        }
    }

    private func click(_ point: CGPoint, _ rig: Rig, _ harness: EventHarness) async throws {
        try await harness.click(at: rig.view(point))
        await rig.canvas.trace.settle()
        try await harness.settle(60)
    }

    /// Clicks round `points`, a loop: at the first, moving on with a click
    /// at every `every`th, and on the first again to close.
    private func clickRound(_ points: [CGPoint], every: Int = 25, _ rig: Rig, _ harness: EventHarness) async throws {
        try await click(points[0], rig, harness)
        for (index, point) in points.enumerated().dropFirst() {
            try await move([point], rig, harness)
            if index % every == 0 { try await click(point, rig, harness) }
        }
        try await move([points[0]], rig, harness)
        try await click(points[0], rig, harness)
        try await harness.settle(100)
    }

    /// ⌘Z, or ⇧⌘Z.
    private func undo(_ harness: EventHarness, redoing: Bool = false) async throws {
        harness.key(code: 6, characters: "z", flags: redoing ? [.command, .shift] : .command)
        try await harness.settle(150)
    }

    /// The project's undo, past the trace's in the window's chain, where the
    /// editor's window has it.
    private final class ProjectUndo: NSResponder {
        var manager: UndoManager?
        @objc func undo(_ sender: Any?) { manager?.undo() }
        @objc func redo(_ sender: Any?) { manager?.redo() }
    }

    private func undoing(_ rig: Rig, _ harness: EventHarness) throws -> ProjectUndo {
        let undoing = ProjectUndo()
        undoing.manager = rig.undoManager
        undoing.insert(after: try #require(TraceUndoResponder.inChain(of: harness.window)), in: try #require(harness.window.contentView))
        return undoing
    }

    /// Undo from the Edit menu, which goes along the chain to what takes it.
    private func undoFromMenu(_ harness: EventHarness) async throws {
        #expect(harness.window.contentView?.tryToPerform(#selector(TraceUndoResponder.undo(_:)), with: nil) == true)
        try await harness.settle(150)
    }

    private var truth: SubjectMatte { InkFigure.matte(InkFigure.outline(center: InkFixture.centers[0])).grown(by: 1) }
    private var round: [CGPoint] { InkFigure.drag(InkFigure.outline(center: InkFixture.centers[0]), off: 5) }

    private func withReach(_ body: () async throws -> Void) async rethrows {
        let key = Preferences.traceReach, kept = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(14.0, forKey: key)
        defer { UserDefaults.standard.set(kept, forKey: key) }
        try await body()
    }

    @Test func clicksRoundTheFigureMaskItInOneUndoStep() async throws {
        try await withReach {
            let rig = try await Rig()
            defer { rig.fixture.cleanUp() }
            let harness = rig.harness()
            try await harness.settle(200)
            try await clickRound(round, rig, harness)
            let covered = try #require(rig.covered())
            #expect(covered.overlap(with: truth) > 0.97)
            #expect(rig.effects.selectedEffectID != nil)
            #expect(rig.canvas.trace.clicking == nil)
            rig.undoManager.undo()
            try await harness.settle(150)
            #expect(rig.control == nil)
        }
    }

    /// A double-click closes the outline straight back to its start.
    @Test func aDoubleClickClosesStraight() async throws {
        try await withReach {
            let rig = try await Rig()
            defer { rig.fixture.cleanUp() }
            let harness = rig.harness()
            try await harness.settle(200)
            let most = Array(round.prefix(round.count * 9 / 10))
            try await click(most[0], rig, harness)
            try await move(most.dropFirst(), rig, harness)
            try await harness.doubleClick(at: rig.view(most[most.count - 1]))
            await rig.canvas.trace.settle()
            try await harness.settle(100)
            let covered = try #require(rig.covered())
            #expect(covered.overlap(with: truth) > 0.9)
        }
    }

    @Test func returnFindsTheRestThenTakesIt() async throws {
        try await withReach {
            let rig = try await Rig()
            defer { rig.fixture.cleanUp() }
            let harness = rig.harness()
            try await harness.settle(200)
            let part = Array(round.prefix(40))
            try await click(part[0], rig, harness)
            try await move(part.dropFirst(), rig, harness)
            try await click(part[part.count - 1], rig, harness)
            harness.key(code: 36, characters: "\r")
            try await harness.settle()
            await rig.canvas.trace.settle()
            try await harness.settle(100)
            #expect(rig.control == nil)
            #expect(rig.canvas.trace.proposal?.rest.isEmpty == false)
            harness.key(code: 36, characters: "\r")
            try await harness.settle()
            await rig.canvas.trace.settle()
            try await harness.settle(100)
            let covered = try #require(rig.covered())
            #expect(covered.overlap(with: truth) > 0.95)
            #expect(rig.canvas.trace.proposal == nil)
        }
    }

    /// A correction of the outline shown goes on past clicks near it and
    /// ends at a double-click on it.
    @Test func aCorrectionEndsAtADoubleClick() async throws {
        try await withReach {
            let rig = try await Rig()
            defer { rig.fixture.cleanUp() }
            let harness = rig.harness()
            try await harness.settle(200)
            let part = Array(round.prefix(40))
            try await click(part[0], rig, harness)
            try await move(part.dropFirst(), rig, harness)
            try await click(part[part.count - 1], rig, harness)
            harness.key(code: 36, characters: "\r")
            try await harness.settle()
            await rig.canvas.trace.settle()
            try await harness.settle(100)
            let shown = try #require(rig.canvas.trace.proposal)
            let on = shown.outline
            let a = on[on.count / 2], b = on[on.count / 2 + 30], c = on[on.count / 2 + 60]
            try await click(a, rig, harness)
            #expect(rig.canvas.trace.clicking?.corrects == true)
            try await move([b], rig, harness)
            try await click(b, rig, harness)
            // On the outline, but not the end.
            #expect(rig.canvas.trace.clicking?.points.count == 2)
            try await move([c], rig, harness)
            try await harness.doubleClick(at: rig.view(c))
            await rig.canvas.trace.settle()
            try await harness.settle(100)
            #expect(rig.canvas.trace.clicking == nil)
            #expect(rig.canvas.trace.proposal != nil)
            #expect(rig.control == nil)
        }
    }

    /// Scrolled between clicks, the picture goes by under a pointer that
    /// doesn't move, and the line goes on to what is under it now.
    @Test func theLineFollowsAScrolledPicture() async throws {
        try await withReach {
            let rig = try await Rig()
            defer { rig.fixture.cleanUp() }
            let harness = rig.harness()
            try await harness.settle(200)
            let first = round[0], rest = rig.view(round[6])
            try await click(first, rig, harness)
            try await move([round[3], round[6]], rig, harness)
            let before = rig.view(.zero)
            harness.scroll(by: CGVector(dx: -50, dy: 20), at: rest)
            try await harness.settle(150)
            let after = rig.view(.zero)
            #expect(abs(after.x - before.x + 50) <= 1 && abs(after.y - before.y - 20) <= 1)
            let clicking = try #require(rig.canvas.trace.clicking)
            let last = rig.view(try #require(clicking.moved.last)), start = rig.view(try #require(clicking.points.first))
            #expect(TraceTool.distance(last, rest) <= 1.5)
            // The point clicked went with the picture.
            let wanted = rig.view(first)
            #expect(TraceTool.distance(start, wanted) < 12)
        }
    }

    /// Past the viewer's edge, the line follows the pointer along the
    /// frame's edge, as near it as it can be.
    @Test func pastTheViewerTheLineRunsToTheFramesEdge() async throws {
        try await withReach {
            let rig = try await Rig()
            defer { rig.fixture.cleanUp() }
            let harness = rig.harness()
            try await harness.settle(200)
            let top = round.min { $0.y < $1.y }!
            try await click(top, rig, harness)
            // Up out of the picture and the viewer, then along.
            // Above the viewer's well, in the window's margin.
            let above = TraceInteractionTests.margin / 2
            for step in 1...12 {
                harness.mouse(.mouseMoved, at: CGPoint(x: rig.view(top).x, y: rig.view(top).y + (above - rig.view(top).y) * Double(step) / 12))
                try await harness.settle(8)
            }
            for step in 1...10 {
                harness.mouse(.mouseMoved, at: CGPoint(x: rig.view(top).x + Double(step) * 8, y: above))
                try await harness.settle(8)
            }
            try await harness.settle(150)
            await rig.canvas.trace.settle()
            try await harness.settle(60)
            let end = try #require(rig.canvas.trace.live.last)
            #expect(end.y < 1)
            let wanted = rig.view(top).x + 80
            let reached = rig.view(end).x
            #expect(abs(reached - wanted) < 6)
        }
    }

    @Test func escapeLetsTheClicksGoThenPutsTheArrowBack() async throws {
        try await withReach {
            let rig = try await Rig()
            defer { rig.fixture.cleanUp() }
            let harness = rig.harness()
            try await harness.settle(200)
            try await click(round[0], rig, harness)
            try await move(round.prefix(20).dropFirst(), rig, harness)
            try await click(round[19], rig, harness)
            #expect(rig.canvas.trace.clicking?.points.count == 2)
            // Delete takes back the last point.
            harness.key(code: 51, characters: "\u{7f}")
            try await harness.settle(100)
            #expect(rig.canvas.trace.clicking?.points.count == 1)
            harness.escape()
            try await harness.settle(100)
            #expect(rig.canvas.trace.clicking == nil)
            #expect(rig.canvas.tool == .trace)
            harness.escape()
            try await harness.settle(100)
            #expect(rig.canvas.tool == .arrow)
            #expect(rig.control == nil)
        }
    }

    /// ⌘Z takes back one click at a time and ⇧⌘Z puts it back, with nothing
    /// undone in the project, which is reached only once none is left.
    @Test func eachClickIsUndoneOnItsOwn() async throws {
        try await withReach {
            let rig = try await Rig()
            defer { rig.fixture.cleanUp() }
            let harness = rig.harness()
            try await harness.settle(200)
            let undoing = try undoing(rig, harness)
            defer { withExtendedLifetime(undoing) {} }
            for index in [0, 10, 20] {
                try await move([round[index]], rig, harness)
                try await click(round[index], rig, harness)
            }
            let three = try #require(rig.canvas.trace.clicking)
            #expect(three.points.count == 3)
            for left in [2, 1] {
                try await undo(harness)
                #expect(rig.canvas.trace.clicking?.points == Array(three.points.prefix(left)))
                #expect(rig.canvas.trace.clicking?.ways == Array(three.ways.prefix(left - 1)))
            }
            try await undo(harness)
            #expect(rig.canvas.trace.clicking == nil)
            for made in 1...3 {
                try await undo(harness, redoing: true)
                #expect(rig.canvas.trace.clicking?.points == Array(three.points.prefix(made)))
            }
            // A click after an undo goes on from there.
            try await undo(harness)
            try await move([round[15]], rig, harness)
            try await click(round[15], rig, harness)
            #expect(rig.canvas.trace.clicking?.points.count == 3)
            #expect(!rig.canvas.trace.canRedo(at: .zero))
            #expect(rig.control == nil)
            #expect(!rig.undoManager.canUndo)
        }
    }

    /// Undoing the click that closed the outline takes the mask away and
    /// brings the clicks back; redoing it makes the mask again. The Edit
    /// menu finds the same undo as ⌘Z.
    @Test func undoingTheClosingClickBringsTheOutlineBack() async throws {
        try await withReach {
            let rig = try await Rig()
            defer { rig.fixture.cleanUp() }
            let harness = rig.harness()
            try await harness.settle(200)
            let undoing = try undoing(rig, harness)
            defer { withExtendedLifetime(undoing) {} }
            try await clickRound(round, every: 12, rig, harness)
            let covered = try #require(rig.covered())
            #expect(rig.canvas.trace.clicking == nil)

            try await undo(harness)
            #expect(rig.control == nil)
            let back = try #require(rig.canvas.trace.clicking)
            #expect(back.points.count >= 3)
            try await undo(harness, redoing: true)
            #expect(rig.covered() == covered)
            #expect(rig.canvas.trace.clicking == nil)

            // Again, from the menu, then a click further back.
            try await undoFromMenu(harness)
            #expect(rig.control == nil)
            #expect(rig.canvas.trace.clicking == back)
            let item = NSMenuItem(title: "", action: #selector(TraceUndoResponder.undo(_:)), keyEquivalent: "")
            let responder = try #require(TraceUndoResponder.inChain(of: harness.window))
            #expect(responder.validateMenuItem(item))
            #expect(item.title == "Undo Trace Click")
            try await undoFromMenu(harness)
            #expect(rig.canvas.trace.clicking?.points.count == back.points.count - 1)

            // Gone round and closed again from there.
            let from = (back.points.count - 2) * 12
            try await move(round[(from + 1)...], rig, harness)
            try await click(round[0], rig, harness)
            try await harness.settle(100)
            #expect(rig.control != nil)
        }
    }

    /// An edit after the outline is undone by itself, and the clicks don't
    /// come back with it.
    @Test func anEditAfterTheOutlineIsUndoneAlone() async throws {
        try await withReach {
            let rig = try await Rig()
            defer { rig.fixture.cleanUp() }
            let harness = rig.harness()
            try await harness.settle(200)
            let undoing = try undoing(rig, harness)
            defer { withExtendedLifetime(undoing) {} }
            try await clickRound(round, rig, harness)
            let covered = rig.covered()
            rig.state.value.name = "Renamed"
            rig.history.nameNextStep("Rename")
            rig.history.projectDidChange(rig.state.value)
            try await harness.settle(100)
            // As the Edit menu does, which ⌘Z reaches when nothing takes it.
            try await undoFromMenu(harness)
            #expect(rig.state.value.name != "Renamed")
            #expect(rig.covered() == covered)
            #expect(rig.canvas.trace.clicking == nil)
        }
    }

    /// Next Drawing moves the playhead to it and shows what it found;
    /// Return keeps it there, and the first drawing's stays.
    @Test func theNextDrawingIsProposedAndKept() async throws {
        try await withReach {
            let rig = try await Rig()
            defer { rig.fixture.cleanUp() }
            let harness = rig.harness()
            try await harness.settle(200)
            try await clickRound(round, rig, harness)
            let first = try #require(rig.covered())
            rig.canvas.trace.request = .next
            try await harness.settle(100)
            await rig.canvas.trace.settle()
            try await harness.settle(150)
            let there = CMTime(value: 3, timescale: 24)
            #expect(rig.playhead.time == there)
            #expect(rig.canvas.trace.proposal?.isSure == true)
            harness.key(code: 36, characters: "\r")
            try await harness.settle()
            await rig.canvas.trace.settle()
            try await harness.settle(100)
            #expect(rig.control?.number.keyframes.count == 2)
            let second = try #require(rig.covered(at: there))
            let moved = InkFigure.matte(InkFigure.outline(center: InkFixture.centers[1])).grown(by: 1)
            #expect(second.overlap(with: moved) > 0.95)
            #expect(rig.covered(at: CMTime(value: 2, timescale: 24)) == first)
        }
    }
}
}
