import SwiftUI

private struct ShowTapeScrubberKey: FocusedValueKey {
    typealias Value = TapeScrubberOpener
}

/// Picks the Tape Scrubber in the viewer on screen. Always equal to
/// another: the editor makes a new one each redraw, picking the same
/// tool, and a value that differed every time would rebuild the menu
/// bar on every edit.
struct TapeScrubberOpener: Equatable {
    let open: () -> Void

    func callAsFunction() { open() }

    static func == (lhs: TapeScrubberOpener, rhs: TapeScrubberOpener) -> Bool { true }
}

extension FocusedValues {
    /// Picks the Tape Scrubber in the viewer on screen, which publishes it
    /// with `focusedSceneValue`.
    var showTapeScrubber: TapeScrubberOpener? {
        get { self[ShowTapeScrubberKey.self] }
        set { self[ShowTapeScrubberKey.self] = newValue }
    }
}

/// The app's own items in the app, Window and Help menus.
struct WindowCommands: Commands {
    @FocusedValue(\.showTapeScrubber) private var showTapeScrubber
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        // The app's own About window in place of the standard panel, for
        // the built-in Python's license notices (`AboutView`).
        CommandGroup(replacing: .appInfo) {
            Button("About \(AboutView.appName)") { openWindow(id: AboutView.windowID) }
        }
        CommandGroup(after: .help) {
            Button("Keyboard Shortcuts") { openWindow(id: KeyboardShortcutsView.windowID) }
                .keyboardShortcut("/", modifiers: .command)
        }
        CommandGroup(after: .windowArrangement) {
            Button("Reset Panel Layout") {
                Preferences.resetLayout()
            }
            .help("Put every panel back to its first-launch size and place")

            Divider()

            Button("Tape Scrubber") { showTapeScrubber?() }
                .disabled(showTapeScrubber == nil)
                .help("Pick the viewer's Tape Scrubber, a dial that scrubs the Main timeline's sound like tape")
        }
    }
}
