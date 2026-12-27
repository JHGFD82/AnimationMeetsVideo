import AppKit
import Observation
import SwiftUI

/// The parts of the editor window that can be the active one.
enum EditorPanel: Hashable {
    case browser, viewer, sidePanel, timeline, effectsLibrary, clipBin

    /// Whether every key of the timeline's works with this the active panel:
    /// the viewer shows the timeline's picture and what is selected in it.
    /// The others have only some (`TimelineView.takes`).
    var hasTimelineKeys: Bool { self == .timeline || self == .viewer }
}

extension EditorPanel? {
    /// Does what a menu item's shortcut is for in the timeline, unless it was
    /// pressed while the keys are another panel's (`TimelineView.takes`),
    /// which says so. Chosen from the menu it always does, also with Return.
    @MainActor
    func fromTimeline(_ action: () -> Void) {
        if let event = NSApp.currentEvent, Self.isShortcut(event), !TimelineView.takes(event, in: self) {
            return RefusalNotice.shared.tell("That shortcut is the timeline\u{2019}s. Click the timeline first to use it.")
        }
        action()
    }

    /// Whether `event` is a key that sets off a menu item by itself: one with
    /// Command or Option, or F9.
    @MainActor
    static func isShortcut(_ event: NSEvent) -> Bool {
        event.type == .keyDown && (event.keyCode == 101 || !event.modifierFlags.isDisjoint(with: [.command, .option]))
    }
}

/// Which panel the person is working in: the one they last clicked in,
/// whatever the click did. It wears a light border (`editorPanel`), its
/// selection is drawn in the accent while the others' turn grey
/// (`selectedRow`), and the keys and the Edit menu are its, so the border
/// says where they will act (docs/accessibility.md, "Where the keys go").
/// Tab and a drop take it along too.
@MainActor @Observable
final class ActivePanel {
    var current: EditorPanel = .timeline
    /// Where each panel is, in window coordinates (top-left origin).
    @ObservationIgnored var frames: [EditorPanel: CGRect] = [:]

    /// A click at `point` in the window makes the panel under it active.
    func click(at point: CGPoint) {
        if let hit = panel(at: point), hit != current { current = hit }
    }

    /// `panel` is no longer in the window: a click where it was is another
    /// panel's, and the keys go back to the timeline if they were its.
    func closed(_ panel: EditorPanel) {
        frames[panel] = nil
        if current == panel { current = .timeline }
    }

    private func panel(at point: CGPoint) -> EditorPanel? {
        frames.filter { $0.value.contains(point) }
            .min { $0.value.width * $0.value.height < $1.value.width * $1.value.height }?.key
    }

    /// The panel `view` is in; nil for one in none, such as the window's
    /// own content, which has the keyboard while a SwiftUI view does.
    func panel(holding view: NSView) -> EditorPanel? {
        guard let content = view.window?.contentView, view !== content else { return nil }
        let inWindow = view.convert(view.visibleRect, to: nil)
        return panel(at: CGPoint(x: inWindow.midX, y: content.bounds.height - inWindow.midY))
    }

    /// Whether the keys are `panel`'s: it is the active one, or there are
    /// no panels to be (a view by itself).
    static func hasKeys(_ panel: EditorPanel, _ active: ActivePanel?) -> Bool {
        (active?.current ?? panel) == panel
    }
}

extension Design {
    /// The border of the active panel: light, and inside the panel's edge
    /// so it never covers the grooves between panels.
    static let activePanelBorder = Color.white.opacity(0.4)
}

extension View {
    /// Makes this the editor's `panel`: a click in it makes it the active
    /// one, which draws a light border round it and tells the views in it
    /// (`isInActivePanel`).
    func editorPanel(_ panel: EditorPanel, _ active: ActivePanel) -> some View {
        modifier(EditorPanelFrame(panel: panel, active: active))
    }

    /// Gives the keyboard to `panel`'s list, focused by `isFocused`, when the
    /// panel becomes the active one by a click beside the list (on a tab, a
    /// bar), and makes the panel active when Tab goes to the list.
    func listFocus(of panel: EditorPanel, _ isFocused: FocusState<Bool>.Binding) -> some View {
        modifier(PanelListFocus(panel: panel, isFocused: isFocused))
    }
}

