import AppKit
import SwiftUI

/// Calls `handler` for key presses in this view's window while no text is
/// being edited there, so single-letter shortcuts don't swallow typing. The
/// handler returns true when it used the key.
///
/// Behind a draft card (`WindowInputBlock`) it hears nothing: the keys are
/// the card's, whose own monitors are in the same window.
///
/// It also stands aside for the keys a focused view has claimed
/// (`claimsKeys`): a graph that takes the arrows and Delete with
/// `onKeyPress` only hears them if no panel's monitor took them first.
struct KeyPressMonitor: NSViewRepresentable {
    let handler: (NSEvent) -> Bool
    /// Hears keys a `KeyClaim` has claimed too: for the view that claims
    /// them, whose own monitor takes them while every other leaves them.
    var takesClaimedKeys = false

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.handler = handler
        view.takesClaimedKeys = takesClaimedKeys
        view.isInDraftCard = context.environment.isInDraftCard
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) {
        view.stopMonitoring()
    }

    final class MonitorView: NSView, DraftCardMember {
        var handler: ((NSEvent) -> Bool)?
        var takesClaimedKeys = false
        var isInDraftCard = false
        private var monitor: Any?

        /// Only listens for keys; clicks go to the views around it.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                // Local monitors run on the main thread.
                nonisolated(unsafe) let event = event
                let handled = MainActor.assumeIsolated {
                    guard let self, let window = self.window, event.window === window,
                          !(window.firstResponder is NSText),
                          !WindowInputBlock.isBlocked(self),
                          self.takesClaimedKeys || !KeyClaim.isClaimed(event, in: window)
                    else {
                        return false
                    }
                    return self.handler?(event) == true
                }
                return handled ? nil : event
            }
        }

        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}

/// Keys a SwiftUI view takes itself with `onKeyPress` while it has the
/// keyboard, such as a tone or EQ graph's arrows, Tab and Delete. Every
/// `KeyPressMonitor` in its window leaves those keys to it meanwhile, so
/// Delete removes the picked curve point rather than the effect or the
/// clip, and the arrows move it rather than the playhead. Keys it doesn't
/// claim, and any with Command, still reach the panels.
///
/// A focusable view keeps SwiftUI's focus after a click on something that
/// never takes focus (the timeline, the viewer), so a press anywhere
/// outside the view calls `onOutsidePress`, which should let the focus
/// go: the keys are then the panels' again, as the click suggests. A press
/// in another view that claims keys leaves the focus for that one to take.
struct KeyClaim: NSViewRepresentable {
    let keys: Set<KeyEquivalent>
    let isActive: Bool
    let onOutsidePress: () -> Void

    func makeNSView(context: Context) -> ClaimView {
        let view = ClaimView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: ClaimView, context: Context) {
        update(view)
        view.isInDraftCard = context.environment.isInDraftCard
    }

    private func update(_ view: ClaimView) {
        view.keys = keys
        view.isActive = isActive
        view.onOutsidePress = onOutsidePress
    }

    static func dismantleNSView(_ view: ClaimView, coordinator: ()) {
        view.stop()
    }

    /// Whether a view in `window` with the keyboard has claimed `event`'s
    /// key. One behind a draft card has the keyboard no longer.
    @MainActor
    static func isClaimed(_ event: NSEvent, in window: NSWindow) -> Bool {
        ClaimView.all.allObjects.contains { $0.window === window && $0.claims(event) && !WindowInputBlock.isBlocked($0) }
    }

    /// The key `event` is, as `onKeyPress` names it: the named keys by
    /// their key code, so Shift-Tab is still Tab and Delete is Delete
    /// whatever characters it types, and others by the character typed
    /// without modifiers.
    static func key(of event: NSEvent) -> KeyEquivalent? {
        switch event.keyCode {
        case 123: return .leftArrow
        case 124: return .rightArrow
        case 125: return .downArrow
        case 126: return .upArrow
        case 48: return .tab
        case 51: return .delete
        case 117: return .deleteForward
        case 53: return .escape
        case 36, 76: return .return
        case 49: return .space
        case 115: return .home
        case 119: return .end
        case 116: return .pageUp
        case 121: return .pageDown
        default: return event.charactersIgnoringModifiers?.first.map { KeyEquivalent($0) }
        }
    }

