import AppKit
import SwiftUI

/// Which `NumericField` is open for typing: one at a time in the app. A
/// field closes when it loses the focus, but one that never got it (the
/// card it is in took the keyboard back as it opened, say) had none to
/// lose, and stayed open beside the next one clicked.
@MainActor @Observable
final class OpenValueField {
    static let shared = OpenValueField()

    /// The open field's own ID; the field enters what was typed and closes
    /// when it is no longer this.
    var id: UUID?
    /// The window it is in.
    @ObservationIgnored fileprivate(set) weak var window: NSWindow?

    /// Closes the field open in `window`, if any, as losing the focus does.
    func end(in window: NSWindow) {
        if id != nil, self.window === window { id = nil }
    }
}

/// Behind a text field that opens in place of a value: sees that the field
/// gets the keyboard and has all of its value selected. SwiftUI is asked
/// for the focus as the field appears, before it is in the window, and now
/// and then that comes to nothing, or something else takes the focus
/// straight after, or the caret is put at the end once the value has been
/// selected. So it is looked at again, twice, until the person types.
struct OpenedFieldFocus: NSViewRepresentable {
    /// The value as the field opened with it.
    let text: String

    func makeNSView(context: Context) -> Probe { Probe(text: text) }
    func updateNSView(_ view: Probe, context: Context) {}

    final class Probe: NSView {
        private let text: String
        /// How long after the field is in the window it is looked at.
        private static let looks: [Double] = [0, 0.03, 0.08]

        init(text: String) {
            self.text = text
            super.init(frame: .zero)
            setAccessibilityElement(false)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            OpenValueField.shared.window = window
            for delay in Self.looks {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    MainActor.assumeIsolated { self?.look() }
                }
            }
        }

        private func look() {
            guard let window, let field, field.stringValue == text else { return }
            // Typed in already, or its value cut or replaced: left alone.
            if let editor = window.firstResponder as? NSTextView, TextEditEnding.editedView(in: window) === field, editor.string != text { return }
            if TextEditEnding.editedView(in: window) !== field { window.makeFirstResponder(field) }
            FieldTextSelection.selectOpened(field, in: window)
        }

        /// The field this is behind: SwiftUI puts the two beside each other
        /// somewhere up the views, not one in the other.
        private var field: NSTextField? {
            let center = convert(CGPoint(x: bounds.midX, y: bounds.midY), to: nil)
            var above = superview
            while let view = above {
                if let found = Self.field(at: center, in: view) { return found }
                above = view.superview
            }
            return nil
        }

        private static func field(at point: CGPoint, in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField { return field.isEditable && field.convert(field.bounds, to: nil).contains(point) ? field : nil }
            for child in view.subviews where !child.isHidden {
                if let found = field(at: point, in: child) { return found }
            }
            return nil
        }
    }
}
