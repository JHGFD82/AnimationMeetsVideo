import AppKit
import SwiftUI

/// The keys a menu item shows but doesn't take: every item's keys stand in
/// the menu's own column of shortcuts, whoever hears them.
///
/// Most of the timeline's and the viewer's keys have no modifier. Set as
/// they are, the menu bar would take them from a text field or a list being
/// typed in, before either heard them. So the item is given a key that looks
/// the same and that no keyboard sends: a letter or a sign with an invisible
/// joiner after it, and the Mac's own sign for a key that has one. The panel's
/// key handling (`KeyPressMonitor`), which leaves typing alone, hears the
/// real one.
///
/// Keys with Command, and the function keys, which type nothing, are real
/// shortcuts of their items (`keyboardShortcut`).
enum MenuKey {
    /// A zero-width non-joiner: one character with the letter before it, and
    /// not the same as the letter.
    private static let joiner: Character = "\u{200C}"

    /// What the menu shows for `key`.
    static func shown(_ key: KeyEquivalent) -> KeyEquivalent {
        switch key {
        case .space: "\u{2423}"
        case .leftArrow: "\u{2190}"
        case .rightArrow: "\u{2192}"
        case .upArrow: "\u{2191}"
        case .downArrow: "\u{2193}"
        case .home: "\u{2196}"
        case .end: "\u{2198}"
        case .delete: "\u{232B}"
        default: KeyEquivalent(Character(String([key.character, joiner])))
        }
    }
}

extension View {
    /// Shows `key` as a menu item's shortcut, for a key heard elsewhere (see
    /// `MenuKey`). Nil shows none.
    @ViewBuilder
    func menuKey(_ key: KeyEquivalent?, modifiers: EventModifiers = []) -> some View {
        if let key {
            // As it is on the keyboard the app reads (`charactersIgnoringModifiers`),
            // never moved to where another layout or language has it.
            keyboardShortcut(KeyboardShortcut(MenuKey.shown(key), modifiers: modifiers, localization: .custom))
        } else {
            self
        }
    }
}

extension KeyEquivalent {
    static let f9 = KeyEquivalent("\u{F70C}")
}

extension MenuKey {
    /// Whether a press is being handed on (`unlessTyped`), which an item it
    /// reaches again mustn't hand on a second time.
    @MainActor private static var isHandingOn = false

    /// Runs a menu item's action, unless the item was reached by a key
    /// pressed without Command. The menu bar matched the arrow keys to the
    /// items showing their signs (`shown`), before any panel heard them, so
    /// Back and Forward One Frame moved the playhead with the browser
    /// active and the browser never heard an arrow. Such a press is handed
    /// to its window, as if the menu bar hadn't been asked, and the panel
    /// whose the keys are takes it; chosen from the menu, the item acts.
    @MainActor static func unlessTyped(_ action: () -> Void) {
        guard let event = NSApp.currentEvent, event.type == .keyDown, !event.modifierFlags.contains(.command) else {
            return action()
        }
        guard !isHandingOn, let window = event.window ?? NSApp.keyWindow else { return }
        isHandingOn = true
        defer { isHandingOn = false }
        window.sendEvent(event)
    }
}
