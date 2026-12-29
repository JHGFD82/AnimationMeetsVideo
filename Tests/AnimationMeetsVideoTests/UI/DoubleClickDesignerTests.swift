import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// Double-clicks that open designers, with real events in the whole editor
/// (run with `UI_EVENTS=1`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct DoubleClickDesignerTests {
    private static let size = CGSize(width: 1300, height: 900)

    private struct Host: View {
        @Bindable var state: ProjectState
        let history: ProjectHistory
        let analysis = AssetAnalysis()
        let replacement = MediaReplacementController()
        let memory = TimelineViewMemory()

        var body: some View {
            EditorView(
                project: $state.value, history: history, analysis: analysis, replacement: replacement,
                packageURL: nil, viewMemory: memory
            )
            .equatable()
            .environment(state)
        }
    }

    /// The editor with `project` set after the window shows, as at launch.
    private func editor(_ project: EditingProject) async throws -> EventHarness {
        let state = ProjectState(.empty)
        let history = ProjectHistory(project: state.value)
        history.current = { state.value }
        history.restore = { state.value = $0 }
        let harness = EventHarness(Host(state: state, history: history), size: Self.size)
        try await harness.settle(400)
        state.value = project
        try await harness.settle(800)
        harness.hearScrolledTaps()
        harness.keepPicture("double-click-editor")
        return harness
    }

    /// Double-clicks at `points` in turn until a designer opens; its title.
    private func open(at points: [CGPoint], _ harness: EventHarness) async throws -> String? {
        for point in points {
            try await harness.doubleClick(at: point)
            try await harness.settle(500)
            if let card = DraftCard.shown(over: harness.window) { return card.title }
        }
        return nil
    }

    /// Down the video area, whose one row is some 12 points tall here.
    private var clipPoints: [CGPoint] { stride(from: 740.0, to: 768, by: 5).map { CGPoint(x: 330, y: $0) } }

    @Test(arguments: [(EffectKind.star, "Shape Designer"), (.text, "Text Designer"), (.waveform, "Waveform Designer")])
    func aDrawnClipOpensItsDesigner(_ kind: EffectKind, _ title: String) async throws {
        var project = EditingProject.empty
        project.addShapeLayer(kind, to: project.rootTimelineID)
        let harness = try await editor(project)
        let opened = try await open(at: clipPoints, harness)
        #expect(opened?.hasPrefix(title) == true, "\(opened ?? "nothing opened")")
    }

    @MainActor
    private final class Opened { var names: [String] = [] }

    /// A selected transition took the second click for its curve's points
    /// while those were on the timeline.
    @Test(arguments: [(TransitionKind.crossDissolve, "design"), (.crossfade, "expand")])
    func aTransitionJoiningTwoClipsOpensItsDesigner(_ kind: TransitionKind, _ expected: String) async throws {
        func clip(at start: Int64) -> TimelineClip {
            TimelineClip(
                source: .media(UUID()), startOffset: CMTime(value: start, timescale: 1), trimStart: .zero, trimEnd: CMTime(value: 2, timescale: 1)
            )
        }
        let one = CMTime(value: 1, timescale: 1), opened = Opened()
        let joint = TransitionJoint(
            layerID: UUID(), outgoing: clip(at: 0), incoming: clip(at: 2),
            transition: ClipTransition(kind: kind, duration: CMTime(value: 2, timescale: 1)), lead: one, spareTail: one, spareHead: one
        )
        // From 50 to 150 points across.
        let bridge = JoinedTransitionBridge(
            joint: joint, isSelected: true, pixelsPerSecond: 50, height: 40, onSelect: {}, onEdit: { opened.names.append("expand") },
            onSetKind: { _ in }, onSetCurve: { _ in }, onRemove: {}, onDesign: { opened.names.append("design") },
            previewResize: { _ in nil }, onResize: { _ in }
        )
        let harness = EventHarness(bridge.frame(width: 200, height: 40, alignment: .topLeading), size: CGSize(width: 200, height: 40))
        try await harness.settle(200)
        try await harness.doubleClick(at: CGPoint(x: 100, y: 20))
        try await waitUntil("the transition to open; \(harness.delivered)") { !opened.names.isEmpty }
        #expect(opened.names == [expected])
    }

    /// The transition at the end of a clip, and not the clip.
    @Test func aClipsOwnTransitionOpensItsDesigner() async throws {
        var clip = TimelineClip(source: .media(UUID()), startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 4, timescale: 1))
        clip.transitionOut = ClipTransition(kind: .crossDissolve, duration: CMTime(value: 2, timescale: 1))
        let opened = Opened()
        var handlers = ClipBlockHandlers.inert()
        handlers.effectDesigners = [.color]
        handlers.onDesignEffect = { opened.names.append($0.name) }
        handlers.onDesignTransition = { opened.names.append($0 == .trailing ? "transition" : "another") }
        let block = ClipBlockView(model: .sample(clip, selected: false, tool: .arrow), handlers: LiveClipHandlers(handlers))
        let harness = EventHarness(block, size: CGSize(width: 400, height: 40))
        try await harness.settle(200)
        // The transition is from 100 to 200 points across.
        try await harness.doubleClick(at: CGPoint(x: 150, y: 20))
        try await waitUntil("the transition to open; \(harness.delivered)") { !opened.names.isEmpty }
        #expect(opened.names == ["transition"])
    }

    /// A parameter's name in the effects panel opens it; its value doesn't.
    @Test func aParametersNameOpensTheKeyframeDesigner() async throws {
        let opened = Opened()
        let row = ParameterRow(
            name: "Opacity", components: [100], unit: "%", isAnimated: false, isSelected: false, keyframeTimes: [], playhead: .zero,
            onSelect: {}, onSetComponent: { _, _ in }, onToggleAnimated: {}, onToggleKeyframe: {}, onSeek: { _ in },
            onDesign: { opened.names.append("keyframes") }, menu: { EmptyView() }
        )
        let harness = EventHarness(row.padding(10), size: CGSize(width: 380, height: 44))
        try await harness.settle(200)
        try await harness.doubleClick(at: CGPoint(x: 135, y: 21))
        #expect(opened.names.isEmpty)
        try await harness.settle(Int(NSEvent.doubleClickInterval * 1000) + 100)
        try await harness.doubleClick(at: CGPoint(x: 65, y: 21))
        try await waitUntil("the name to open; \(harness.delivered)") { opened.names == ["keyframes"] }
    }

    /// The same of a parameter's row on the timeline.
    @Test func aTimelineRowsNameOpensTheKeyframeDesigner() async throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: main)
        let clipID = try #require(added).clipID
        project.editClip(clipID, in: main) { $0.effects.append(Effect(kind: .transform)) }
        var rows = TimelineParameterRows()
        rows.show([ParameterRowKey(effectKind: .transform, ordinal: 0, control: .opacity)], on: [clipID])
        let layer = try #require(project.clipAndLayer(clipID, in: main)?.layer)
        let groups = project.parameterRows(on: layer, rows: rows, addsKeyframed: true, selected: [])
        let opened = Opened()
        let headers = ParameterRowHeaders(
            groups: groups, isClosed: { _ in false }, onToggle: { _, _ in },
            state: { _ in
                ParameterRowState(
                    values: [100], actingClipCount: 1, canDesign: true, isAnimated: false, keyframeTimes: [], unit: "%", dragStep: 1,
                    range: nil, componentNames: []
                )
            },
            onSetComponent: { _, _, _ in }, onToggleAnimated: { _ in }, onToggleKeyframe: { _ in }, onRemove: { _ in }, onSeek: { _ in },
            time: .zero, onDesign: { opened.names.append($0.name) }
        )
        let size = CGSize(width: 300, height: 2 * ParameterRowMetrics.rowHeight)
        let harness = EventHarness(headers.frame(width: 300, height: size.height, alignment: .top), size: size)
        try await harness.settle(200)
        try await harness.doubleClick(at: CGPoint(x: 80, y: 1.5 * ParameterRowMetrics.rowHeight))
        try await waitUntil("the row to open; \(harness.delivered)") { !opened.names.isEmpty }
        #expect(opened.names == ["Opacity"])
    }

    /// A shape in the browser on a timeline that isn't shown: its timeline
    /// is shown, then the shape's designer.
    @Test func aShapeInTheBrowserOpensOnItsOwnTimeline() async throws {
        var project = EditingProject.empty
        let other = project.addTimeline(
            name: "Other", frameSize: CGSize(width: 1920, height: 1080), frameRate: 24, colorSpace: .rec709
        )
        project.addShapeLayer(.star, to: other)
        let harness = try await editor(project)
        // On the first tile, and only there: beside it a double-click
        // imports, whose open panel ends the test process.
        let tile = CGPoint(x: 68, y: 164)
        try #require(harness.view(at: tile) is ShapeDragSource.SourceView)
        let opened = try await open(at: [tile], harness)
        #expect(opened?.hasPrefix("Shape Designer") == true, "\(opened ?? "nothing opened")")
    }
}
}
