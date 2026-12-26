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
        // In place of the system's own item, which only says that the app
        // has no help book.
        CommandGroup(replacing: .help) {
            Button("Keyboard Shortcuts") { openWindow(id: KeyboardShortcutsView.windowID) }
                .keyboardShortcut("/", modifiers: .command)
        }
    }
}
