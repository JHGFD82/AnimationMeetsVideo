import AppKit
import SwiftUI

/// The ease templates in a keyframe's menu (docs/ease-templates.md): an
/// item that opens them moving in a popover by the pointer
/// (`EaseTemplatePresenter`). A menu can't hold them: SwiftUI's holds no
/// view of ours, and an AppKit menu put in its place as it opened often
/// missed, as SwiftUI makes its menus again whenever it likes.
struct EaseTemplateMenu: View {
    /// What the templates go on: a stretch either side of a keyframe, or
    /// the whole of a transition.
    enum Subject: String, CaseIterable {
        case keyframes = "Ease Templates"
        case transition = "Curve Templates"
    }

    var subject = Subject.keyframes
    var templates = EaseTemplate.all
    /// Whether they go on one side of a keyframe, to be asked for; if not,
    /// between several, or on the whole of a transition.
    var asksSide = true
    /// The template, and the side of the keyframe to put it on.
    let onPick: (EaseTemplate, EaseSide) -> Void

    var body: some View {
        Button("\(subject.rawValue)…") {
            EaseTemplatePresenter.show(
                EaseTemplatePopover(subject: subject, templates: templates, asksSide: asksSide && subject == .keyframes, onPick: onPick)
            )
        }
    }
}

/// Shows the templates in a popover from a menu's item, which has no view
/// of its own left to open one from once the menu has closed.
@MainActor
enum EaseTemplatePresenter {
    /// The one open. It closes on a click elsewhere or Escape, as any does.
    private(set) static var popover: NSPopover?

    static func show(_ browser: EaseTemplatePopover) {
        // Once the menu has closed and given the window back its keys.
        DispatchQueue.main.async {
            guard let window = window(), let content = window.contentView else { return }
            popover?.close()
            let host = NSHostingController(rootView: browser)
            host.sizingOptions = .preferredContentSize
            let made = NSPopover()
            made.behavior = .transient
            // The tiles are drawn in the editor's dark colors.
            made.appearance = NSAppearance(named: .darkAqua)
            made.contentViewController = host
            popover = made
            made.show(relativeTo: anchor(in: content, of: window), of: content, preferredEdge: .maxY)
            // For Tab and the arrows to reach the tiles.
            host.view.window?.makeKey()
        }
    }

    /// The window the menu was picked in. No window is key while the app
    /// isn't the active one, as in tests: the front one then, rather than
    /// the item doing nothing.
    private static func window() -> NSWindow? {
        NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.orderedWindows.first { $0.isVisible && $0.canBecomeKey }
    }

    /// Where the pointer is, which is where the menu was picked from; the
    /// middle of the window when it is elsewhere.
    private static func anchor(in content: NSView, of window: NSWindow) -> CGRect {
        let pointer = content.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let at = content.bounds.contains(pointer) ? pointer : CGPoint(x: content.bounds.midX, y: content.bounds.midY)
        return CGRect(x: at.x, y: at.y, width: 1, height: 1)
    }
}

/// The templates moving, in a popover, which the keyboard and VoiceOver
/// reach, and which stays open to try one template after another.
struct EaseTemplatePopover: View {
    var subject = EaseTemplateMenu.Subject.keyframes
    var templates = EaseTemplate.all
    /// Whether to ask which side of the keyframe: with several picked the
    /// templates go between them instead.
    var asksSide = true
    let onPick: (EaseTemplate, EaseSide) -> Void
    @State private var side = EaseSide.after

    var body: some View {
        PopoverFrame(width: EaseTemplateGrid.width(for: templates) + 2 * Design.Space.rail, spacing: Design.Space.step) {
            HStack(spacing: Design.Space.step) {
                Text(subject.rawValue)
                    .font(Design.Typeface.groupTitle)
                    .foregroundStyle(Design.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if asksSide {
                    Picker("Stretch", selection: $side) {
                        Text("Before It").tag(EaseSide.before)
                        Text("After It").tag(EaseSide.after)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .help("Which side of the keyframe to put a template on; where there is nothing on that side, it goes on the other")
                }
            }
            EaseTemplateGridView(templates: templates) { template, other in onPick(template, other ? .before : side) }
        }
        .controlSize(.small)
    }
}

/// Opens the templates in a popover, beside the other ease controls of a
/// panel.
struct EaseTemplateButton: View {
    var subject = EaseTemplateMenu.Subject.keyframes
    var templates = EaseTemplate.all
    var asksSide = true
    /// A symbol instead of the word, for a row with little room.
    var isCompact = false
    let onPick: (EaseTemplate, EaseSide) -> Void
    @State private var isOpen = false

    var body: some View {
        Group {
            if isCompact {
                Button { isOpen = true } label: { Image(systemName: "square.grid.2x2") }
                    .buttonStyle(.icon)
                    .accessibilityLabel(subject.rawValue)
                    .help("\(subject.rawValue): ready-made eases, each shown moving")
            } else {
                Button("Templates…") { isOpen = true }
                    .help("Ready-made eases, each shown moving")
            }
        }
        .fixedSize()
        .popover(isPresented: $isOpen) {
            EaseTemplatePopover(subject: subject, templates: templates, asksSide: asksSide, onPick: onPick)
        }
    }
}
