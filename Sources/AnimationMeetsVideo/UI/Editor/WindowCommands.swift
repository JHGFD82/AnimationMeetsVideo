import SwiftUI

/// The app's own items in the app and Help menus.
struct WindowCommands: Commands {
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
    }
}
