import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// Whose the keys are, by the active panel (docs/accessibility.md, "Where
/// the keys go").
@MainActor
struct PanelKeysTests {
    private func takes(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags = [], in panel: EditorPanel?) throws -> Bool {
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
        ))
        return TimelineView.takes(event, in: panel)
    }

    @Test func theTimelineAndTheViewerHaveEveryKeyOfTheTimeline() throws {
        for panel in [.timeline, .viewer, nil] as [EditorPanel?] {
            #expect(try takes(123, "\u{F702}", in: panel))
            #expect(try takes(51, "\u{7F}", in: panel))
            #expect(try takes(46, "m", in: panel))
            #expect(try takes(0, "a", .command, in: panel))
        }
    }

    @Test func theBrowserTheClipBinAndTheLibraryLeaveItOnlyPlaying() throws {
        for panel in [EditorPanel.browser, .clipBin, .effectsLibrary] {
            for (code, character) in [(38, "j"), (40, "k"), (37, "l")] as [(UInt16, String)] {
                #expect(try takes(code, character, in: panel))
            }
            #expect(try takes(14, "E", .shift, in: panel))
            // The arrows, Home and End, with what the system adds to them.
            for code in [123, 124, 125, 126, 115, 119] as [UInt16] {
                #expect(try !takes(code, "\u{F702}", [.function, .numericPad], in: panel))
            }
            // Delete, Escape, ⌘A, the tools, a mark, a nudge, the loop.
            #expect(try !takes(51, "\u{7F}", in: panel) && !takes(53, "\u{1B}", in: panel) && !takes(0, "a", .command, in: panel))
            for (code, character) in [(31, "o"), (11, "b"), (46, "m"), (43, ","), (33, "["), (9, "v")] as [(UInt16, String)] {
                #expect(try !takes(code, character, in: panel), "\(character)")
            }
            #expect(try !takes(40, "k", .command, in: panel))
        }
    }

    @Test func theEffectsPanelEasesKeyframesButLeavesThePlayheadAndTheClips() throws {
        for code in [123, 124, 125, 126, 115, 119] as [UInt16] {
            #expect(try !takes(code, "\u{F703}", [.function, .numericPad], in: .sidePanel))
            #expect(try !takes(code, "\u{F703}", [.shift, .function, .numericPad], in: .sidePanel))
        }
        #expect(try takes(101, "\u{F70C}", .function, in: .sidePanel))
        #expect(try takes(4, "h", [.control, .option], in: .sidePanel))
        #expect(try !takes(126, "\u{F700}", [.option, .function], in: .sidePanel))
        #expect(try !takes(51, "\u{7F}", in: .sidePanel))
        #expect(try !takes(43, ",", in: .sidePanel))
    }

    /// A click where a hidden panel was is in what is there now, and the
    /// keys don't stay with a panel out of sight.
    @Test func aHiddenPanelTakesNoClicksNorKeys() {
        let panels = ActivePanel()
        panels.frames = [
            .viewer: CGRect(x: 0, y: 0, width: 1000, height: 500), .browser: CGRect(x: 0, y: 0, width: 300, height: 500),
        ]
        panels.click(at: CGPoint(x: 100, y: 100))
        #expect(panels.current == .browser)
        panels.closed(.browser)
        #expect(panels.current == .timeline)
        panels.click(at: CGPoint(x: 100, y: 100))
        #expect(panels.current == .viewer)
    }

    /// The menus' own shortcuts for the timeline (`fromTimeline`): Return on
    /// an item chosen in the menu isn't one, whatever panel is active.
    @Test func aMenuKeyIsAShortcutWithCommandOrOptionOrF9() throws {
        func isShortcut(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags = []) throws -> Bool {
            let event = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            ))
            return EditorPanel?.isShortcut(event)
        }
        #expect(try isShortcut(11, "b", .command))
        #expect(try isShortcut(3, "f", .option))
        #expect(try isShortcut(101, "\u{F70C}", .function))
        #expect(try !isShortcut(36, "\r"))
        // Split, Add Freeze Frame, Previous Marker and F9 behind the browser.
        for (code, character, flags) in [(11, "b", .command), (3, "f", .option), (46, "m", [.command, .shift]), (101, "\u{F70C}", .function)]
            as [(UInt16, String, NSEvent.ModifierFlags)] {
            #expect(try !takes(code, character, flags, in: .browser), "\(character)")
        }
    }

    /// The clip bin's drawer closed while it had the keys.
    @Test func aPanelClosedGivesTheKeysBackToTheTimeline() {
        let panels = ActivePanel()
        panels.frames = [.clipBin: CGRect(x: 0, y: 0, width: 10, height: 10), .viewer: CGRect(x: 0, y: 0, width: 100, height: 100)]
        panels.click(at: CGPoint(x: 5, y: 5))
        #expect(panels.current == .clipBin)
        panels.closed(.clipBin)
        #expect(panels.current == .timeline)
        panels.click(at: CGPoint(x: 5, y: 5))
        #expect(panels.current == .viewer)
        panels.closed(.clipBin)
        #expect(panels.current == .viewer)
    }

    @Test func theEditMenuAsksTheActivePanelAlone() {
        #expect(EditCommands.parts(for: .browser) == [.browser])
        #expect(EditCommands.parts(for: .clipBin) == [.clipBin])
        #expect(EditCommands.parts(for: .sidePanel) == [.effects])
        #expect(EditCommands.parts(for: .effectsLibrary).isEmpty)
        #expect(EditCommands.parts(for: .timeline).first == .timeline)
    }
}

