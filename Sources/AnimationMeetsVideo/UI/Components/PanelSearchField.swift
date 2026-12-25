import SwiftUI

/// The field at the top of a panel's list that shows only what matches it.
struct PanelSearchField: View {
    /// What it does, for VoiceOver: "Filter clips by name or keyword".
    let label: String
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: Design.Space.tight) {
            Image(systemName: "magnifyingglass")
                .font(Design.Typeface.glyphSmall)
                .foregroundStyle(Design.textTertiary)
                .accessibilityHidden(true)
            TextField(label, text: $text, prompt: Text(prompt))
                .textFieldStyle(.plain)
                .font(Design.Typeface.label)
                .labelsHidden()
                .accessibilityLabel(label)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.icon)
                .help("Clear the search")
                .accessibilityLabel("Clear the search")
            }
        }
        .padding(.horizontal, Design.Space.close)
        .padding(.vertical, 3)
        .background(Design.Surface.well.color, in: RoundedRectangle(cornerRadius: Design.Radius.control, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Design.Radius.control, style: .continuous)
                .stroke(Design.hairline)
                .decorative()
        }
    }
}
