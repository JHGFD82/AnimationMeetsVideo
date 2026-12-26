import AppKit

/// Selects the whole value when a one-line field starts being edited,
/// however it starts: a click on a field, a click on a value or name that
/// opens a field for it (`NumericField`, `InlineNameField`, a section or
/// layer being renamed), Tab, or a menu item. Typing then replaces the
/// value, as renaming a file in the Finder does, instead of adding to it
/// wherever the click left the caret. A field can also be still being
/// edited when it's clicked: put there when its sheet or panel opened, by
/// Tab, or left so by a click on something that doesn't take focus. The
/// first click on it selects its whole value too. Once a field has been
/// clicked, more clicks in it place the caret as usual, until it is left
/// and come back to. A drag that starts the edit, or across a field
/// clicked, keeps what it selected; a click that slips a point or two
/// isn't one. A double-click on a value that opens a field selects all of
/// it, a minus sign included, where one in a field picks a word.
///
/// One observer of each window's first responder, installed at launch
/// (`install`), covers every field in the app, so a new one needn't ask
/// for it. Text views of several lines (a text layer's words, notes) are
/// left alone: they aren't field editors.
@MainActor
enum FieldTextSelection {
    /// A window's observer, and the field being edited in it, to tell a
    /// field starting to be edited from focus moving within it.
    private final class Watch {
        /// The window watched. A sheet's or popover's may go without
        /// closing, and a later window be given its place in memory, and
        /// so its key in `watches`.
        weak var window: NSWindow?
        var observation: NSKeyValueObservation?
        weak var field: NSTextField?
        /// The field the last click in the window landed in, if any: a
        /// click in the field being edited places the caret only after
        /// one.
        weak var clicked: NSTextField?
        /// The last press in the window.
        var press: Press?
        /// The field that press opened where there was none, until another
        /// click begins.
        weak var opened: NSTextField?

        init(_ window: NSWindow) { self.window = window }
    }

    private struct Press {
        let location: CGPoint
        let clickCount: Int
        /// Whether it landed on a field already there.
        let isOnField: Bool
        /// Whether it has started a field's edit, which it can do once.
        var isSpent = false
    }

    /// How far the pointer may move during a click, in points.
    private static let slip: CGFloat = 4

    private static var watches: [ObjectIdentifier: Watch] = [:]
    private static var notificationObservers: [Any] = []
    private static var clickMonitor: Any?