    /// Whether a view claiming `keys` takes `event`.
    static func claims(_ keys: Set<KeyEquivalent>, _ event: NSEvent) -> Bool {
        guard event.type == .keyDown, !event.modifierFlags.contains(.command), let key = key(of: event) else { return false }
        return keys.contains(key)
    }

    final class ClaimView: NSView, DraftCardMember {
        var isInDraftCard = false
        /// Every claim on screen, for the monitors to ask.
        static let all = NSHashTable<ClaimView>.weakObjects()

        var keys: Set<KeyEquivalent> = []
        var isActive = false
        var onOutsidePress: (() -> Void)?
        private var monitor: Any?

        /// Takes no clicks; it only spans the view that claims the keys.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func claims(_ event: NSEvent) -> Bool {
            isActive && !isHiddenOrHasHiddenAncestor && KeyClaim.claims(keys, event)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            Self.all.add(self)
            monitor = NSEvent.addPointerMonitor(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
                // Local monitors run on the main thread.
                nonisolated(unsafe) let event = event
                MainActor.assumeIsolated { self?.pressed(event) }
                return event
            }
        }

        private func pressed(_ event: NSEvent) {
            guard isActive, let window, event.window === window else { return }
            if holds(event) { return }
            guard Self.all.allObjects.contains(where: { $0 !== self && $0.window === window && $0.holds(event) && !WindowInputBlock.isBlocked($0) }) else {
                onOutsidePress?()
                return
            }
            // Another view that takes keys was pressed, which takes the
            // focus over itself. Letting go of it here in the same press
            // undid that, and neither had it. One that didn't take it
            // leaves it here, so then it is let go of after all.
            Task { [weak self] in
                try? await Task.sleep(for: Self.handover)
                guard let self, isActive else { return }
                onOutsidePress?()
            }
        }

        /// How long a view pressed has to take the focus.
        private static let handover = Duration.milliseconds(100)

        /// Whether `event`, in this window, is over the view.
        private func holds(_ event: NSEvent) -> Bool {
            !isHiddenOrHasHiddenAncestor && bounds.contains(convert(event.locationInWindow, from: nil))
        }

        func stop() {
            Self.all.remove(self)
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}

/// Tab through the parts of a focused view (a graph's points or bands):
/// the next one, or the previous with Shift, starting from the first or
/// the last; nil past either end, where Tab goes on to the next view, so
/// the keyboard never gets stuck in the view.
enum TabStep {
    static func next(after current: Int?, of count: Int, back: Bool) -> Int? {
        guard count > 0 else { return nil }
        let next = current.map { $0 + (back ? -1 : 1) } ?? (back ? count - 1 : 0)
        return (0..<count).contains(next) ? next : nil
    }
}

extension KeyEquivalent {
    /// What Shift-Tab sends, which isn't `tab`.
    static let backTab = KeyEquivalent("\u{19}")
}

extension View {
    /// Claims `keys` from the panels' key monitors while `isFocused` (see
    /// `KeyClaim`), and lets the focus go on a press outside the view.
    func claimsKeys(_ keys: Set<KeyEquivalent>, while isFocused: FocusState<Bool>.Binding) -> some View {
        background(KeyClaim(keys: keys, isActive: isFocused.wrappedValue) { isFocused.wrappedValue = false })
    }

    /// Delete, either one, alone, while this view has the keyboard. Heard
    /// from the window, since Delete doesn't always reach `onKeyPress`;
    /// the view claims the keys too (`claimsKeys`), so no panel takes them.
    /// `action` returns true when it used the key.
    func onDeleteKey(while isFocused: Bool, _ action: @escaping () -> Bool) -> some View {
        background(KeyPressMonitor(handler: { event in
            guard isFocused, [51, 117].contains(event.keyCode), event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift])
            else { return false }
            return action()
        }, takesClaimedKeys: true))
    }
}
