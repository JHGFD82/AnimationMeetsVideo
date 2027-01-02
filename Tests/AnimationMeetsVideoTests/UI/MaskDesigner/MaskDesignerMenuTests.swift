import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// Mask Designer…, Text, Shape, Waveform, Color and Transition Designer… in a clip's menu, picked from the menu a right click
/// would open, in the whole editor (run with `UI_EVENTS=1`). The project comes
/// after the window has appeared with an empty one, as at launch: what
/// the editor set up on appearing knew only that one, and the item did
/// nothing in any project.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct MaskDesignerMenuTests {
    private struct Host: View {
        @Bindable var state: ProjectState
        let history: ProjectHistory
        let analysis: AssetAnalysis
        let replacement: MediaReplacementController
        let memory: TimelineViewMemory

        var body: some View {
            EditorView(
                project: $state.value, history: history, analysis: analysis, replacement: replacement, packageURL: nil, viewMemory: memory
            )
            .equatable()
            .environment(state)
        }
    }

    /// Picks the item called `title` in the menu a right click at `point`
    /// would open; whether there is one. The menu is asked for, not opened:
    /// closing one posts to the app's event queue, which ends the test
    /// process with status 0 (F2 in docs/code-review-notes.md).
    private func pick(_ title: String, at point: CGPoint, _ harness: EventHarness) -> Bool {
        guard let content = harness.window.contentView else { return false }
        let location = content.convert(CGPoint(x: point.x, y: content.isFlipped ? point.y : content.bounds.height - point.y), to: nil)
        guard let event = NSEvent.mouseEvent(
            with: .rightMouseDown, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: harness.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ) else { return false }
        var view = content.superview.flatMap { content.hitTest($0.convert(location, from: nil)) }
        while let at = view {
            if let menu = at.menu(for: event) {
                menu.delegate?.menuNeedsUpdate?(menu)
                let index = menu.indexOfItem(withTitle: title)
                guard index >= 0 else { return false }
                menu.performActionForItem(at: index)
                return true
            }
            view = at.superview
        }
        return false
    }

    /// Tries down the timeline until a clip's menu opens, again for up to
    /// `patience`, as the timeline may still be building; with none, once.
    private func openFromMenu(
        _ title: String, _ harness: EventHarness, _ size: CGSize, patience: Duration = .seconds(3)
    ) async throws -> Bool {
        let deadline = ContinuousClock.now + patience
        repeat {
            for y in stride(from: size.height - 250, to: size.height - 10, by: 14) {
                for x in [250.0, 330, 420] where pick(title, at: CGPoint(x: x, y: y), harness) {
                    try await harness.settle(500)
                    return true
                }
            }
            try await harness.settle(50)
        } while ContinuousClock.now < deadline
        return false
    }

    @Test func itOpensInAProjectLoadedAfterTheWindowAppeared() async throws {
        let state = ProjectState(.empty)
        let history = ProjectHistory(project: state.value)
        let undo = UndoManager()
        history.undoManager = undo
        history.current = { state.value }
        history.restore = { state.value = $0 }
        let size = CGSize(width: 1300, height: 900)
        let harness = EventHarness(
            Host(state: state, history: history, analysis: AssetAnalysis(), replacement: MediaReplacementController(), memory: TimelineViewMemory()),
            size: size
        )
        try await harness.settle(400)

        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: main)
        let clipID = try #require(added).clipID
        #expect(main != state.value.rootTimelineID)
        state.value = project
        try await harness.settle(800)

        let found = try await openFromMenu("Mask Designer…", harness, size)
        #expect(found, "no clip menu with the item opened")
        let card = DraftCard.shown(over: harness.window)
        #expect(card?.title.hasPrefix("Mask Designer") == true)
        let mask = state.value.clipAndLayer(clipID, in: main)?.clip.effects.last
        #expect(mask?.kind == .combinedMask)
        #expect(state.value.timelines.count == project.timelines.count)
        harness.key(code: 47, characters: ".", flags: .command)
        try await harness.settle(300)
        #expect(DraftCard.shown(over: harness.window) == nil)
        #expect(state.value.clipAndLayer(clipID, in: main)?.clip.effects == project.clipAndLayer(clipID, in: main)?.clip.effects)
    }

    /// The Shape Designer leaves the browser working, with the project's
    /// other shapes: a double-click on one puts a copy in the design.
    @Test func theShapeDesignerTakesShapesFromTheBrowser() async throws {
        let state = ProjectState(.empty)
        let history = ProjectHistory(project: state.value)
        history.current = { state.value }
        history.restore = { state.value = $0 }
        let size = CGSize(width: 1300, height: 900)
        let harness = EventHarness(
            Host(state: state, history: history, analysis: AssetAnalysis(), replacement: MediaReplacementController(), memory: TimelineViewMemory()),
            size: size
        )
        try await harness.settle(400)
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: main)
        let clipID = try #require(added).clipID
        let made = project.addNewPattern(like: main)
        project.addShapeLayer(.star, to: try #require(made))
        state.value = project
        try await harness.settle(800)

        let found = try await openFromMenu("Shape Designer…", harness, size)
        #expect(found, "no clip menu with the item opened")
        let card = try #require(DraftCard.shown(over: harness.window))
        try await waitUntil("the browser to be left working") { !card.assetsFrame.isNull && card.assetsFrame.width > 100 }
        try await harness.settle(400)
        // The first tile, under the title.
        harness.hearScrolledTaps()
        try await harness.doubleClick(at: CGPoint(x: card.assetsFrame.minX + 50, y: card.assetsFrame.minY + 76))
        try await harness.settle(300)
        #expect(state.value.clipAndLayer(clipID, in: main)?.clip.effects.map(\.kind) == [.rectangle, .star])
        #expect(state.value.timelines.count == project.timelines.count)
        #expect(DraftCard.shown(over: harness.window) === card)
        // The copy is one step of the design's own.
        harness.key(code: 6, characters: "z", flags: .command)
        try await harness.settle(300)
        #expect(state.value.clipAndLayer(clipID, in: main)?.clip.effects.map(\.kind) == [.rectangle])
        // With nothing changed, Cancel closes it without asking.
        harness.key(code: 47, characters: ".", flags: .command)
        try await harness.settle(300)
        #expect(DraftCard.shown(over: harness.window) == nil)
    }

    /// The words of a text, in a designer's card or the inspector.
    private static func wordsEditor(in view: NSView?) -> NSTextView? {
        guard let view else { return nil }
        if let words = view as? TextWordsEditor.WordsTextView { return words }
        for child in view.subviews { if let found = wordsEditor(in: child) { return found } }
        return nil
    }

    /// The Text Designer, on the clip clicked: its card, and nothing
    /// changed until something is done in it.
    @Test func theTextDesignerOpensOnTheClipClicked() async throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.text, to: main)
        let clipID = try #require(added).clipID
        let state = ProjectState(project)
        let history = ProjectHistory(project: project)
        history.current = { state.value }
        history.restore = { state.value = $0 }
        let graphs = KeyframeGraphHUDs()
        let size = CGSize(width: 1300, height: 900)
        let harness = EventHarness(
            SurfaceHost(state: state, history: history, graphs: graphs, shown: Shown(timelineID: main), canvas: ViewerCanvasState()), size: size
        )
        try await harness.settle(400)
        let found = try await openFromMenu("Text Designer…", harness, size)
        #expect(found, "no clip menu with the item opened")
        let design = try #require(graphs.effectDesign)
        #expect(design.kind == .text && design.clipID == clipID)
        #expect(DraftCard.shown(over: harness.window)?.title.hasPrefix("Text Designer") == true)
        #expect(state.value.clipAndLayer(clipID, in: main)?.clip.effects == project.clipAndLayer(clipID, in: main)?.clip.effects)
        // It opens on the words, which are typed in it.
        let editor = try #require(Self.wordsEditor(in: harness.window.contentView))
        #expect(editor.string == state.value.clipAndLayer(clipID, in: main)?.clip.effect(id: design.effectID)?.text?.string)
        editor.setSelectedRange(NSRange(location: 0, length: (editor.string as NSString).length))
        editor.insertText("Typed here", replacementRange: editor.selectedRange())
        try await harness.settle(300)
        #expect(state.value.clipAndLayer(clipID, in: main)?.clip.effect(id: design.effectID)?.text?.string == "Typed here")
        // A motion added is what its settings are of, and Cancel takes it
        // away.
        var motion: UUID?
        graphs.onEdit { motion = $0.addTextMotion(.wave, toText: design.effectID, ofClip: clipID, in: main) }
        try await harness.settle(300)
        #expect(motion != nil && state.value.clipAndLayer(clipID, in: main)?.clip.textAnimators(of: design.effectID).map(\.id) == motion.map { [$0] })
        // As its Cancel does once the person agrees to it.
        graphs.discardDesignerChanges()
        try await harness.settle(300)
        #expect(graphs.effectDesign == nil)
        #expect(state.value.clipAndLayer(clipID, in: main)?.clip.effects == project.clipAndLayer(clipID, in: main)?.clip.effects)
    }

    /// New Text and its like in the browser: the clip made and its designer
    /// asked for at once, with nothing drawn between. Cancel leaves the clip.
    @Test func aTextJustMadeOpensInTheTextDesigner() async throws {
        let state = ProjectState(.empty), main = state.value.rootTimelineID
        let history = ProjectHistory(project: state.value)
        history.current = { state.value }
        history.restore = { state.value = $0 }
        let graphs = KeyframeGraphHUDs(), shown = Shown(timelineID: main)
        let harness = EventHarness(
            SurfaceHost(state: state, history: history, graphs: graphs, shown: shown, canvas: ViewerCanvasState()), size: CGSize(width: 1300, height: 900)
        )
        try await harness.settle(400)
        let made = state.value.addShapeLayer(.text, to: main)
        let clipID = try #require(made).clipID
        history.projectDidChange(state.value)
        let clip = try #require(state.value.clipAndLayer(clipID, in: main)?.clip)
        graphs.openEffectDesigner(.text, KeyframeDesignerKey(timelineID: main, clipID: clipID), effect: clip.effects.first?.id)
        try await waitUntil("the designer to open") { graphs.effectDesign != nil }
        try await harness.settle(300)
        #expect(graphs.effectDesign == EffectDesign(kind: .text, clipID: clipID, effectID: clip.effects[0].id))
        #expect(shown.selection?.timelineClipID == clipID)
        graphs.discardDesignerChanges()
        try await harness.settle(300)
        #expect(state.value.clipAndLayer(clipID, in: main)?.clip == clip)
    }

    /// The Shape Designer, on the clip clicked: a shape made in it is one
    /// more in the clip, and Done keeps it as one step.
    @Test func theShapeDesignerOpensOnTheClipClicked() async throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: main)
        let clipID = try #require(added).clipID
        let state = ProjectState(project)
        let history = ProjectHistory(project: project)
        history.current = { state.value }
        history.restore = { state.value = $0 }
        let graphs = KeyframeGraphHUDs(), canvas = ViewerCanvasState()
        let size = CGSize(width: 1300, height: 900)
        let harness = EventHarness(
            SurfaceHost(state: state, history: history, graphs: graphs, shown: Shown(timelineID: main), canvas: canvas), size: size
        )
        try await harness.settle(400)
        let found = try await openFromMenu("Shape Designer…", harness, size)
        #expect(found, "no clip menu with the item opened")
        let design = try #require(graphs.effectDesign)
        #expect(design.kind == .shape && design.clipID == clipID)
        #expect(canvas.shapePicks.items == [design.effectID])
        let cut = Effect(kind: .ellipse)
        graphs.onEdit { _ = $0.editShapes(ofClip: clipID, in: main) { $0.append(cut) } }
        graphs.onEdit { _ = $0.editShapes(ofClip: clipID, in: main) { $0.combineShapes([design.effectID, cut.id], by: .subtract) } }
        try await harness.settle(300)
        #expect(state.value.clipAndLayer(clipID, in: main)?.clip.effects.last?.combining == .subtract)
        graphs.closeDesigner()
        try await harness.settle(300)
        #expect(graphs.effectDesign == nil)
        #expect(state.value.clipAndLayer(clipID, in: main)?.clip.designedShapes.count == 2)
    }

    /// The Waveform Designer, on the clip clicked: a path drawn in it is
    /// what the waveform follows, and Done keeps it as one step.
    @Test func theWaveformDesignerOpensOnTheClipClicked() async throws {
        var fixture = try WaveformFixture()
        let main = fixture.timelineID, clipID = fixture.clipID, waveID = fixture.waveID
        fixture.edit { WaveformGraph.bars.apply(to: &$0) }
        let state = ProjectState(fixture.project)
        let history = ProjectHistory(project: fixture.project)
        history.current = { state.value }
        history.restore = { state.value = $0 }
        let graphs = KeyframeGraphHUDs(), canvas = ViewerCanvasState()
        let size = CGSize(width: 1300, height: 900)
        let harness = EventHarness(
            SurfaceHost(state: state, history: history, graphs: graphs, shown: Shown(timelineID: main), canvas: canvas), size: size
        )
        try await harness.settle(400)
        let found = try await openFromMenu("Waveform Designer…", harness, size)
        #expect(found, "no clip menu with the item opened")
        let design = try #require(graphs.effectDesign)
        #expect(design.kind == .waveform && design.clipID == clipID && design.effectID == waveID)
        graphs.onEdit { _ = $0.editShapes(ofClip: clipID, in: main) { $0.addPathForWaveform(waveID) } }
        try await harness.settle(400)
        let stack = try #require(state.value.clipAndLayer(clipID, in: main)?.clip.effects)
        #expect(stack.map(\.kind) == [.path, .waveform])
        // The pen is picked to draw it.
        #expect(canvas.pen.target?.effectID == stack.first?.id)
        graphs.closeDesigner()
        try await harness.settle(300)
        #expect(graphs.effectDesign == nil)
        #expect(state.value.clipAndLayer(clipID, in: main)?.clip.effects.count == 2)
    }

    /// The Color Designer, on the clip clicked, which has no Color: it adds
    /// one, picked, that goes again when nothing was changed, and stays with
    /// what was.
    @Test func theColorDesignerOpensOnTheClipClicked() async throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.solid, to: main)
        let clipID = try #require(added).clipID
        let state = ProjectState(project)
        let history = ProjectHistory(project: project)
        history.current = { state.value }
        history.restore = { state.value = $0 }
        let graphs = KeyframeGraphHUDs(), canvas = ViewerCanvasState()
        let size = CGSize(width: 1300, height: 900)
        let harness = EventHarness(
            SurfaceHost(state: state, history: history, graphs: graphs, shown: Shown(timelineID: main), canvas: canvas), size: size
        )
        try await harness.settle(400)
        func kinds() -> [EffectKind]? { state.value.clipAndLayer(clipID, in: main)?.clip.effects.map(\.kind) }
        var found = try await openFromMenu("Color Designer…", harness, size)
        #expect(found, "no clip menu with the item opened")
        #expect(kinds() == [.solid, .color])
        #expect(canvas.effects?.selectedEffectID == graphs.effectDesign?.effectID)
        graphs.closeDesigner()
        try await harness.settle(300)
        #expect(kinds() == [.solid])

        // At once: a card closed takes no clicks while it fades.
        found = try await openFromMenu("Color Designer…", harness, size, patience: .zero)
        #expect(found, "it didn't open again")
        let design = try #require(graphs.effectDesign)
        #expect(design.kind == .color && design.clipID == clipID)
        graphs.onEdit { $0.setNumbers([1], of: .exposure, ofEffect: design.effectID, clip: clipID, in: main, at: .zero) }
        try await harness.settle(300)
        graphs.closeDesigner()
        try await harness.settle(300)
        #expect(graphs.effectDesign == nil)
        #expect(kinds() == [.solid, .color])
    }

    /// The Transition Designer, on the clip clicked: another kind picked in
    /// it is one step with Done, and goes with Cancel. Open on one end, it
    /// turns to the other when that is asked for.
    @Test func theTransitionDesignerOpensOnTheClipClicked() async throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.solid, to: main)
        let clipID = try #require(added).clipID
        project.editClip(clipID, in: main) {
            $0.transitionIn = ClipTransition(kind: .crossDissolve, duration: ClipTransition.defaultDuration)
            $0.transitionOut = ClipTransition(kind: .wipe, duration: ClipTransition.defaultDuration)
        }
        let state = ProjectState(project)
        let history = ProjectHistory(project: project)
        history.current = { state.value }
        history.restore = { state.value = $0 }
        let graphs = KeyframeGraphHUDs(), canvas = ViewerCanvasState()
        let size = CGSize(width: 1300, height: 900)
        let harness = EventHarness(
            SurfaceHost(state: state, history: history, graphs: graphs, shown: Shown(timelineID: main), canvas: canvas), size: size
        )
        try await harness.settle(400)
        func kinds() -> [TransitionKind]? { state.value.clipAndLayer(clipID, in: main)?.clip.transitions.map(\.transition.kind) }
        var found = try await openFromMenu("Transition Designer…", harness, size)
        #expect(found, "no clip menu with the item opened")
        let design = try #require(graphs.transitionDesign)
        #expect(design.clipID == clipID)
        #expect(DraftCard.shown(over: harness.window)?.title.hasPrefix("Transition Designer") == true)
        graphs.onEdit { $0.setTransitionKind(.iris, at: design.edge, of: clipID, in: main) }
        try await harness.settle(400)
        #expect(kinds() == (design.edge == .leading ? [.iris, .wipe] : [.crossDissolve, .iris]))
        // An iris opens from somewhere, which the picture has a handle for.
        #expect(canvas.pointHandle?.at() == CGPoint(x: 0.5, y: 0.5))
        graphs.discardDesignerChanges()
        try await harness.settle(300)
        #expect(graphs.transitionDesign == nil && canvas.pointHandle == nil)
        #expect(kinds() == [.crossDissolve, .wipe])

        found = try await openFromMenu("Transition Designer…", harness, size)
        #expect(found, "it didn't open again")
        graphs.openTransitionDesigner(KeyframeDesignerKey(timelineID: main, clipID: clipID), edge: .trailing)
        try await harness.settle(300)
        #expect(graphs.transitionDesign?.edge == .trailing)
        graphs.onEdit { $0.setTransitionKind(.push, at: .trailing, of: clipID, in: main) }
        try await harness.settle(300)
        graphs.closeDesigner()
        try await harness.settle(300)
        #expect(graphs.transitionDesign == nil && kinds() == [.crossDissolve, .push])
    }

    /// In a timeline gone into after the window appeared.
    @Test func itOpensInATimelineGoneIntoLater() async throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        project.addShapeLayer(.rectangle, to: main)
        let nested = project.addTimeline(name: "Verse", frameSize: CGSize(width: 1920, height: 1080), frameRate: 24, colorSpace: .rec709)
        let added = project.addShapeLayer(.ellipse, to: nested)
        let clipID = try #require(added).clipID
        let state = ProjectState(project)
        let history = ProjectHistory(project: project)
        history.current = { state.value }
        history.restore = { state.value = $0 }
        let graphs = KeyframeGraphHUDs()
        let shown = Shown(timelineID: main)
        let size = CGSize(width: 1300, height: 900)
        let canvas = ViewerCanvasState()
        let harness = EventHarness(SurfaceHost(state: state, history: history, graphs: graphs, shown: shown, canvas: canvas), size: size)
        try await harness.settle(400)
        shown.timelineID = nested
        try await harness.settle(500)
        let found = try await openFromMenu("Mask Designer…", harness, size)
        #expect(found, "no clip menu with the item opened")
        #expect(graphs.maskDesign?.clipID == clipID)
        // The external display's canvas draws into the same mask, until the
        // designer closes.
        let mask = try #require(graphs.maskDesign?.maskID)
        #expect(canvas.designing.mask == PenTool.DesignedMask(clipID: clipID, maskID: mask))
        #expect(canvas.designing.design === graphs.maskDesign)
        graphs.closeAll()
        try await harness.settle(300)
        #expect(canvas.designing.mask == nil)
    }

    /// The picture on the external display takes each of the designer's
    /// drawing tools, the first press from the editor's window included.
    @Test(arguments: [ViewerTool.pen, .lasso, .marquee, .trace])
    func itDrawsOnTheExternalDisplay(with tool: ViewerTool) async throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.solid, to: main)
        let clipID = try #require(added).clipID
        let state = ProjectState(project)
        let history = ProjectHistory(project: project)
        history.current = { state.value }
        history.restore = { state.value = $0 }
        let graphs = KeyframeGraphHUDs(), canvas = ViewerCanvasState(), shown = Shown(timelineID: main), playback = PlaybackModel()
        let size = CGSize(width: 1300, height: 900)
        let harness = EventHarness(
            SurfaceHost(state: state, history: history, graphs: graphs, shown: shown, canvas: canvas, playback: playback), size: size
        )
        try await harness.settle(400)
        let display = ExternalDisplayController()
        display.start(
            on: try #require(NSScreen.main), part: CGRect(x: 300, y: 100, width: 960, height: 540),
            project: Binding(get: { state.value }, set: { value in
                state.value = value
                history.projectDidChange(value)
            }), projectState: state,
            primaryTimelineID: Bindable(shown).timelineID, primarySelection: Bindable(shown).selection, sharedPlayback: playback, canvasState: canvas,
            musicUses: MusicUses(), renderer: RenderScheduler(), tapeScrubber: nil, analysis: AssetAnalysis(), history: history,
            undoManager: harness.window.undoManager
        )
        defer { display.stop() }
        let second = EventHarness(window: try #require(display.window))
        harness.window.makeKeyAndOrderFront(nil)
        try await harness.settle(300)
        let found = try await openFromMenu("Mask Designer…", harness, size)
        #expect(found, "no clip menu with the item opened")
        let mask = try #require(graphs.maskDesign?.maskID)
        func parts() -> [Effect] { state.value.clipAndLayer(clipID, in: main)?.clip.effects.everyMaskPart(of: mask) ?? [] }
        canvas.pick(tool)
        try await harness.settle(200)
        // The pointer left for the display from a graph it was skimming.
        playback.skim(to: CMTime(value: 1, timescale: 2))
        #expect(playback.skimTime != nil)
        try await second.settle(100)
        second.mouse(.mouseMoved, at: CGPoint(x: 290, y: 190))
        try await second.settle(100)
        #expect(playback.skimTime == nil)
        if tool == .pen {
            for at in [CGPoint(x: 300, y: 200), CGPoint(x: 600, y: 210), CGPoint(x: 500, y: 400)] { try await second.click(at: at) }
            try await second.settle(200)
            #expect(parts().first?.control(.path)?.freePath(at: .zero).vertices.count == 3)
        } else if tool == .trace {
            var points = 0
            for at in [CGPoint(x: 300, y: 200), CGPoint(x: 600, y: 210), CGPoint(x: 500, y: 400)] {
                second.mouse(.mouseMoved, at: at)
                try await second.click(at: at)
                points += 1
                try await waitUntil("the click to be taken") { canvas.trace.clicking?.points.count == points }
            }
            try await second.click(at: CGPoint(x: 300, y: 200))
            try await waitUntil("the outline to be taken") { !parts().isEmpty }
        } else {
            try await second.press(at: CGPoint(x: 300, y: 150), dragTo: CGPoint(x: 600, y: 180))
            for at in [CGPoint(x: 620, y: 300), CGPoint(x: 450, y: 380), CGPoint(x: 320, y: 300)] {
                second.mouse(.leftMouseDragged, at: at)
                try await second.settle(30)
            }
            second.mouse(.leftMouseUp, at: CGPoint(x: 320, y: 300))
            try await second.settle(300)
        }
        #expect(parts().count == 1)
        guard tool != .trace else { return }
        // Space over the card, or anywhere, doesn't play while it is drawn
        // with the pen.
        if tool == .pen {
            harness.window.makeKeyAndOrderFront(nil)
            harness.mouse(.mouseMoved, at: CGPoint(x: 600, y: 850))
            harness.key(code: 49, characters: " ")
            harness.key(code: 49, characters: " ", type: .keyUp)
            try await harness.settle(200)
            #expect(!playback.isPlaying)
        }
        // Undone there, it is the designer's last step that goes.
        display.window?.makeKeyAndOrderFront(nil)
        let count = parts().first?.control(.path)?.freePath(at: .zero).vertices.count
        second.key(code: 6, characters: "z", flags: .command)
        try await second.settle(200)
        #expect(graphs.maskDesign != nil)
        if tool == .pen {
            #expect(parts().first?.control(.path)?.freePath(at: .zero).vertices.count == count.map { $0 - 1 })
        } else {
            #expect(parts().isEmpty)
        }
    }

    @MainActor @Observable
    final class Shown {
        var timelineID: UUID
        var selection: TimelineSelection?
        init(timelineID: UUID) { self.timelineID = timelineID }
    }

    struct SurfaceHost: View {
        @Bindable var state: ProjectState
        let history: ProjectHistory
        let graphs: KeyframeGraphHUDs
        @Bindable var shown: Shown
        let canvas: ViewerCanvasState
        @State var playback = PlaybackModel()
        @State private var renderer = RenderScheduler()
        @State private var imports = MediaImports()
        @State private var beatMatch = BeatMatchController()
        @State private var motionDesign = MotionDesignController()
        @State private var skim = BrowserSkim()
        @State private var sceneSplitter = SceneSplitter()
        @State private var usesFinder = UsesFinder()

        var body: some View {
            TimelineEditorSurface(
                stored: $state.value, timelineID: shown.timelineID, selectTimeline: { shown.timelineID = $0 }, selection: $shown.selection,
                playback: playback, analysis: AssetAnalysis(), canvasState: canvas, sharedGraphs: graphs
            ) { EmptyView() }
            .environment(state)
            .environment(\.projectHistory, history)
            .environment(renderer).environment(imports).environment(beatMatch).environment(motionDesign)
            .environment(skim).environment(sceneSplitter).environment(usesFinder)
        }
    }
}
}
