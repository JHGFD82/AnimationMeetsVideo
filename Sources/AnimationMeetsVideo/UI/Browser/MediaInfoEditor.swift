import SwiftUI

/// The small button beside a file's name in the Clips tab that opens its
/// info editor, a popover under it: on the file alone, or on every file
/// selected when it is one of them. See docs/file-info.md.
struct FileInfoButton: View {
    let clip: MediaClip
    @Binding var isPresented: Bool
    /// The files to open on, in browser order; asked as it opens.
    let clips: () -> [MediaClip]
    /// The series named in the project, to pick from; asked as it opens.
    let seriesNames: () -> [String]
    let onCommit: (_ ids: [UUID], _ edit: MediaInfoBulkEdit) -> Void

    var body: some View {
        Button {
            isPresented = true
        } label: {
            Image(systemName: "info.circle")
        }
        .buttonStyle(InfoGlyphStyle())
        .help("Rename \(clip.name), or set its series, season, episode or description; with other files selected, theirs too")
        .accessibilityLabel("Info for \(clip.name)")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            MediaInfoEditor(clips: clips(), seriesNames: seriesNames(), onCommit: onCommit)
        }
    }
}

/// A file's season, episode and order beside its name ("S02 E05",
/// "#3"), then its description, cut short with an ellipsis where there's
/// no room (the whole of it in a tooltip); nothing while none is set.
/// VoiceOver reads them with the name. Gives way before the name does.
struct MediaInfoLabel: View {
    let info: MediaInfo
    /// Off under a season's heading, which shows it already.
    var showsSeason = true
    /// Off when the name is the episode, standing in for none.
    var showsEpisode = true

    var body: some View {
        let label = info.label(showingSeason: showsSeason, showingEpisode: showsEpisode)
        if label != nil || info.summary != nil {
            HStack(alignment: .firstTextBaseline, spacing: Design.Space.tight) {
                if let label {
                    Text(label)
                        .font(Design.Typeface.micro.monospacedDigit())
                        .foregroundStyle(Design.textSecondary)
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilityLabel(info.spokenLabel ?? label)
                }
                if let summary = info.summary {
                    Text(summary)
                        .font(Design.Typeface.micro)
                        .foregroundStyle(Design.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(summary)
                }
            }
            .layoutPriority(-1)
        }
    }
}

/// A series' name, typed or picked from those already in the project, so
/// a series is spelled one way and its files group together.
struct SeriesField: View {
    @Binding var text: String
    let names: [String]
    /// What the files opened showing, to set the mixed mark in a lighter
    /// tone (`MixedTone`).
    var shared = ""

    var body: some View {
        HStack(spacing: Design.Space.tight) {
            TextField("Series", text: $text, prompt: Text("None"))
                .mixedTone(text, shared: shared)
                .accessibilityHint(names.isEmpty ? "The series' name; leave empty for none" : "The series' name, or pick one with the button after it")
            if !names.isEmpty {
                Menu {
                    ForEach(names, id: \.self) { name in
                        Button(name) { text = name }
                    }
                    Divider()
                    Button("None") { text = "" }
                } label: {
                    Image(systemName: "chevron.up.chevron.down")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Pick a series already in this project")
                .accessibilityLabel("Series in this project")
            }
        }
    }
}

/// A glyph small enough to sit on a name's line: quiet until the pointer
/// is over it, like the name beside it.
private struct InfoGlyphStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        GlyphBody(configuration: configuration)
    }

    private struct GlyphBody: View {
        let configuration: Configuration
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .font(Design.Typeface.label)
                .foregroundStyle(isHovered || configuration.isPressed ? Design.textPrimary : Design.textTertiary)
                .padding(2)
                .contentShape(Rectangle())
                .onHover { isHovered = $0 }
        }
    }
}

/// Renames a file and sets what places it in a series: the series, its
/// season and episode, or its number in an order (films in a series),
/// and the episode's description. Fill from Name reads them out of the
/// name ("S01E02"). Return or Done keeps the changes, and so does
/// clicking away; Escape puts them back. All of it is one edit, so one
/// undo.
///
/// Open on several files, it edits them together: a field shows what
/// they share, or a grey "-" where they differ. A field left as it
/// opened keeps each file's own; one typed in sets it for all of them,
/// and one emptied clears it for all of them (`MediaInfoTexts`).
struct MediaInfoEditor: View {
    /// The files, in browser order: one, or every file selected with it.
    let clips: [MediaClip]
    /// The series named in the project, to pick from.
    var seriesNames: [String] = []
    let onCommit: (_ ids: [UUID], _ edit: MediaInfoBulkEdit) -> Void

    @Environment(\.dismiss) private var dismiss
    private let shared: MediaInfoTexts
    @State private var texts = MediaInfoTexts()
    /// Set once kept or put back, so closing doesn't keep it again.
    @State private var finished = false
    @FocusState private var focus: Field?

