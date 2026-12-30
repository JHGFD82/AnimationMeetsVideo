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

    /// Whether a render bar with nothing rendered yet is drawn in the card
    /// over `window`: a stretch of its color, long and unbroken.
    private static func showsRenderBar(in window: NSWindow) -> Bool {
        guard let card = DraftCard.shown(over: window), let view = window.contentView, !card.frame.isNull,
              let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return false }
        view.cacheDisplay(in: view.bounds, to: picture)
        // Read as bytes: asking for each pixel's color takes seconds.
        guard let bytes = picture.bitmapData, picture.bitsPerSample == 8, !picture.isPlanar,
              let wanted = NSColor(Design.statusPending).usingColorSpace(picture.colorSpace)
        else { return false }
        let first = picture.bitmapFormat.contains(.alphaFirst) ? 1 : 0, step = picture.bitsPerPixel / 8
        let color = [wanted.redComponent, wanted.greenComponent, wanted.blueComponent].map { Int(($0 * 255).rounded()) }
        let scale = CGFloat(picture.pixelsWide) / view.bounds.width
        let area = card.frame.applying(CGAffineTransform(scaleX: scale, y: scale))
            .intersection(CGRect(x: 0, y: 0, width: picture.pixelsWide, height: picture.pixelsHigh))
        // The bar is 3 points high, so no row of it is missed.
        for y in stride(from: Int(area.minY), to: Int(area.maxY), by: 2) {
            var run = 0
            for x in stride(from: Int(area.minX), to: Int(area.maxX), by: 4) {
                let pixel = bytes + y * picture.bytesPerRow + x * step + first
                let off = abs(Int(pixel[0]) - color[0]) + abs(Int(pixel[1]) - color[1]) + abs(Int(pixel[2]) - color[2])
                run = off < 20 ? run + 4 : 0
                if CGFloat(run) > 40 * scale { return true }
            }
        }
        return false
    }

    /// ⌘Z in the Motion Designer undoes a loop region set in it, and the
    /// editor's does once it has closed.
    @Test func theLoopRegionIsUndoneInTheMotionDesigner() async throws {
        let state = ProjectState(.empty)
        let history = ProjectHistory(project: state.value)
        history.current = { state.value }
        history.restore = { state.value = $0 }
        let menu = Menu()
        let harness = EventHarness(Host(state: state, history: history, menu: menu), size: CGSize(width: 1300, height: 900))
        try await harness.settle(400)
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.solid, to: main)
        let id = try #require(added).clipID
        state.value = project
        try await harness.settle(800)
        try #require(menu.actions).openMotion([id])
        try await waitUntil("the Motion Designer") { DraftCard.shown(over: harness.window) != nil }
        try await harness.settle(300)

        func region() -> LoopRegion? { state.loopRegions.region(of: main) }
        // C: a region over the clip.
        harness.key(code: 8, characters: "c")
        try await waitUntil("the region") { region() != nil }
        let set = region()
        harness.key(code: 6, characters: "z", flags: .command)
        try await waitUntil("the region to be undone") { region() == nil }
        harness.key(code: 6, characters: "z", flags: [.command, .shift])
        try await waitUntil("the region to be done again") { region() != nil }
        #expect(region() == set && DraftCard.shown(over: harness.window) != nil)

        harness.key(code: 47, characters: ".", flags: .command)
        try await waitUntil("the designer to close") { DraftCard.shown(over: harness.window) == nil }
        // The editor's own, which it gives its history.
        let undo = try #require(history.undoManager)
        try await waitUntil("the editor's step") { undo.undoActionName == "Set Loop Region" }
        #expect(region() == set)
        undo.undo()
        #expect(region() == nil)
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
            // The clip is still to be rendered, with nowhere to put the
            // render, and says so in the designer as on the timeline.
            try await waitUntil("the render bar in the \(name)") { Self.showsRenderBar(in: harness.window) }
            harness.keepPicture("render-bar-\(name)")
            // It rests while one is open.
            #expect(menu.actions == nil)
            harness.key(code: 47, characters: ".", flags: .command)
            try await harness.settle(500)
            #expect(DraftCard.shown(over: harness.window) == nil, "\(name) didn't close")
        }
    }
}
}
