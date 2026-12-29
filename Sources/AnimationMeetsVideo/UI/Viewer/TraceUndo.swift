import AppKit
import SwiftUI

/// Undo and Redo while an outline is being traced (docs/mask-designer.md,
/// "Tracing an outline"): the clicks aren't in the project, so they can't be
/// steps of its history, and are taken back here before it is reached, from
/// the Edit menu as from ⌘Z. When there is nothing of the outline's to
/// undo, both go on to whatever undoes next, as if this weren't there.
struct TraceUndo: EventMonitoring {
    var canUndo: () -> Bool
    var canRedo: () -> Bool
    /// Given what undoes next: the project, or a designer's card.
    var undo: (() -> Void) -> Void
    var redo: (() -> Void) -> Void
    /// What the menu says; nil for what it would without the outline.
    var undoTitle: () -> String?
    var redoTitle: () -> String?

    func update(_ view: HostView) { view.responder.actions = self }

    /// Keeps the responder in its window's chain while it is there.
    final class HostView: EventMonitorView {
        let responder = TraceUndoResponder()
        private weak var content: NSView?

        /// With the focus on the window itself the menu's Undo starts past
        /// the content, so ⌘Z is heard here too.
        override var events: NSEvent.EventTypeMask { .keyDown }

        override func startedListening(in window: NSWindow) {
            guard let content = window.contentView else { return }
            self.content = content
            responder.view = self
            responder.insert(after: content, in: content)
        }

        override func stoppedListening() {
            if let content { responder.remove(from: content) }
            content = nil
        }

        override func hear(_ event: NSEvent, in window: NSWindow) -> Bool {
            let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
            guard event.charactersIgnoringModifiers?.lowercased() == "z", flags.subtracting(.shift) == .command,
                  responder.takes(redoing: flags.contains(.shift))
            else { return false }
            responder.perform(redoing: flags.contains(.shift))
            return true
        }
    }
}

/// The outline's place in its window's responder chain: after the content,
/// and before a designer's card (`DraftCardResponder`) and the window.
final class TraceUndoResponder: NSResponder, NSMenuItemValidation {
    var actions: TraceUndo?
    /// The view it is for, in the viewer.
    weak var view: NSView?

    static func inChain(of window: NSWindow?) -> TraceUndoResponder? {
        var next = window?.contentView?.nextResponder
        while let responder = next {
            if let found = responder as? TraceUndoResponder { return found }
            next = responder.nextResponder
        }
        return nil
    }

    /// Whether there is something of the outline's to undo or redo; not
    /// while text is typed, whose undo is the window's, or while a sheet or
    /// a card keeps the viewer from the keys.
    func takes(redoing: Bool) -> Bool {
        guard let actions, let view, !(view.window?.firstResponder is NSText), !WindowInputBlock.isBlocked(view) else { return false }
        return redoing ? actions.canRedo() : actions.canUndo()
    }

    func perform(redoing: Bool) {
        let action = redoing ? #selector(redo(_:)) : #selector(undo(_:))
        let next = { [weak self] in
            guard let target = self?.next(taking: action) else { return }
            _ = target.perform(action, with: nil)
        }
        if redoing { actions?.redo(next) } else { actions?.undo(next) }
    }

    private func next(taking action: Selector) -> NSResponder? {
        var next = nextResponder
        while let responder = next, !responder.responds(to: action) { next = responder.nextResponder }
        return next
    }

    /// Passed over when there is nothing to take, so that the menu finds,
    /// and names, what undoes next.
    override func responds(to selector: Selector!) -> Bool {
        if selector == #selector(undo(_:)) || selector == #selector(redo(_:)) {
            return MainActor.assumeIsolated { takes(redoing: selector == #selector(redo(_:))) }
        }
        return super.responds(to: selector)
    }

    @objc func undo(_ sender: Any?) { perform(redoing: false) }
    @objc func redo(_ sender: Any?) { perform(redoing: true) }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let action = item.action, action == #selector(undo(_:)) || action == #selector(redo(_:)) else { return true }
        if let title = action == #selector(redo(_:)) ? actions?.redoTitle() : actions?.undoTitle() {
            item.title = title
            return true
        }
        return (next(taking: action) as? NSMenuItemValidation)?.validateMenuItem(item) ?? true
    }
}

extension NSResponder {
    /// Puts this after `responder` in the chain from `content`, unless it is
    /// in the chain already: put in twice, the chain would go round.
    func insert(after responder: NSResponder, in content: NSResponder) {
        var next: NSResponder? = content
        while let current = next {
            if current === self { return }
            next = current.nextResponder
        }
        nextResponder = responder.nextResponder
        responder.nextResponder = self
    }

    /// Takes this out of the chain from `content`, wherever it is in it.
    func remove(from content: NSResponder) {
        var next: NSResponder? = content
        while let current = next {
            if current.nextResponder === self {
                current.nextResponder = nextResponder
                nextResponder = nil
                return
            }
            next = current.nextResponder
        }
    }
}
