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

/// A clip's keywords on its name's line in the Assets tab, after the
/// name: a dot in each one's color, matching its thread on the
/// filmstrip, centered on the name's text. The name is in each dot's
/// tooltip and in what VoiceOver reads, since colors repeat.
struct KeywordDots: View {
    let names: [String]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(names, id: \.self) { name in
                Circle()
                    .fill(Design.keywordColor(name))
                    .frame(width: KeywordDots.diameter, height: KeywordDots.diameter)
                    // A little room around each, to point at for its name.
                    .padding(1)
                    .contentShape(Rectangle())
                    .help(name)
            }
        }
        .fixedSize()
        // On the name's line: the dots' middle at the middle of an 11
        // point name's capitals, as the disclosure chevron sits.
        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(names.count == 1 ? "keyword \(names[0])" : "keywords \(names.joined(separator: ", "))")
    }

    static let diameter: CGFloat = 6
}
