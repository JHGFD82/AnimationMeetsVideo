import SwiftUI

/// Over the Clips tab's list: a field searching names and keywords, the
/// button that edits the keywords of what is picked, and a chip for each
/// keyword in the project (with how many clips have it) to show only the
/// clips that have it. See docs/keywords.md.
struct KeywordFilterBar<Editor: View>: View {
    @Binding var filter: KeywordFilter
    /// Every keyword in the project, sorted.
    let names: [String]
    /// How many clips have each keyword, by `Keywords.key`; "" for none.
    let counts: [String: Int]
    let shownCount: Int
    let totalCount: Int
    /// Whether anything is picked to put keywords on.
    let canEdit: Bool
    /// Whether the keyword editor is open, from its button below it.
    @Binding var isEditing: Bool
    let onRename: (String, String) -> Void
    let onDelete: (String) -> Void
    @ViewBuilder let editor: () -> Editor

    /// The keyword being renamed, and what it is being renamed to.
    @State private var renaming: String?
    @State private var draft = ""
    @State private var chipsHeight: CGFloat = 0

    /// More rows of chips than this scroll.
    private static var chipsMaxHeight: CGFloat { 70 }

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.close) {
            HStack(spacing: Design.Space.close) {
                searchField
                Button {
                    isEditing.toggle()
                } label: {
                    Image(systemName: "tag")
                }
                .buttonStyle(.icon)
                .disabled(!canEdit)
                .help(canEdit ? "Edit the keywords of the selected clips (⌘K)" : "Select clips to give them keywords")
                .accessibilityLabel("Edit Keywords")
                .popover(isPresented: $isEditing, arrowEdge: .bottom, content: editor)
            }
            if !names.isEmpty {
                chips
                if filter.keywordCount > 1 {
                    Picker("Show clips with", selection: $filter.match) {
                        ForEach(KeywordFilter.Match.allCases) { Text("\($0.title) of these").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    .labelsHidden()
                    .accessibilityLabel("Show clips with all or any of the keywords picked")
                }
            }
            if filter.isActive {
                HStack {
                    Text(shownCount == 1 ? "1 of \(totalCount) clips shown" : "\(shownCount) of \(totalCount) clips shown")
                        .font(Design.Typeface.micro)
                        .foregroundStyle(Design.textTertiary)
                    Spacer()
                    Button("Show All") { filter.clear() }
                        .buttonStyle(.link)
                        .font(Design.Typeface.micro)
                        .help("Clear the search and the keywords picked")
                }
            }
        }
        .padding(.horizontal, Design.Space.group - 2)
        .padding(.vertical, Design.Space.step)
        .background(Design.Surface.base.color)
        .alert("Rename Keyword", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $draft)
            Button("Rename") {
                if let renaming { onRename(renaming, draft) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every clip with \u{201C}\(renaming ?? "")\u{201D} takes the new name. A name already used joins the two.")
        }
    }

    private var searchField: some View {
        HStack(spacing: Design.Space.tight) {
            Image(systemName: "magnifyingglass")
                .font(Design.Typeface.glyphSmall)
                .foregroundStyle(Design.textTertiary)
                .accessibilityHidden(true)
            TextField("Filter clips", text: $filter.text, prompt: Text("Name or keyword"))
                .textFieldStyle(.plain)
                .font(Design.Typeface.label)
                .labelsHidden()
                .accessibilityLabel("Filter clips by name or keyword")
            if !filter.text.isEmpty {
                Button {
                    filter.text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.icon)
                .help("Clear the search")
                .accessibilityLabel("Clear the search")
            }
        }
        .padding(.horizontal, Design.Space.close)
        .padding(.vertical, 3)
        .background(Design.Surface.well.color, in: RoundedRectangle(cornerRadius: Design.Radius.control, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Design.Radius.control, style: .continuous)
                .stroke(Design.hairline)
                .decorative()
        }
    }

    /// One chip a keyword, then No keywords, wrapping; past a few rows
    /// they scroll.
    private var chips: some View {
        ScrollView(.vertical) {
            FlowLayout {
                ForEach(names, id: \.self) { name in
                    chip(name)
                }
                // Only while some clip has none, or it is what is shown.
                if (counts[""] ?? 0) > 0 || filter.showsUntagged {
                    untaggedChip
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { chipsHeight = $0 }
        }
        .scrollIndicators(.automatic)
        .frame(height: min(max(chipsHeight, 1), Self.chipsMaxHeight))
    }

    private func chip(_ name: String) -> some View {
        let picked = filter.isPicked(name)
        let count = counts[Keywords.key(name)] ?? 0
        return Button {
            filter.toggle(name)
        } label: {
            KeywordChip(name: name, look: picked ? .picked : .plain, count: count)
        }
        .buttonStyle(.plain)
        .help(picked ? "Stop filtering by \u{201C}\(name)\u{201D}" : "Show only clips with \u{201C}\(name)\u{201D}")
        .contextMenu {
            Button("Rename Keyword…") {
                draft = name
                renaming = name
            }
            Button("Remove from All Clips") { onDelete(name) }
        }
        .accessibilityLabel("\(name), \(count == 1 ? "1 clip" : "\(count) clips")")
        .accessibilityValue(picked ? "on" : "off")
        .accessibilityAddTraits(picked ? [.isSelected] : [])
        .accessibilityAction(named: "Rename Keyword") {
            draft = name
            renaming = name
        }
        .accessibilityAction(named: "Remove from All Clips") { onDelete(name) }
    }

    private var untaggedChip: some View {
        let picked = filter.showsUntagged
        let count = counts[""] ?? 0
        return Button {
            filter.toggleUntagged()
        } label: {
            KeywordChip(name: "No keywords", look: picked ? .picked : .plain, count: count, isNeutral: true)
        }
        .buttonStyle(.plain)
        .help("Show only clips with no keywords")
        .accessibilityLabel("No keywords, \(count == 1 ? "1 clip" : "\(count) clips")")
        .accessibilityValue(picked ? "on" : "off")
        .accessibilityAddTraits(picked ? [.isSelected] : [])
    }
}