private struct PanelListFocus: ViewModifier {
    let panel: EditorPanel
    let isFocused: FocusState<Bool>.Binding
    @Environment(\.isInActivePanel) private var isActive
    @Environment(ActivePanel.self) private var active: ActivePanel?

    func body(content: Content) -> some View {
        content
            .onChange(of: isActive, initial: true) { _, isActive in
                guard isActive, active != nil, !isFocused.wrappedValue else { return }
                // After the click, which may have been on a field.
                Task {
                    if !(NSApp.keyWindow?.firstResponder is NSText) { isFocused.wrappedValue = true }
                }
            }
            .onChange(of: isFocused.wrappedValue) { _, focused in
                // Not when a window puts the keyboard here by itself.
                guard focused, let active, active.current != panel, let event = NSApp.currentEvent,
                      event.type == .keyDown, event.keyCode == 48
                else { return }
                active.current = panel
            }
    }
}

private struct EditorPanelFrame: ViewModifier {
    let panel: EditorPanel
    let active: ActivePanel

    func body(content: Content) -> some View {
        let isActive = active.current == panel
        content
            .environment(\.isInActivePanel, isActive)
            .overlay {
                Rectangle()
                    .strokeBorder(Design.activePanelBorder, lineWidth: 1.5)
                    .opacity(isActive ? 1 : 0)
                    .decorative()
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { active.frames[panel] = $0 }
            // A hidden panel is nowhere: its old place mustn't take clicks,
            // nor its name the keys.
            .onDisappear { active.closed(panel) }
    }
}

/// Watches clicks in the window it is in, without taking them, and tells
/// `ActivePanel` where they landed. A gesture on each panel would miss
/// clicks a button or a clip's own drag takes first. Tab going to a control
/// in another panel counts too.
struct ActivePanelMonitor: NSViewRepresentable {
    let active: ActivePanel

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.active = active
        return view
    }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.active = active
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) {
        view.stopMonitoring()
    }

    final class MonitorView: NSView {
        var active: ActivePanel?
        private var monitor: Any?
        private var tabMonitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            monitor = NSEvent.addPointerMonitor(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
                nonisolated(unsafe) let event = event
                MainActor.assumeIsolated { self?.handle(event) }
                return event
            }
            tabMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                nonisolated(unsafe) let event = event
                MainActor.assumeIsolated { self?.tabbed(event) }
                return event
            }
        }

        private func tabbed(_ event: NSEvent) {
            guard event.keyCode == 48, let window, event.window === window, !WindowInputBlock.isBlocked(self) else { return }
            let before = window.firstResponder
            // Once the window has moved the keyboard.
            Task { [weak self] in
                guard let self, let responder = self.window?.firstResponder, responder !== before, let view = responder as? NSView,
                      let active = self.active, let panel = active.panel(holding: view), panel != active.current
                else { return }
                active.current = panel
            }
        }

        private func handle(_ event: NSEvent) {
            guard let window, event.window === window, let height = window.contentView?.bounds.height else { return }
            if WindowInputBlock.isBlocked(self) {
                // The Mask Designer: the viewer it leaves working, or the
                // card, which has the effects panel's rows.
                guard let panel = DraftCard.panel(at: CGPoint(x: event.locationInWindow.x, y: height - event.locationInWindow.y), of: window) else { return }
                if active?.current != panel { active?.current = panel }
                return
            }
            active?.click(at: CGPoint(x: event.locationInWindow.x, y: height - event.locationInWindow.y))
        }

        func stopMonitoring() {
            for monitor in [monitor, tabMonitor].compactMap({ $0 }) { NSEvent.removeMonitor(monitor) }
            monitor = nil
            tabMonitor = nil
        }
    }
}

/// Publishes the active panel to the Edit menu. A modifier of its own, so
/// only it, and not the whole editor, reads the panel and redraws when it
/// changes.
struct ActivePanelPublisher: ViewModifier {
    let active: ActivePanel

    func body(content: Content) -> some View {
        content.focusedSceneValue(\.activePanel, active.current)
    }
}

private struct ActivePanelKey: FocusedValueKey {
    typealias Value = EditorPanel
}

extension FocusedValues {
    /// The editor's active panel, for the Edit menu to ask it first.
    var activePanel: EditorPanel? {
        get { self[ActivePanelKey.self] }
        set { self[ActivePanelKey.self] = newValue }
    }
}
