import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// The whole editor with real events, and what is on its motion stage, for
/// checking that a move starts where the app has it: one that finds no clip
/// or no picture shows nothing and says nothing. Only for suites inside
/// `EventSuites`.
@MainActor
final class MovingEditor {
    let events: EventHarness
    let state: ProjectState
    let stage: MotionStage

    private struct Host: View {
        @Bindable var state: ProjectState
        let history: ProjectHistory
        let analysis = AssetAnalysis()
        let replacement = MediaReplacementController()
        let memory: TimelineViewMemory

        var body: some View {
            EditorView(
                project: $state.value, history: history, analysis: analysis, replacement: replacement,
                packageURL: nil, viewMemory: memory
            )
            .equatable()
            .environment(state)
        }
    }

    /// Opens on `project`, set after the window shows, as at launch.
    /// `hearsScrolledTaps` is for clicks on the timeline; the browser's
    /// strips, which are AppKit's, hear theirs only without it. The
    /// playhead is at `playhead`, as where the project was left.
    init(
        _ project: EditingProject, playhead: CMTime = .zero, hearsScrolledTaps: Bool = true, size: CGSize = CGSize(width: 1300, height: 900)
    ) async throws {
        let state = ProjectState(.empty)
        let history = ProjectHistory(project: state.value)
        history.current = { state.value }
        history.restore = { state.value = $0 }
        self.state = state
        let memory = TimelineViewMemory()
        memory.update(project.rootTimelineID) { $0.time = playhead }
        let events = EventHarness(Host(state: state, history: history, memory: memory), size: size)
        self.events = events
        try await events.settle(400)
        state.value = project
        try await events.settle(800)
        if hearsScrolledTaps { events.hearScrolledTaps() }
        // Whatever this Mac has set: CI's have Reduce Motion on.
        let found = MovingEditor.views(StageView.self, in: events.window).first?.stage
        let stage = try #require(found, "the editor has no stage")
        self.stage = stage
        stage.allowsMoves = { true }
        stage.longest = 3_600
    }

    /// Every view of a kind in the window, outermost first.
    func views<Kind: NSView>(_ kind: Kind.Type) -> [Kind] { MovingEditor.views(kind, in: events.window) }

    private static func views<Kind: NSView>(_ kind: Kind.Type, in window: NSWindow) -> [Kind] {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        return (window.contentView.map(all) ?? []).compactMap { $0 as? Kind }
    }

    /// `view`, in the coordinates events are given in.
    func place(of view: NSView) -> CGRect {
        let rect = view.convert(view.visibleRect.intersection(view.bounds), to: nil)
        return CGRect(x: rect.minX, y: events.window.frame.height - rect.maxY, width: rect.width, height: rect.height)
    }

    /// The layers of the moves on the stage now.
    var moves: [CALayer] { views(StageView.self).flatMap { $0.layer?.sublayers ?? [] } }

    /// Waits for a move with a layer that is `expected`, then for the stage
    /// to be empty.
    func seesMove(_ what: String, _ expected: (CALayer) -> Bool) async throws {
        try await waitUntil("\(what) to start; \(events.delivered)", limit: .seconds(20)) {
            moves.contains { ($0.sublayers ?? []).contains(where: expected) }
        }
        try await waitUntil("\(what) to end") { moves.isEmpty }
    }
}
