import SwiftUI

/// Says, over the effects panel's stack, that several clips are picked
/// together: the panel shows one of them, and what is done here is done
/// to the matching effects of all of them (docs/effects.md, "Several clips
/// at once").
struct PickedClipsBanner: View {
    let count: Int
    /// The name of the clip shown.
    let shownName: String

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text("Editing \(count) Clips")
                    .font(Design.Typeface.bodyEmphasis)
                    .foregroundStyle(Design.textPrimary)
                Text("Showing \u{201C}\(shownName)\u{201D}. Changes go to the matching effect of every selected clip.")
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } icon: {
            Image(systemName: "square.stack.3d.up")
                .foregroundStyle(Design.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Design.Space.group)
        .padding(.vertical, Design.Space.step)
        .rail(.raised)
        .accessibilityElement(children: .combine)
    }
}
