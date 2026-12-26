import AppKit

/// Shows the submenus made by `EaseTemplateMenu` as the animated browser.
/// SwiftUI's menus can't hold a view, but a menu item can, so as a menu
/// with such a submenu opens, its list of names is swapped for a menu
/// holding the browser, with the list under it as By Name, and put back
/// when the menu closes. Picking in the browser performs the list's own
/// item, so what a template does is said once, in SwiftUI. Were the swap
/// ever to miss, the list would be there to pick from.
@MainActor
final class EaseTemplateSubmenu: NSObject, NSMenuDelegate {
    /// The one shown in the menu now open, if it has one.
    private static var open: (root: NSMenu, submenu: EaseTemplateSubmenu)?

    /// Watches every menu of the app, from launch on.
    static func install() {
        let center = NotificationCenter.default
        _ = center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
            // Posted on the main thread, where menus track.
            nonisolated(unsafe) let menu = note.object as? NSMenu
            MainActor.assumeIsolated {
                guard let menu, !NSWorkspace.shared.isVoiceOverEnabled else { return }
                open?.submenu.restore()
                open = EaseTemplateSubmenu(in: menu, onPicked: { [weak menu] in menu?.cancelTracking() }).map { (menu, $0) }
            }
        }
        _ = center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: nil) { note in
            // Posted on the main thread, where menus track.
            nonisolated(unsafe) let menu = note.object as? NSMenu
            MainActor.assumeIsolated {
                guard let menu, open?.root === menu else { return }
                open?.submenu.restore()
                open = nil
            }
        }
    }

    private let item: NSMenuItem
    /// SwiftUI's list of names.
    private let list: NSMenu
    private let browser = NSMenu()
    private let byName = NSMenuItem(title: "By Name", action: nil, keyEquivalent: "")
    private let onPicked: () -> Void

    /// Swaps in the browser for the templates' submenu in `menu`; nil when
    /// it has none.
    init?(in menu: NSMenu, onPicked: @escaping () -> Void) {
        guard let item = menu.items.first(where: { EaseTemplateMenu.Subject(rawValue: $0.title) != nil && $0.isEnabled }),
              let list = item.submenu
        else { return nil }
        self.item = item
        self.list = list
        self.onPicked = onPicked
        super.init()
        browser.autoenablesItems = false
        browser.delegate = self
        // The tiles are drawn in the editor's dark colors.
        browser.appearance = NSAppearance(named: .darkAqua)
        item.submenu = browser
        byName.submenu = list
    }

    /// Filled only once it opens, as most openings of the menu around it
    /// are for something else.
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === browser, menu.items.isEmpty else { return }
        list.delegate?.menuNeedsUpdate?(list)
        let offered = list.items.compactMap { EaseTemplate.named($0.title) }
        if !offered.isEmpty {
            let hint = item.title == EaseTemplateMenu.Subject.keyframes.rawValue ? "⌥-click: the stretch before the keyframe" : nil
            let grid = EaseTemplateGrid(templates: offered, hint: hint, margin: Design.Space.group) { [weak self] template, _ in self?.pick(template) }
            grid.frame.size = grid.intrinsicContentSize
            let holder = NSMenuItem()
            holder.view = grid
            menu.addItem(holder)
            menu.addItem(.separator())
        }
        menu.addItem(byName)
    }

    /// Performs the list's item, which reads the keys held itself.
    private func pick(_ template: EaseTemplate) {
        let index = list.indexOfItem(withTitle: template.name)
        guard index >= 0 else { return }
        list.performActionForItem(at: index)
        onPicked()
    }

    /// Puts SwiftUI's list back where it was.
    func restore() {
        byName.submenu = nil
        if item.submenu === browser { item.submenu = list }
    }
}
