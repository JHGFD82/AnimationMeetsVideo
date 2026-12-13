import SwiftUI

/// A keyword as a tag: the slate's tab the scene numbers wear
/// (`SlateTab`), notched down its left edge in the keyword's color. Filled
/// in that color when picked; outlined in a dash when the keyword is on
/// only some of what it stands for. Only the drawing: the filter bar and
/// the keyword editor make it a button.
struct KeywordChip: View {
    enum Look {
        /// Not picked.
        case plain
        /// Picked: the filter shows clips with it, or it is on everything
        /// being edited.
        case picked
        /// On some of what is being edited.
        case partial
    }

    let name: String
    var look = Look.plain
    /// How many clips have it, after the name.
    var count: Int?
    /// A sign after the name: what a click does (add, remove).
    var symbol: String?
    /// Drawn without its color, for "No keywords".
    var isNeutral = false

    private var tint: Color { isNeutral ? Design.textTertiary : Design.keywordColor(name) }

    var body: some View {
        HStack(spacing: Design.Space.tight) {
            Text(name)
                .font(Design.Typeface.label)
                .foregroundStyle(look == .picked ? Design.textPrimary : Design.textSecondary)
                .lineLimit(1)
            if let count {
                Text("\(count)")
                    .font(Design.Typeface.numericMicro)
                    .foregroundStyle(Design.textTertiary)
            }
            if let symbol {
                Image(systemName: symbol)
                    .font(Design.Typeface.glyphTiny.weight(.bold))
                    .foregroundStyle(Design.textTertiary)
            }
        }
        .padding(.leading, 4 + Self.notch)
        .padding(.trailing, 3 + SceneBadge.cut / 2)
        .padding(.vertical, 2)
        .background {
            let shape = SlateTab(radius: Design.Radius.chip, cut: SceneBadge.cut)
            ZStack(alignment: .leading) {
                shape.fill(look == .picked ? tint.opacity(0.26) : Design.Surface.raised.color)
                Rectangle().fill(tint).frame(width: Self.notch)
            }
            .clipShape(shape)
            .overlay {
                shape.stroke(
                    look == .plain ? Design.hairline : tint,
                    style: StrokeStyle(lineWidth: 1, dash: look == .partial ? [2, 2] : [])
                )
            }
        }
        .contentShape(Rectangle())
    }

    /// How wide the colored notch down the left edge is.
    static let notch: CGFloat = 3
}

/// A clip's keywords under its name in the Clips tab: each a dot in its
/// color, matching its thread on the filmstrip, and its name. On one line,
/// cut short where the room ends.
struct KeywordNames: View {
    let names: [String]

    var body: some View {
        HStack(spacing: Design.Space.close) {
            ForEach(names, id: \.self) { name in
                HStack(spacing: 3) {
                    Circle()
                        .fill(Design.keywordColor(name))
                        .frame(width: 5, height: 5)
                    Text(name)
                        .font(Design.Typeface.micro)
                        .foregroundStyle(Design.textSecondary)
                }
                .fixedSize()
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
    }
}