extension EventSuites {
/// The same with real clicks and keys in the whole editor. Run with
/// `UI_EVENTS=1`.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct PanelKeysEventTests {
    /// The editor's panels, from a view inside it.
    @MainActor
    final class Found {
        var panels: ActivePanel?
    }

    private struct Library: View {
        let found: Found
        let access: ProjectAccess
        @Environment(ActivePanel.self) private var panels: ActivePanel?

        var body: some View {
            ClipsTab(
                access: access, activeTimelineID: access.value.rootTimelineID, selection: .constant(nil), analysis: AssetAnalysis(),
                replacement: MediaReplacementController(), packageURL: nil, revealing: .constant(nil), onImport: {}
            )
            .onAppear { found.panels = panels }
        }
    }

    private struct Host: View {
        @Bindable var state: ProjectState
        let found: Found
        let access: ProjectAccess
        let canvas: ViewerCanvasState
        let history: ProjectHistory
        @State private var selection: TimelineSelection?
        @State private var playback = PlaybackModel()
        @State private var renderer = RenderScheduler()
        @State private var imports = MediaImports()
        @State private var beatMatch = BeatMatchController()
        @State private var motionDesign = MotionDesignController()
        @State private var skim = BrowserSkim()
        @State private var sceneSplitter = SceneSplitter()
        @State private var usesFinder = UsesFinder()

        var body: some View {
            TimelineEditorSurface(
                stored: $state.value, timelineID: state.value.rootTimelineID, selectTimeline: { _ in }, selection: $selection,
                playback: playback, analysis: AssetAnalysis(), canvasState: canvas
            ) { Library(found: found, access: access) }
            .environment(state)
            .environment(\.projectHistory, history)
            .environment(renderer).environment(imports).environment(beatMatch).environment(motionDesign)
            .environment(skim).environment(sceneSplitter).environment(usesFinder)
        }
    }

    @Test func theArrowsMoveInThePanelClickedLast() async throws {
        var project = EditingProject.empty
        project.addShapeLayer(.rectangle, to: project.rootTimelineID)
        project.addMedia(MediaClip(
            name: "Only Clip", kind: .video, url: URL(filePath: "/nonexistent/only.mov"), duration: CMTime(value: 2, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        ))
        let state = ProjectState(project), found = Found(), canvas = ViewerCanvasState()
        let history = ProjectHistory(project: project)
        history.current = { state.value }
        history.restore = { state.value = $0 }
        let access = ProjectAccess()
        access.value = project
        let harness = EventHarness(
            Host(state: state, found: found, access: access, canvas: canvas, history: history), size: CGSize(width: 1300, height: 900)
        )
        try await harness.settle(500)
        let panels = try #require(found.panels), playhead = try #require(canvas.playhead)
        let browser = try #require(panels.frames[.browser]), timeline = try #require(panels.frames[.timeline])
        let frame = try #require(project.timeline(id: project.rootTimelineID)).frameDuration
        // Each below what it holds, in the empty part.
        let inBrowser = CGPoint(x: browser.midX, y: browser.maxY - 12), inTimeline = CGPoint(x: timeline.midX, y: timeline.maxY - 60)
        @MainActor func isAt(_ frames: Int32) -> Bool {
            abs(playhead.time.seconds - frame.seconds * Double(frames)) < frame.seconds / 2
        }

        try await harness.click(at: inTimeline)
        #expect(panels.current == .timeline)
        // A click there may take the playhead along.
        harness.key(code: 115, characters: "\u{F729}")
        try await waitUntil("Home to go to the start") { isAt(0) }
        harness.key(code: 124, characters: "\u{F703}")
        try await waitUntil("the arrow to step the playhead") { isAt(1) }

        // In the browser it picks the clip, which Return then renames.
        try await harness.click(at: inBrowser)
        #expect(panels.current == .browser)
        harness.key(code: 125, characters: "\u{F701}")
        try await harness.settle(200)
        harness.key(code: 36, characters: "\r")
        try await waitUntil("the clip picked to be renamed") { (harness.window.firstResponder as? NSText)?.string == "Only Clip" }
        #expect(isAt(1))
        harness.escape()
        try await waitUntil("the renaming to end") { !(harness.window.firstResponder is NSText) }

        // Back in the timeline the arrows are its, though the list keeps
        // the focus, and Return renames nothing.
        try await harness.click(at: inTimeline)
        harness.key(code: 115, characters: "\u{F729}")
        try await waitUntil("Home to go to the start again") { isAt(0) }
        harness.key(code: 36, characters: "\r")
        try await harness.settle(200)
        #expect(!(harness.window.firstResponder is NSText))
    }
}
}
