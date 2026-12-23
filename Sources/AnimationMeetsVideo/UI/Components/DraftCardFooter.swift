import SwiftUI

/// The ways out of a designer, the same in each: the draft's own Undo and
/// Redo, then Cancel and Done.
struct DraftCardFooter: View {
    /// Nil in a picture of the designer.
    let undo: DraftUndo?
    let cancelHelp: String
    let doneHelp: String
    let onCancel: () -> Void
    let onDone: () -> Void

    var body: some View {
        HStack(spacing: Design.Space.close) {
            HStack(spacing: 0) {
                step(Design.Symbol.undo, undo?.manager.undoMenuItemTitle ?? "Undo", "⌘Z", isEnabled: undo?.canUndo() == true) { undo?.undo() }
                step(Design.Symbol.redo, undo?.manager.redoMenuItemTitle ?? "Redo", "⇧⌘Z", isEnabled: undo?.canRedo() == true) { undo?.redo() }
            }
            Spacer(minLength: 0)
            // ⌘. rather than Escape, which lets go of what is picked, as in
            // the other designers.
            Button("Cancel", action: onCancel)
                .keyboardShortcut(".", modifiers: .command)
                .help("\(cancelHelp) (⌘.)")
            Button("Done", action: onDone)
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                .tint(Design.accentFill)
                .help("\(doneHelp) (⌘Return)")
        }
        .padding(Design.Space.rail)
    }

    private func step(_ symbol: String, _ title: String, _ keys: String, isEnabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(.icon)
            .disabled(!isEnabled)
            .help("\(title) (\(keys))")
            .accessibilityLabel(title)
    }
}
