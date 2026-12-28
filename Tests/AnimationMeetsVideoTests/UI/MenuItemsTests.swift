import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// The menus' items as AppKit has them: every key in the menu's own column,
/// none in a title, and none taken from the keyboard that the timeline, the
/// viewer or a text field is to hear (`MenuKey`).
@MainActor @Suite struct MenuItemsTests {
    private static func actions(isPattern: Bool = false) -> TimelineActions {
        TimelineActions(
            togglePlayback: {}, shuttle: { _ in }, pause: {}, step: { _ in }, goToStart: {}, goToEnd: {}, previousEdit: {}, nextEdit: {},
            splitAtPlayhead: {}, splitAllAtPlayhead: {}, addFreezeFrame: {}, nudge: { _ in }, toggleEnabled: {}, isSnapping: true, toggleSnapping: {},
            toggleLoop: {}, setLoopStart: {}, setLoopEnd: {}, removeLoop: {},
            tool: .arrow, setTool: { _ in }, zoomIn: {}, zoomOut: {}, zoomToFit: {}, renderNow: {},
            timelineID: UUID(), structure: EditingProject.empty.structure, record: isPattern ? nil : {}
        )
    }

    /// Made again by a redraw an action is the same, but not once it is for
    /// another project or timeline, as when one opens in the empty window.
    @Test func anActionOnAnotherSubjectReplacesTheFirst() {
        let id = UUID()
        #expect(FileMenuAction(subject: id) {} == FileMenuAction(subject: id) {})
        #expect(FileMenuAction(subject: id) {} != FileMenuAction(subject: UUID()) {})
        #expect(FileMenuAction {} == FileMenuAction {})
    }

    /// Everything on offer, as with a clip under the playhead.
    private static var everything: TimelineMenuState {
        var state = TimelineMenuState()
        state.canPlay = true
        state.canGoBack = true
        state.canGoForward = true
        state.hasPreviousEdit = true
        state.hasNextEdit = true
        state.canSplit = true
        state.canSplitAll = true
        state.canFreezeFrame = true
        state.canNudgeEarlier = true
        state.canNudgeLater = true
        state.enabledToggle = .turnOff(count: 1)
        state.canZoomIn = true
        state.canZoomOut = true
        state.hasLoop = true
        state.canToggleLoop = true
        state.canSetLoopStart = true
        state.canSetLoopEnd = true
        state.canMark = true
        state.hasMarkerHere = true
        state.hasPreviousMarker = true
        state.hasNextMarker = true
        return state
    }

    private static func clip(_ change: (inout ClipMenuState) -> Void = { _ in }) -> ClipActions {
        var state = ClipMenuState(clips: [UUID()])
        change(&state)
        return ClipActions(
            timelineID: UUID(), state: state, edit: { _, _ in }, editTime: { _, _ in }, pickColor: { _ in }, moveAcrossLayers: { _, _ in },
            detachAudio: { _ in }, breakApartLoops: { _ in }, removeLoops: { _ in }, nest: { _ in }, makePattern: { _, _ in }
        )
    }

    private static var designerTime: DesignerTime {
        DesignerTime(hud: KeyframeGraphHUDs(), key: KeyframeDesignerKey(timelineID: UUID(), clipID: UUID()), loops: true, goToEnd: { _ in })
    }

    /// A designer's own menu: its clip's time where it has one, and its ways
    /// out, of which Beat Match has only Cancel here.
    @Test func aDesignersMenuHasItsTimeAndItsWaysOut() throws {
        // Without an application, choosing an item does nothing.
        _ = NSApplication.shared
        #expect(OpenDesigner(name: "Mask Designer").menuTitle == "Mask")
        #expect(OpenDesigner(name: "Beat Match").menuTitle == "Beat Match")
        var done = 0, wentToEnd: [Bool] = []
        var time = Self.designerTime
        time.goToEnd = { wentToEnd.append($0) }
        let all = menu(DesignerMenuItems(time: time, exits: DesignerExits(cancel: {}, done: { done += 1 })))
        let titles = all.items.filter { !$0.isSeparatorItem }.map(\.title)
        #expect(titles == ["Loop Clip", "Go to Clip Start", "Go to Clip End", "Show Beats", "Done", "Cancel"])
        #expect(all.items.first?.state == .on)
        all.performActionForItem(at: all.indexOfItem(withTitle: "Done"))
        all.performActionForItem(at: all.indexOfItem(withTitle: "Go to Clip End"))
        #expect(done == 1 && wentToEnd == [true])
        let bare = menu(DesignerMenuItems(time: nil, exits: DesignerExits(cancel: {})))
        #expect(bare.items.filter { !$0.isSeparatorItem }.map(\.title) == ["Show Beats", "Cancel"])
    }

    /// The Asset menu is what is picked's own, and there to be found, dimmed,
    /// with nothing picked.
    @Test func theAssetMenuIsOfWhatIsPicked() {
        let none = menu(AssetMenuItems(menu: AssetMenu(state: [], items: nil)))
        #expect(none.items.map(\.title).contains("Add to Timeline") && none.items.allSatisfy { !$0.isEnabled })
        let one = menu(AssetMenuItems(menu: AssetMenu(state: [1], items: { AnyView(Button("Add to Timeline") {}) })))
        #expect(one.items.map(\.title) == ["Add to Timeline"] && one.items[0].isEnabled)
    }