    private enum Field: Hashable { case name, series, season, episode, order, summary }

    init(clips: [MediaClip], seriesNames: [String] = [], onCommit: @escaping (_ ids: [UUID], _ edit: MediaInfoBulkEdit) -> Void) {
        self.clips = clips
        self.seriesNames = seriesNames
        self.onCommit = onCommit
        shared = MediaInfoTexts(sharedBy: clips)
    }

    private var isSeveral: Bool { clips.count > 1 }

    /// What an empty name field says: what the file would be called.
    private var namePrompt: String {
        isSeveral ? "Each file's episode, or Untitled" : MediaClip.standInName(for: MediaInfo(episode: MediaInfo.number(from: texts.episode)))
    }

    var body: some View {
        PopoverFrame(spacing: Design.Space.group) {
            Text(isSeveral ? "Info for \(clips.count) Files" : "Info")
                .font(Design.Typeface.groupTitle)
                .foregroundStyle(Design.textPrimary)
                .accessibilityAddTraits(.isHeader)
            row("Name") {
                // Empty, a file is called by its episode, or "Untitled".
                TextField("Name", text: $texts.name, prompt: Text(namePrompt))
                    .mixedTone(texts.name, shared: shared.name)
                    .focused($focus, equals: .name)
            }
            row("Series") {
                SeriesField(text: $texts.series, names: seriesNames, shared: shared.series)
                    .focused($focus, equals: .series)
            }
            VStack(alignment: .leading, spacing: Design.Space.tight) {
                HStack(spacing: Design.Space.group) {
                    row("Season") { numberField("Season", text: $texts.season, shared: shared.season, field: .season) }
                    row("Episode") { numberField("Episode", text: $texts.episode, shared: shared.episode, field: .episode) }
                }
                // One name to read; several are read from their menu.
                if !isSeveral {
                    let detected = MediaInfo.detected(fromName: texts.name)
                    Button("Fill from Name") { fill(from: detected) }
                        .controlSize(.small)
                        .disabled(detected == nil)
                        .help(detected == nil
                            ? "The name has no season and episode, such as S01E02 or 1x02"
                            : "Set the season and episode, and the series if empty, from the name")
                }
            }
            row("Description") {
                TextField("Description", text: $texts.summary, prompt: Text("What happens in it"), axis: .vertical)
                    .lineLimit(1...3)
                    .mixedTone(texts.summary, shared: shared.summary)
                    .focused($focus, equals: .summary)
            }
            VStack(alignment: .leading, spacing: Design.Space.tight) {
                row("Order") { numberField("Order", text: $texts.order, shared: shared.order, field: .order) }
                Text("For films in a series, or anything without episodes. Sort by Series lists by these numbers.")
                    .font(Design.Typeface.micro)
                    .foregroundStyle(Design.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if isSeveral {
                Text("A \"-\" keeps each file's own; typed over, it sets all of them, and erased, it clears them. A file with no name is called by its episode, or Untitled.")
                    .font(Design.Typeface.micro)
                    .foregroundStyle(Design.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", action: cancel)
                Button("Done", action: keep)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .textFieldStyle(.roundedBorder)
        .onSubmit(keep)
        .onExitCommand(perform: cancel)
        .onAppear {
            texts = shared
            focus = .name
        }
        // Clicking away keeps what was typed, as renaming in place does.
        .onDisappear(perform: commit)
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(Design.Typeface.label)
                .foregroundStyle(Design.textSecondary)
                .accessibilityHidden(true)
            content()
        }
    }

    private func numberField(_ title: String, text: Binding<String>, shared: String, field: Field) -> some View {
        TextField(title, text: text, prompt: Text("None"))
            .mixedTone(text.wrappedValue, shared: shared)
            .focused($focus, equals: field)
            .accessibilityHint("A whole number; leave empty for none")
    }

    /// What the name says, into the fields; a series typed already stays.
    private func fill(from detected: MediaInfo?) {
        guard let detected else { return }
        texts.season = detected.season.map(String.init) ?? texts.season
        texts.episode = detected.episode.map(String.init) ?? texts.episode
        if MediaInfo.text(texts.series) == nil, let name = detected.series { texts.series = name }
    }

    private func keep() {
        commit()
        dismiss()
    }

    private func cancel() {
        finished = true
        dismiss()
    }

    private func commit() {
        guard !finished else { return }
        finished = true
        let edit = texts.edit(from: shared)
        if !edit.changesNothing { onCommit(clips.map(\.id), edit) }
    }
}

extension View {
    /// The mixed mark (`MediaInfoBulkEdit.mixedMark`) in a lighter tone
    /// while a field of several files still shows it, so it reads as
    /// "they differ" rather than as a value.
    func mixedTone(_ text: String, shared: String) -> some View {
        let isMark = shared == MediaInfoBulkEdit.mixedMark && text == shared
        return foregroundStyle(isMark ? Design.textTertiary : Design.textPrimary)
    }
}
