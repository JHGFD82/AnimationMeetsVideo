import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// The Pattern Designer in the whole editor, from a clip's menu and by its
/// keys (run with `UI_EVENTS=1`), in a project set after the window has
/// appeared with an empty one, as at launch (see `MaskDesignerMenuTests`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct PatternDesignerMenuTests {
    private struct Host: View {
        let state: ProjectState
        let window: UUID
        let history: ProjectHistory
        let memory: TimelineViewMemory
        @State private var analysis = AssetAnalysis()
        @State private var replacement = MediaReplacementController()

        var body: some View {
            EditorView(
                project: Bindable(state)[dynamicMember: \.[from: window]], history: history, analysis: analysis, replacement: replacement,
                packageURL: nil, viewMemory: memory, windowID: window
            )
            .equatable()
            .environment(state)
        }
    }

    @MainActor
    private final class Editor {
        let state = ProjectState(.empty)
        let window = UUID()
        let history: ProjectHistory
        let undo = UndoManager()
        let memory = TimelineViewMemory()
        let size = CGSize(width: 1300, height: 900)
        let harness: EventHarness

        init() {
            history = ProjectHistory(project: state.value)
            harness = EventHarness(Host(state: state, window: window, history: history, memory: memory), size: size)
        }

        var card: DraftCard? { DraftCard.shown(over: harness.window) }

        /// Picks an item of the menu a right click on the timeline would
        /// open, trying down it until one has it; `path` goes into submenus.
        /// Asked for, not opened: closing a menu posts to the app's event
        /// queue (F2 in docs/code-review-notes.md).
        func pick(_ path: [String]) async throws -> Bool {
            for y in stride(from: size.height - 250, to: size.height - 10, by: 14) {
                for x in [250.0, 330, 420] where pick(path, at: CGPoint(x: x, y: y)) {
                    try await harness.settle(500)
                    return true
                }
            }
            return false
        }

        private func pick(_ path: [String], at point: CGPoint) -> Bool {
            guard let content = harness.window.contentView else { return false }
            let location = content.convert(CGPoint(x: point.x, y: content.isFlipped ? point.y : content.bounds.height - point.y), to: nil)
            guard let event = NSEvent.mouseEvent(
                with: .rightMouseDown, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: harness.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ) else { return false }
            var view = content.superview.flatMap { content.hitTest($0.convert(location, from: nil)) }
            while let at = view {
                if var menu = at.menu(for: event) {
                    menu.delegate?.menuNeedsUpdate?(menu)
                    for title in path.dropLast() {
                        guard let next = menu.item(withTitle: title)?.submenu else { return false }
                        next.delegate?.menuNeedsUpdate?(next)
                        menu = next
                    }
                    let index = menu.indexOfItem(withTitle: path.last ?? "")
                    guard index >= 0 else { return false }
                    menu.performActionForItem(at: index)
                    return true
                }
                view = at.superview
            }
            return false
        }

        func key(_ characters: String, code: UInt16, _ flags: NSEvent.ModifierFlags = .command) async throws {
            harness.key(code: code, characters: characters, flags: flags)
            try await harness.settle(400)
        }
    }

    @Test func aPatternClipOpensInItAndDoneCloses() async throws {
        let editor = Editor()
        try await editor.harness.settle(400)
        var (project, pattern) = PatternSetupTests.project()
        let main = project.rootTimelineID
        _ = project.addPieces([.timeline(pattern, from: .zero, to: CMTime(value: 5, timescale: 1))], intoTimeline: main)
        editor.state.value = project
        try await editor.harness.settle(800)

        let found = try await editor.pick(["Edit in Pattern Designer"])
        #expect(found, "no clip menu with the item")
        #expect(editor.card?.title == "Pattern Designer: Pattern")
        #expect(editor.memory.openTimeline(in: editor.state.value) == pattern)
        #expect(editor.state.timelineLocks.first?.window == editor.window)

        // An edit of the window's own, undone and done again by the card's
        // keys, then kept.
        editor.state[from: editor.window].renameTimeline(pattern, to: "Scales")
        try await editor.harness.settle(300)
        #expect(editor.card?.title == "Pattern Designer: Scales")
        try await editor.key("z", code: 6)
        #expect(editor.state.value.timeline(id: pattern)?.name == "Pattern")
        try await editor.key("z", code: 6, [.command, .shift])
        #expect(editor.state.value.timeline(id: pattern)?.name == "Scales")
        try await editor.key("\r", code: 36)
        #expect(editor.card == nil)
        #expect(editor.memory.openTimeline(in: editor.state.value) == main)
        #expect(editor.state.value.timeline(id: pattern)?.name == "Scales")
        #expect(editor.state.timelineLocks.isEmpty)
    }

    /// ⌘Z in the designer undoes a loop region set in it.
    @Test func theLoopRegionIsUndoneInIt() async throws {
        let editor = Editor()
        try await editor.harness.settle(400)
        var (project, pattern) = PatternSetupTests.project()
        _ = project.addPieces([.timeline(pattern, from: .zero, to: CMTime(value: 5, timescale: 1))], intoTimeline: project.rootTimelineID)
        editor.state.value = project
        try await editor.harness.settle(800)
        let found = try await editor.pick(["Edit in Pattern Designer"])
        #expect(found, "no clip menu with the item")

        func region() -> LoopRegion? { editor.state.loopRegions.region(of: pattern) }
        try await editor.key("c", code: 8, [])
        let set = try #require(region())
        try await editor.key("z", code: 6)
        #expect(region() == nil)
        try await editor.key("z", code: 6, [.command, .shift])
        #expect(region() == set && editor.card != nil)
    }

    @Test func aPatternIsMadeFromAClipAndCancelLeavesIt() async throws {
        let editor = Editor()
        try await editor.harness.settle(400)
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.star, to: main)
        let star = try #require(added).clipID
        editor.state.value = project
        try await editor.harness.settle(800)

        let found = try await editor.pick(["New Pattern from Clip", "Hide Originals"])
        #expect(found, "no clip menu with the item")
        // Its art is measured first, off the main thread and behind other
        // work, which can take longer than the menu is given.
        try await waitUntil("the new pattern to open in its designer") { editor.card != nil }
        try await editor.harness.settle(400)
        #expect(editor.state.value.timelines.count == 2)
        #expect(editor.state.value.clipAndLayer(star, in: main)?.clip.enabled == false)
        try await editor.key(".", code: 47)
        #expect(editor.card == nil)
        #expect(editor.state.value.timelines.count == 2 && editor.memory.openTimeline(in: editor.state.value) == main)
    }

    /// Finished, a pattern no clip shows is in the Assets tab, which comes
    /// up for it.
    @Test func aFinishedPatternShowsInTheBrowser() async throws {
        let defaults = UserDefaults.standard, tab = defaults.object(forKey: Preferences.browserTab)
        defer { defaults.set(tab, forKey: Preferences.browserTab) }
        defaults.set(BrowserTab.timelines.rawValue, forKey: Preferences.browserTab)
        let editor = Editor()
        try await editor.harness.settle(400)
        var project = EditingProject.empty
        project.addShapeLayer(.star, to: project.rootTimelineID)
        editor.state.value = project
        try await editor.harness.settle(800)
        let found = try await editor.pick(["New Pattern from Clip", "Keep Originals"])
        #expect(found, "no clip menu with the item")
        try await waitUntil("the new pattern to open in its designer") { editor.card != nil }
        try await editor.harness.settle(400)
        #expect(defaults.string(forKey: Preferences.browserTab) == BrowserTab.timelines.rawValue)
        try await editor.key("\r", code: 36)
        #expect(editor.card == nil && editor.state.value.timelines.count == 2)
        try await waitUntil("the Assets tab") { defaults.string(forKey: Preferences.browserTab) == BrowserTab.clips.rawValue }
        editor.harness.keepPicture("pattern-finished-browser")
    }
}
}