    private func menu(_ items: some View) -> NSMenu {
        let menu = NSHostingMenu(rootView: items)
        menu.update()
        return menu
    }

    /// Every item, those of submenus after the one they are under.
    private func items(_ menu: NSMenu) -> [NSMenuItem] {
        menu.items.flatMap { item in
            item.submenu?.update()
            return [item] + (item.submenu.map(items) ?? [])
        }
    }

    private var menus: [(name: String, menu: NSMenu)] {
        let actions = Self.actions(), state = Self.everything
        return [
            ("Playback", menu(PlaybackMenuItems(actions: actions, state: state))),
            ("Clip", menu(ClipMenuItems(clip: Self.clip(), actions: actions, state: state))),
            ("Timeline", menu(TimelineMenuItems(actions: actions, state: state))),
            ("View", menu(TimelineViewMenuItems(actions: actions, state: state))),
            ("Viewer", menu(ViewerMenuItems(actions: nil))),
            ("Panels", menu(PanelMenuItems())),
            ("Mask", menu(DesignerMenuItems(time: Self.designerTime, exits: DesignerExits(cancel: {}, done: {})))),
        ]
    }

    @Test func everyKeyIsInTheMenusOwnColumn() throws {
        for (name, menu) in menus {
            for item in items(menu) where !item.isSeparatorItem {
                #expect(!item.title.contains("  "), "\(name) > \(item.title) has a key in its title")
            }
        }
        let playback = items(menu(PlaybackMenuItems(actions: Self.actions(), state: Self.everything)))
        for title in ["Play/Pause", "Play Forward", "Set Loop Start to Playhead", "Back Ten Frames", "Previous Edit", "Previous Marker", "Next Marker"] {
            let item = try #require(playback.first { $0.title == title }, "no \(title)")
            #expect(!item.keyEquivalent.isEmpty, "\(title) shows no key")
        }
    }

    /// Typed in a field or heard by the timeline, a key without Command must
    /// not be the menu bar's, which would hear it first.
    @Test func noKeyWithoutCommandIsTaken() throws {
        let keys: [(characters: String, code: UInt16)] = [
            (" ", 49), ("j", 38), ("k", 40), ("l", 37), ("c", 8), ("[", 33), ("]", 30), ("m", 46), ("v", 9), (",", 43), (".", 47), ("n", 45),
            ("a", 0), ("b", 11), ("y", 16), ("t", 17), ("r", 15), ("o", 31), ("=", 24), ("-", 27), ("\\", 42), ("u", 32), ("h", 4), ("p", 35), ("s", 1),
            ("e", 14), ("f", 3), ("\u{7F}", 51), ("\u{F700}", 126), ("\u{F701}", 125), ("\u{F702}", 123), ("\u{F703}", 124),
            ("\u{F729}", 115), ("\u{F72B}", 119),
        ]
        for (name, menu) in menus {
            for (characters, code) in keys {
                for flags in [[], .shift] as [NSEvent.ModifierFlags] {
                    let typed = flags == .shift ? characters.uppercased() : characters
                    let event = try #require(NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                        characters: typed, charactersIgnoringModifiers: typed, isARepeat: false, keyCode: code
                    ))
                    #expect(!menu.performKeyEquivalent(with: event), "\(name) takes \(typed) (\(code)), shift \(flags == .shift)")
                }
            }
        }
    }

    @Test func whatCanNeverApplyIsLeftOut() {
        func titles(_ menu: NSMenu) -> [String] { items(menu).map(\.title) }
        #expect(titles(menu(TimelineMenuItems(actions: Self.actions(), state: Self.everything))).contains("Record Audio\u{2026}"))
        #expect(!titles(menu(TimelineMenuItems(actions: Self.actions(isPattern: true), state: Self.everything))).contains("Record Audio\u{2026}"))

        var picture = Self.everything
        picture.isOnePicture = true
        picture.absentAreas = [.sound, .music]
        let rows = titles(menu(TimelineViewMenuItems(actions: Self.actions(isPattern: true), state: picture)))
        #expect(!rows.contains("Loop Row") && !rows.contains("Sections Row") && !rows.contains("Music Layers"))
        #expect(rows.contains("Video Layers"))

        #expect(!titles(menu(ClipMenuItems(clip: Self.clip(), actions: Self.actions(), state: Self.everything))).contains("Remove Loop"))
        let looped = Self.clip { $0.hasLoop = true }
        #expect(titles(menu(ClipMenuItems(clip: looped, actions: Self.actions(), state: Self.everything))).contains("Remove Loop"))
    }

    /// With no timeline in front the items stay, dimmed, to be found.
    @Test func withNothingInFrontTheItemsAreDimmed() throws {
        let playback = items(menu(PlaybackMenuItems(actions: nil, state: nil)))
        let play = try #require(playback.first { $0.title == "Play/Pause" })
        #expect(!play.isEnabled)
        // The person's own settings still work.
        #expect(try #require(playback.first { $0.title == "Skimming" }).isEnabled)
    }
}
