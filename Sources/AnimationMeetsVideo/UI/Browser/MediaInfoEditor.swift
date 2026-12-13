import SwiftUI

/// The small button beside a file's name in the Clips tab that opens its
/// info editor, a popover under it. See docs/file-info.md.
struct FileInfoButton: View {
    let clip: MediaClip
    @Binding var isPresented: Bool
    /// The series named in the project, to pick from; asked as it opens.
    let seriesNames: () -> [String]
    let onCommit: (_ name: String, _ info: MediaInfo) -> Void

    var body: some View {
        Button {
            isPresented = true
        } label: {
            Image(systemName: "info.circle")
        }
        .buttonStyle(InfoGlyphStyle())
        .help("Rename \(clip.name), or set its series, season, episode or description")
        .accessibilityLabel("Info for \(clip.name)")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            MediaInfoEditor(name: clip.name, info: clip.info, seriesNames: seriesNames(), onCommit: onCommit)
        }
    }
}

/// A file's season, episode and order beside its name ("S02 E05",
/// "#3"), then its description, cut short with an ellipsis where there's
/// no room (the whole of it in a tooltip); nothing while none is set.
/// VoiceOver reads them with the name. Gives way before the name does.
struct MediaInfoLabel: View {
    let info: MediaInfo

    var body: some View {
        if info.label != nil || info.summary != nil {
            HStack(alignment: .firstTextBaseline, spacing: Design.Space.tight) {
                if let label = info.label {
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
    /// What the empty field says: "None", or "Mixed" over several files.
    var prompt = "None"

    var body: some View {
        HStack(spacing: Design.Space.tight) {
            TextField("Series", text: $text, prompt: Text(prompt))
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
struct MediaInfoEditor: View {
    let name: String
    let info: MediaInfo
    /// The series named in the project, to pick from.
    var seriesNames: [String] = []
    let onCommit: (_ name: String, _ info: MediaInfo) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draftName = ""
    @State private var series = ""
    @State private var season = ""
    @State private var episode = ""
    @State private var order = ""
    @State private var summary = ""
    /// Set once kept or put back, so closing doesn't keep it again.
    @State private var finished = false
    @FocusState private var focus: Field?

    private enum Field: Hashable { case name, series, season, episode, order, summary }

    var body: some View {
        PopoverFrame(spacing: Design.Space.group) {
            Text("Info")
                .font(Design.Typeface.groupTitle)
                .foregroundStyle(Design.textPrimary)
                .accessibilityAddTraits(.isHeader)
            row("Name") {
                TextField("Name", text: $draftName)
                    .focused($focus, equals: .name)
            }
            row("Series") {
                SeriesField(text: $series, names: seriesNames)
                    .focused($focus, equals: .series)
            }
            VStack(alignment: .leading, spacing: Design.Space.tight) {
                HStack(spacing: Design.Space.group) {
                    row("Season") { numberField("Season", text: $season, field: .season) }
                    row("Episode") { numberField("Episode", text: $episode, field: .episode) }
                }
                let detected = MediaInfo.detected(fromName: draftName)
                Button("Fill from Name") { fill(from: detected) }
                    .controlSize(.small)
                    .disabled(detected == nil)
                    .help(detected == nil
                        ? "The name has no season and episode, such as S01E02 or 1x02"
                        : "Set the season and episode, and the series if empty, from the name")
            }
            row("Description") {
                TextField("Description", text: $summary, prompt: Text("What happens in it"), axis: .vertical)
                    .lineLimit(1...3)
                    .focused($focus, equals: .summary)
            }
            VStack(alignment: .leading, spacing: Design.Space.tight) {
                row("Order") { numberField("Order", text: $order, field: .order) }
                Text("For films in a series, or anything without episodes. Sort by Series lists by these numbers.")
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
            draftName = name
            series = info.series ?? ""
            summary = info.summary ?? ""
            season = info.season.map(String.init) ?? ""
            episode = info.episode.map(String.init) ?? ""
            order = info.order.map(String.init) ?? ""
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

    private func numberField(_ title: String, text: Binding<String>, field: Field) -> some View {
        TextField(title, text: text, prompt: Text("None"))
            .focused($focus, equals: field)
            .accessibilityHint("A whole number; leave empty for none")
    }

    /// The info as typed: a field that isn't a number is none.
    private var draftInfo: MediaInfo {
        MediaInfo(
            series: series,
            season: MediaInfo.number(from: season),
            episode: MediaInfo.number(from: episode),
            order: MediaInfo.number(from: order),
            summary: summary
        )
    }

    /// What the name says, into the fields; a series typed already stays.
    private func fill(from detected: MediaInfo?) {
        guard let detected else { return }
        season = detected.season.map(String.init) ?? season
        episode = detected.episode.map(String.init) ?? episode
        if MediaInfo.text(series) == nil, let name = detected.series { series = name }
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
        onCommit(draftName, draftInfo)
    }
}