    /// Watches every window that becomes key from now on. A field can only
    /// be edited in the key window.
    static func install() {
        guard notificationObservers.isEmpty else { return }
        let center = NotificationCenter.default
        notificationObservers = [
            center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { note in
                let window = note.object as? NSWindow
                MainActor.assumeIsolated { if let window { watch(window) } }
            },
            center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
                let window = note.object as? NSWindow
                MainActor.assumeIsolated { if let window { unwatch(window) } }
            },
        ]
        NSApp.keyWindow.map(watch)
    }

    static func watch(_ window: NSWindow) {
        guard existingWatch(of: window) == nil else { return }
        watches = watches.filter { $0.value.window != nil }
        let watch = Watch(window)
        watch.field = editedField(in: window)
        // A click on a field makes the field first responder, then its
        // field editor: one change for each.
        watch.observation = window.observe(\.firstResponder) { window, _ in
            MainActor.assumeIsolated { responderChanged(in: window) }
        }
        watches[ObjectIdentifier(window)] = watch
        if clickMonitor == nil {
            clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
                nonisolated(unsafe) let event = event
                MainActor.assumeIsolated { mouseDown(event) }
                return event
            }
        }
    }

    private static func existingWatch(of window: NSWindow) -> Watch? {
        watches[ObjectIdentifier(window)].flatMap { $0.window === window ? $0 : nil }
    }

    static func unwatch(_ window: NSWindow) {
        watches.removeValue(forKey: ObjectIdentifier(window))?.observation?.invalidate()
    }

    private static func responderChanged(in window: NSWindow) {
        guard let watch = existingWatch(of: window) else { return }
        let field = editedField(in: window)
        defer { watch.field = field }
        guard field !== watch.field else { return }
        // Left, a field's next click is its first again.
        if let left = watch.field, watch.clicked === left { watch.clicked = nil }
        guard let field else { return }
        // A click that starts the edit, on the field or on a value that
        // opens it, is the field's first click. Told by the last press, not
        // the app's current event: a value's field opens when SwiftUI next
        // draws, by when the pointer may have moved on.
        if let press = watch.press, !press.isSpent, field.convert(field.bounds, to: nil).contains(press.location) {
            watch.clicked = field
            if !press.isOnField { watch.opened = field }
        }
        watch.press?.isSpent = true
        selectAllAfterTracking(of: field, in: window)
    }

    /// Before the window handles a click: a click in the field being
    /// edited that is its first selects its whole value, and so does the
    /// second of a double-click whose first opened it.
    static func mouseDown(_ event: NSEvent) {
        guard let window = event.window, let watch = existingWatch(of: window) else { return }
        let field = window.contentView?.hitTest(event.locationInWindow).flatMap(textField(containing:))
        defer { watch.clicked = field }
        watch.press = Press(location: event.locationInWindow, clickCount: event.clickCount, isOnField: field != nil)
        if event.clickCount == 1 { watch.opened = nil }
        guard let field, editedField(in: window) === field else { return }
        let endsDoubleClick = event.clickCount > 1 && watch.opened === field
        guard endsDoubleClick || field !== watch.clicked else { return }
        selectAllAfterTracking(of: field, in: window, overWord: endsDoubleClick)
    }

    /// Selects the whole value of a field that has just opened in place of
    /// what was clicked, whatever the click left selected. Unlike
    /// `responderChanged` it doesn't depend on hearing the field start, nor
    /// on the caret not being put anywhere after that.
    static func selectOpened(_ field: NSTextField, in window: NSWindow) {
        guard editedField(in: window) === field, let editor = window.firstResponder as? NSTextView,
              editor.selectedRange().length < (editor.string as NSString).length else { return }
        editor.selectAll(nil)
    }

    private static func selectAllAfterTracking(of field: NSTextField, in window: NSWindow, overWord: Bool = false) {
        // In the default mode only, so after a click's tracking of the
        // mouse (which runs in the event tracking mode) has put the caret
        // where it was clicked, and after SwiftUI has given a field just
        // opened its text.
        RunLoop.main.perform(inModes: [.default]) {
            MainActor.assumeIsolated { selectAll(of: field, in: window, overWord: overWord) }
        }
    }

    /// The field whose text is being edited in `window`, if any: the one
    /// its field editor is placed in. SwiftUI's field editor has no
    /// delegate to ask.
    private static func editedField(in window: NSWindow) -> NSTextField? {
        guard let editor = window.firstResponder as? NSTextView, editor.isFieldEditor else { return nil }
        return textField(containing: editor)
    }

    /// The editable field `view` is, or is inside.
    private static func textField(containing view: NSView) -> NSTextField? {
        var view: NSView? = view
        while let current = view {
            if let field = current as? NSTextField { return field.isEditable ? field : nil }
            view = current.superview
        }
        return nil
    }

    private static func selectAll(of field: NSTextField, in window: NSWindow, overWord: Bool) {
        guard editedField(in: window) === field, let editor = window.firstResponder as? NSTextView,
              // A drag that started the edit selected what it wanted.
              overWord || editor.selectedRange().length == 0 || isClick(in: window) else { return }
        editor.selectAll(nil)
    }

    /// Whether the last press was one click, let go about where it landed.
    /// The pointer of one still held is where the tracking left it.
    private static func isClick(in window: NSWindow) -> Bool {
        guard let press = existingWatch(of: window)?.press, press.clickCount == 1 else { return false }
        let pointer = window.mouseLocationOutsideOfEventStream
        return hypot(pointer.x - press.location.x, pointer.y - press.location.y) < slip
    }
}
