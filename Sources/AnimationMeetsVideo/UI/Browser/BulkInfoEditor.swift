import SwiftUI

/// The files the bulk info editor is open on, in browser order.
struct BulkInfoTarget: Identifiable {
    let id = UUID()
    var assetIDs: [UUID]
}

/// Sets the series and season of several files at once, and can number
/// their episodes in the order they are listed, or read each one's season
/// and episode from its name. A field shows what the files share, or a
/// grey "-" where they differ; one left as it was keeps each file's own,
/// and one erased clears it for all of them. Nothing changes
/// until Apply, and then as one edit, so one undo. See docs/file-info.md.
struct BulkInfoEditor: View {
    /// The files, in browser order, which numbering follows.
    let clips: [MediaClip]
    /// The series named in the project, to pick from.
    let seriesNames: [String]
    let onApply: (MediaInfoBulkEdit) -> Void
    /// Reads each file's season and episode from its name.
    let onReadNames: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var series: String
    @State private var season: String
    @State private var numbersEpisodes = false
    @State private var firstEpisode = "1"
    private let sharedSeries: String
    private let sharedSeason: String

    init(clips: [MediaClip], seriesNames: [String], onApply: @escaping (MediaInfoBulkEdit) -> Void, onReadNames: @escaping () -> Void) {
        self.clips = clips
        self.seriesNames = seriesNames
        self.onApply = onApply
        self.onReadNames = onReadNames
        let shared = MediaInfoTexts(sharedBy: clips)
        sharedSeries = shared.series
        sharedSeason = shared.season
        _series = State(initialValue: sharedSeries)
        _season = State(initialValue: sharedSeason)
    }

    /// The fields as they stand: one left as it opened keeps each file's own.
    var edit: MediaInfoBulkEdit {
        Self.edit(
            series: series, season: season, sharedSeries: sharedSeries, sharedSeason: sharedSeason,
            firstEpisode: numbersEpisodes ? firstEpisode : nil
        )
    }

    /// `edit`, worked out from the fields' text, for tests.
    nonisolated static func edit(series: String, season: String, sharedSeries: String, sharedSeason: String, firstEpisode: String?) -> MediaInfoBulkEdit {
        var edit = MediaInfoBulkEdit()
        edit.series = MediaInfoBulkEdit.textField(series, shared: sharedSeries)
        edit.season = MediaInfoBulkEdit.numberField(season, shared: sharedSeason)
        if let firstEpisode { edit.episodesFrom = MediaInfo.number(from: firstEpisode) ?? 1 }
        return edit
    }

    private var namesWithEpisodes: Int {
        clips.filter { MediaInfo.detected(fromName: $0.name) != nil }.count
    }

    var body: some View {
        SheetFrame(
            title: "Info for \(clips.count) Files",
            subtitle: "A field left as it is keeps each file's own; a \"-\" erased clears it for all of them."
        ) {
            SheetSection("Series") {
                SeriesField(text: $series, names: seriesNames, shared: sharedSeries)
                    .textFieldStyle(.roundedBorder)
                HStack(spacing: Design.Space.step) {
                    Text("Season")
                        .font(Design.Typeface.label)
                        .foregroundStyle(Design.textSecondary)
                        .accessibilityHidden(true)
                    TextField("Season", text: $season, prompt: Text("None"))
                        .mixedTone(season, shared: sharedSeason)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 80)
                        .accessibilityHint("A whole number; leave empty for none")
                }
            }
            SheetSection("Episodes") {
                HStack(spacing: Design.Space.step) {
                    Toggle("Number them in list order, from", isOn: $numbersEpisodes)
                        .help("Give the files episode numbers one after another, in the order the browser lists them")
                    TextField("First episode", text: $firstEpisode)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 60)
                        .disabled(!numbersEpisodes)
                }
                let found = namesWithEpisodes
                HStack(spacing: Design.Space.step) {
                    Button("Read from Names") {
                        onReadNames()
                        dismiss()
                    }
                    .disabled(found == 0)
                    .help("Fill in the series, season and episode from each file\u{2019}s name")
                    Text(found == 0
                        ? "No name has a season and episode, such as S01E02 or 1x02."
                        : "\(found) of \(clips.count) names have a season and episode, such as S01E02. The series is read too where a file has none.")
                        .font(Design.Typeface.micro)
                        .foregroundStyle(Design.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } actions: {
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Apply") {
                let edit = edit
                if !edit.changesNothing { onApply(edit) }
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
        }
    }
}
