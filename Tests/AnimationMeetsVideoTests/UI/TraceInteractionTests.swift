import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// Trace in the viewer with real events (see `EventHarness`; run with
/// `UI_EVENTS=1`), over a movie of a drawn figure
/// (docs/mask-designer.md, "Tracing an outline").
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct TraceInteractionTests {
    fileprivate static let well = CGSize(width: 1032, height: 612)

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
            let harness = EventHarness(view, size: TraceInteractionTests.well)
            backingScale = Double(harness.window.backingScaleFactor)
            return harness
        }

        /// Where a place in the figure's picture is in the well.
        func view(_ point: CGPoint) -> CGPoint {
            framing.mapping(
                frameSize: CGSize(width: InkFigure.width, height: InkFigure.height), wellSize: TraceInteractionTests.well, backingScale: backingScale
            ).toView(point)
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
        }
    }

    private func drag(_ points: [CGPoint], _ rig: Rig, _ harness: EventHarness) async throws {
        harness.mouse(.leftMouseDown, at: rig.view(points[0]))
        try await harness.settle()
        for point in points.dropFirst() {
            harness.mouse(.leftMouseDragged, at: rig.view(point))
            try await harness.settle(8)
        }
        harness.mouse(.leftMouseUp, at: rig.view(points[points.count - 1]))
        try await harness.settle()
        await rig.canvas.trace.settle()
        try await harness.settle(100)
    }

    private var truth: SubjectMatte { InkFigure.matte(InkFigure.outline(center: InkFixture.centers[0])).grown(by: 1) }
    private var round: [CGPoint] { InkFigure.drag(InkFigure.outline(center: InkFixture.centers[0]), off: 5) }

    private func withReach(_ body: () async throws -> Void) async rethrows {
        let key = Preferences.traceReach, kept = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(14.0, forKey: key)
        defer { UserDefaults.standard.set(kept, forKey: key) }
        try await body()
    }

    @Test func aDragRoundTheFigureMasksItInOneUndoStep() async throws {
        try await withReach {
            let rig = try await Rig()
            defer { rig.fixture.cleanUp() }
            let harness = rig.harness()
            try await harness.settle(200)
            try await drag(round + [round[0]], rig, harness)
            let covered = try #require(rig.covered())
            #expect(covered.overlap(with: truth) > 0.97)
            #expect(rig.effects.selectedEffectID != nil)
            rig.undoManager.undo()
            try await harness.settle(150)
            #expect(rig.control == nil)
        }
    }

    @Test func aDragPartwayWaitsForReturn() async throws {
        try await withReach {
            let rig = try await Rig()
            defer { rig.fixture.cleanUp() }
            let harness = rig.harness()
            try await harness.settle(200)
            try await drag(Array(round.prefix(32)), rig, harness)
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

    @Test func escapeLetsTheOutlineGoThenPutsTheArrowBack() async throws {
        try await withReach {
            let rig = try await Rig()
            defer { rig.fixture.cleanUp() }
            let harness = rig.harness()
            try await harness.settle(200)
            try await drag(Array(round.prefix(30)), rig, harness)
            #expect(rig.canvas.trace.proposal != nil)
            harness.escape()
            try await harness.settle(100)
            #expect(rig.canvas.trace.proposal == nil)
            #expect(rig.canvas.tool == .trace)
            harness.escape()
            try await harness.settle(100)
            #expect(rig.canvas.tool == .arrow)
            #expect(rig.control == nil)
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
            try await drag(round + [round[0]], rig, harness)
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
