import SwiftUI

/// A file's line in the Assets tab, on a clip's title and on a video's
/// heading over its scenes: its name and its season and episode in the
/// name's box (`fileNameBox`), then a dot for each keyword on it; at the
/// far end its description, right-aligned, then its info button, last on
/// the line.
struct FileNameLine<Name: View, InfoButton: View>: View {
    let clip: MediaClip
    let keywords: [String]
    let isSelected: Bool
    /// Under its season's heading, which shows the season already.
    let isUnderSeason: Bool
    /// The openings and endings left out of its scenes.
    var hiddenCredits: [CreditsKind] = []
    @ViewBuilder let name: () -> Name
    @ViewBuilder let infoButton: () -> InfoButton

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Design.Space.tight) {
            HStack(alignment: .firstTextBaseline, spacing: Design.Space.tight) {
                name()
                    .foregroundStyle(Design.textPrimary)
                MediaInfoLabel(info: clip.info, showsSeason: !isUnderSeason, showsEpisode: clip.hasGivenName)
            }
            .fileNameBox(isSelected: isSelected)
            if !hiddenCredits.isEmpty {
                Text("\(hiddenCredits.map(\.shortName).joined(separator: ", ")) hidden")
                    .font(Design.Typeface.micro)
                    .foregroundStyle(Design.textTertiary)
                    .fixedSize()
                    .padding(.leading, FileNameBox.inset.width - Design.Space.tight + 2)
                    .help("Listed once for the series, under its \(hiddenCredits.map { $0.name.lowercased() }.joined(separator: " and "))")
            }
            if !keywords.isEmpty {
                // Clear of the name's box, which reaches past the name.
                KeywordDots(names: keywords)
                    .padding(.leading, FileNameBox.inset.width - Design.Space.tight + 2)
            }
            Spacer(minLength: Design.Space.step)
            MediaSummaryLabel(summary: clip.info.summary)
            infoButton()
        }
    }
}
