import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// The cell's and the Offset's handles over the viewer's picture in the
/// Pattern Designer, dragged and nudged with real events (see
/// `EventHarness`; run with `UI_EVENTS=1`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct PatternCanvasInteractionTests {
    private static let well = CGSize(width: 1032, height: 612)

    /// A pattern open in the designer with nothing selected: a solid of 200
    /// by 100 pixels, larger than which its cell is.
    @MainActor
    private final class Rig {
        let state: ProjectState
        let pattern: UUID
        let design = PatternDesignController()
        let playback = PlaybackModel(), playhead = PlayheadState(), effects = EffectsPanelState()
        let canvas = ViewerCanvasState(), framing = ViewerFraming()
        let frameSize: CGSize

        init(follows: Bool = false) {
            let (project, id) = PatternMeasuringTests.project([[PatternFixture.solid(CGSize(width: 200, height: 100))]]) { setup in
                setup.cell.setNumbers(.cellSize, [300, 200], at: .zero)
                if follows { setup.cell.changeControl(.cellFollowsArt) { $0.choice = OnOff.on.rawValue } }
            }
            pattern = id
            frameSize = project.timelines[0].frameSize
            let state = ProjectState(project), history = ProjectHistory(project: project)
            self.state = state
            history.current = { state.value }
            design.connect(PatternDesignController.Editor(
                project: LiveProject(read: { state.value }, write: { state.value = $0 }), projectState: nil, windowID: nil, history: history,
                shownTimeline: { project.rootTimelineID }, show: { _ in }, stopPlaying: {}
            ))
            design.open(id)
        }

        var now: ResolvedPattern? { state.value.timeline(id: pattern)?.pattern?.resolved(at: .zero) }
        var view: some View { Host(rig: self).environment(state) }

        func place(_ x: Double, _ y: Double) -> CGPoint {
            ViewerMapping(frameSize: frameSize, wellSize: PatternCanvasInteractionTests.well)
                .toView(CGPoint(x: frameSize.width / 2 + x, y: frameSize.height / 2 + y))
        }
    }

    private struct Host: View {
        let rig: Rig

        var body: some View {
            let project = rig.state.value
            ViewerCanvas(
                framing: rig.framing, frameSize: rig.frameSize, playback: rig.playback,
                handles: ViewerHandlesSource(
                    project: Binding(get: { project }, set: { rig.state.value = $0 }), timelineID: rig.pattern, selection: nil,
                    effectsState: rig.effects, playhead: rig.playhead, state: rig.canvas, design: rig.design
                )
            )
        }
    }

    private func withRig(follows: Bool = false, snapping: Bool = false, _ body: (Rig, EventHarness) async throws -> Void) async throws {
        let keys = [Preferences.viewerHandles: true, Preferences.snapping: snapping]
        let remembered = keys.map { ($0.key, UserDefaults.standard.object(forKey: $0.key)) }
        for (key, value) in keys { UserDefaults.standard.set(value, forKey: key) }
        defer { for (key, value) in remembered { UserDefaults.standard.set(value, forKey: key) } }
        let rig = Rig(follows: follows)
        defer { rig.design.done() }
        let harness = EventHarness(rig.view, size: Self.well)
        try await harness.settle(400)
        try await body(rig, harness)
    }

    private func drag(_ harness: EventHarness, from: CGPoint, to: CGPoint) async throws {
        try await harness.press(at: from, dragTo: to)
        harness.mouse(.leftMouseUp, at: to)
        try await harness.settle(300)
    }

    @Test func aCornerASideAndTheInsideAreDragged() async throws {
        try await withRig { rig, harness in
            try await drag(harness, from: rig.place(150, 100), to: rig.place(170, 130))
            let grown = try #require(rig.now)
            #expect(abs(grown.cell.width - 340) <= 2 && abs(grown.cell.height - 260) <= 2)
            try await drag(harness, from: rig.place(-grown.cell.width / 2, 0), to: rig.place(-grown.cell.width / 2 + 40, 0))
            let narrowed = try #require(rig.now)
            #expect(abs(narrowed.cell.width - 260) <= 3 && narrowed.cell.height == grown.cell.height)
            try await drag(harness, from: rig.place(40, 40), to: rig.place(60, 30))
            let moved = try #require(rig.now)
            #expect(abs(moved.center.x - 20) <= 1 && abs(moved.center.y + 10) <= 1 && moved.cell == narrowed.cell)
        }
    }

    /// With snapping on, a side meets the art's edge.
    @Test func aSideSnapsToTheArt() async throws {
        try await withRig(snapping: true) { rig, harness in
            try await drag(harness, from: rig.place(150, 0), to: rig.place(103, 0))
            #expect(rig.now?.cell.width == 200)
        }
    }

    @Test func theArrowsSizeTheCell() async throws {
        try await withRig { rig, harness in
            try await harness.click(at: rig.place(40, 40))
            harness.key(code: 48, characters: "\t")
            try await harness.settle()
            harness.key(code: 124, characters: "\u{F703}")
            try await harness.settle(200)
            #expect(rig.now?.cell.width == 301 && rig.now?.center == .zero)
        }
    }

    /// The tile and the followed cell are measured as the canvas shows them.
    @Test func aCellThatFollowsIsMeasured() async throws {
        try await withRig(follows: true) { rig, harness in
            #expect(rig.design.gauge.followedCell(of: rig.pattern)?.width == 200)
            #expect(rig.design.gauge.tile.count == 1)
            // Its size is the art's: the side stays, and only the Center moves.
            try await drag(harness, from: rig.place(100, 0), to: rig.place(140, 0))
            #expect(rig.now?.cell.width == 300 && rig.now?.center == .zero)
            try await drag(harness, from: rig.place(30, 30), to: rig.place(50, 30))
            #expect(abs((rig.now?.center.x ?? 0) - 20) <= 1)
        }
    }

    @Test func theFinishedPatternHasTheOffsets() async throws {
        try await withRig { rig, harness in
            rig.design.view = .pattern
            try await harness.settle(300)
            try await drag(harness, from: rig.place(40, 40), to: rig.place(70, 30))
            let moved = try #require(rig.now)
            #expect(abs(moved.offset.tx - 30) <= 1 && abs(moved.offset.ty + 10) <= 1 && moved.center == .zero && moved.cell.width == 300)
        }
    }
}
}
