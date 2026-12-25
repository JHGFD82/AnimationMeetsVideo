import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// The Design menu's actions as the whole editor publishes them (run with
/// `UI_EVENTS=1`), in a project set after the window has appeared with an
/// empty one, as at launch (see `MaskDesignerMenuTests`). The menu itself is
/// the app's, which a test hasn't got: this reads what it would.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct DesignMenuTests {
    @MainActor
    private final class Menu {
        var actions: DesignActions?
    }

    private struct Host: View {
        @Bindable var state: ProjectState
        let history: ProjectHistory
        let menu: Menu
        @State private var analysis = AssetAnalysis()
        @State private var replacement = MediaReplacementController()
        @State private var memory = TimelineViewMemory()
        @FocusedValue(\.designActions) private var actions

        var body: some View {
            EditorView(
                project: $state.value, history: history, analysis: analysis, replacement: replacement, packageURL: nil, viewMemory: memory
            )
            .equatable()
            .environment(state)
            .onChange(of: actions, initial: true) { _, actions in menu.actions = actions }
        }
    }

    @Test func eachDesignerOpensOnTheClipSelected() async throws {
        let state = ProjectState(.empty)
        let history = ProjectHistory(project: state.value)
        let undo = UndoManager()
        history.undoManager = undo
        history.current = { state.value }
        history.restore = { state.value = $0 }
        let menu = Menu()
        let harness = EventHarness(Host(state: state, history: history, menu: menu), size: CGSize(width: 1300, height: 900))
        try await harness.settle(400)

        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.text, to: main)
        let id = try #require(added).clipID
        project.editClip(id, in: main) {
            $0.effects += [Effect(kind: .rectangle), Effect(kind: .waveform)]
            $0.transitionIn = ClipTransition(kind: .iris, duration: ClipTransition.defaultDuration)
        }
        state.value = project
        try await harness.settle(800)
        #expect(menu.actions?.targets == DesignTargets(timelineID: main))

        // ⌘A in the timeline selects its one clip.
        harness.key(code: 0, characters: "a", flags: .command)
        try await harness.settle(400)
        let targets = try #require(menu.actions?.targets)
        #expect(targets.motion == [id] && targets.mask == id && targets.keyframes?.clipID == id)

        let opens: [(String, (DesignActions) -> Void)] = [
            ("Motion Designer", { $0.openMotion($0.targets.motion) }),
            ("Keyframe Designer", { actions in actions.targets.keyframes.map { actions.openKeyframes($0) } }),
            ("Mask Designer", { actions in actions.targets.mask.map { actions.openMask($0) } }),
            ("Text Designer", { actions in actions.targets.effects[.text].map { actions.openEffect(.text, $0) } }),
            ("Shape Designer", { actions in actions.targets.effects[.shape].map { actions.openEffect(.shape, $0) } }),
            ("Waveform Designer", { actions in actions.targets.effects[.waveform].map { actions.openEffect(.waveform, $0) } }),
            ("Color Designer", { actions in actions.targets.effects[.color].map { actions.openEffect(.color, $0) } }),
            ("Transition Designer", { actions in actions.targets.transition.map { actions.openTransition($0) } }),
        ]
        for (name, open) in opens {
            open(try #require(menu.actions, "no actions to open \(name)"))
            try await harness.settle(500)
            #expect(DraftCard.shown(over: harness.window)?.title.hasPrefix(name) == true, "\(name) didn't open")
            // It rests while one is open.
            #expect(menu.actions == nil)
            harness.key(code: 47, characters: ".", flags: .command)
            try await harness.settle(500)
            #expect(DraftCard.shown(over: harness.window) == nil, "\(name) didn't close")
        }
    }
}
}
