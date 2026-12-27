import SwiftUI

/// The chevron that shows or hides what a row holds: an effect's settings,
/// a layer's volume, the timelines a timeline embeds. It points right
/// while closed and turns down to open, at the glyph size `Design` keeps
/// for disclosure chevrons, in a 12-point square that all takes the click.
/// Under the pointer it brightens on a faint rounded fill, as an icon
/// button does; the fill reaches past the square without moving the row.
///
/// VoiceOver reads `label` as a button whose value is shown or hidden.
struct DisclosureChevron: View {
    let isExpanded: Bool
    /// What it shows or hides: "Blur's settings".
    let label: String
    /// Help, when it should say more than "Show" or "Hide" and the label.
    var help: String?
    /// Shows or hides every one like it, for a click with Option, as in
    /// the Finder's lists.
    var toggleAll: (() -> Void)?
    let action: () -> Void

    var body: some View {
        Button {
            if let toggleAll, ClickKeys.current.contains(.option) { toggleAll() } else { action() }
        } label: {
            Image(systemName: "chevron.right")
                .font(Design.Typeface.glyphSmall)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .editorAnimation(Design.Motion.select, value: isExpanded)
                .frame(width: Self.side, height: Self.side)
                .contentShape(Rectangle())
        }
        .buttonStyle(ChevronStyle())
        .help(help ?? (isExpanded ? "Hide \(label)" : "Show \(label)"))
        .accessibilityLabel(label)
        .accessibilityValue(isExpanded ? "Shown" : "Hidden")
    }

    nonisolated static let side: CGFloat = 12
    /// How far the hover fill reaches past the chevron's square.
    static let hoverOutset: CGFloat = 3

    private struct ChevronStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            ChevronBody(configuration: configuration)
        }
    }

    private struct ChevronBody: View {
        let configuration: ButtonStyleConfiguration
        @State private var isHovered = false

        var body: some View {
            let isLit = isHovered || configuration.isPressed
            configuration.label
                .foregroundStyle(isLit ? Design.textPrimary : Design.textSecondary)
                .background {
                    RoundedRectangle(cornerRadius: Design.Radius.control, style: .continuous)
                        .fill(configuration.isPressed ? Color.black.opacity(0.25) : isHovered ? Color.white.opacity(0.1) : .clear)
                        .padding(-DisclosureChevron.hoverOutset)
                }
                .onHover { isHovered = $0 }
                .editorAnimation(Design.Motion.select, value: isHovered)
        }
    }
}
