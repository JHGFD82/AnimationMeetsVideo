import SwiftUI

/// The small button beside a file's name in the Clips tab that opens its
/// info editor, a popover under it. See docs/file-info.md.
struct FileInfoButton: View {
    let clip: MediaClip
    @Binding var isPresented: Bool
    let onCommit: (_ name: String, _ info: MediaInfo) -> Void

    var body: some View {
        Button {
            isPresented = true
        } label: {
            Image(systemName: "info.circle")
        }
        .buttonStyle(InfoGlyphStyle())
        .help("Rename \(clip.name), or set its season, episode or order")
        .accessibilityLabel("Info for \(clip.name)")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            MediaInfoEditor(name: clip.name, info: clip.info, onCommit: onCommit)
        }
    }
}

/// A file's season, episode and order beside its name ("S2 E5", "#3"),
/// or nothing while none is set. VoiceOver reads them with the name.
struct MediaInfoLabel: View {
    let info: MediaInfo

    var body: some View {
        if let label = info.label {
            Text(label)
                .font(Design.Typeface.micro.monospacedDigit())
                .foregroundStyle(Design.textSecondary)
                .lineLimit(1)
                .fixedSize()
                .layoutPriority(1)
                .accessibilityLabel(info.spokenLabel ?? label)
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

/// Renames a file and sets what places it in a series: its season and
/// episode, or its number in an order (films in a series). Return or
/// Done keeps the changes, and so does clicking away; Escape puts them
/// back. All of it is one edit, so one undo.
struct MediaInfoEditor: View {
    let name: String
    let info: MediaInfo
    let onCommit: (_ name: String, _ info: MediaInfo) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draftName = ""
    @State private var season = ""
    @State private var episode = ""
    @State private var order = ""
    /// Set once kept or put back, so closing doesn't keep it again.
    @State private var finished = false
    @FocusState private var focus: Field?

    private enum Field: Hashable { case name, season, episode, order }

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
            HStack(spacing: Design.Space.group) {
                row("Season") { numberField("Season", text: $season, field: .season) }
                row("Episode") { numberField("Episode", text: $episode, field: .episode) }
            }
            VStack(alignment: .leading, spacing: Design.Space.tight) {
                row("Order") { numberField("Order", text: $order, field: .order) }
                Text("For films in a series, or anything without episodes. Sort by Episode lists by these numbers.")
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
            season: MediaInfo.number(from: season),
            episode: MediaInfo.number(from: episode),
            order: MediaInfo.number(from: order)
        )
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
