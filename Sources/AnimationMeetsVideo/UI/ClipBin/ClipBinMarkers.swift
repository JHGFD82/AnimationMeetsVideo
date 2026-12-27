import SwiftUI

/// What stands before the first clip of a season, an episode or a file with
/// neither: its number or name, beside a groove across the row.
struct ClipBinMarkers: View {
    let markers: [ClipBinItem.Marker]
    let height: CGFloat

    var body: some View {
        HStack(alignment: .top, spacing: Design.Space.close) {
            Groove(axis: .vertical, weight: .rule)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(markers, id: \.self, content: label)
            }
            .padding(.top, 2)
        }
        .frame(height: height, alignment: .top)
        // Each clip says its season and episode itself.
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func label(_ marker: ClipBinItem.Marker) -> some View {
        switch marker {
        case .season:
            Text(marker.text).font(Design.Typeface.seasonTitle).foregroundStyle(Design.textPrimary).fixedSize()
        case .episode:
            Text(marker.text).font(Design.Typeface.numericSmall).foregroundStyle(Design.textSecondary).fixedSize()
        case .series, .file:
            Text(marker.text)
                .font(Design.Typeface.micro)
                .foregroundStyle(Design.textSecondary)
                .lineLimit(2)
                .truncationMode(.middle)
                .frame(width: 84, alignment: .leading)
                .help(marker.text)
        }
    }
}
