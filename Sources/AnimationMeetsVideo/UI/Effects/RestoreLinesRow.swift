import SwiftUI

/// Under a key, matte or mask whose outlines nothing restores yet: adds a
/// Restore Lines at the end of the stack that reads the picture before it.
struct RestoreLinesRow: View {
    static let help = "Draw the outlines this cuts into again, over the effects after it: adds a Restore Lines effect that finds them in the picture before this one"

    let onRestore: () -> Void

    var body: some View {
        HStack {
            Button("Restore Lines", action: onRestore)
                .controlSize(.small)
                .help(Self.help)
            Spacer(minLength: 0)
        }
        .padding(.leading, EffectsPanelMetrics.controlIndent)
        .padding(.trailing, 8)
        .padding(.vertical, 3)
    }
}
