import SwiftUI

/// The Assets tab's keyword list, opened by the tag button over the clips:
/// every keyword in the project, those on no clip yet included, with how
/// many clips have each. + makes a new one. A click on a keyword shows
/// only the clips with it; a keyword dragged onto a clip's filmstrip goes
/// on all of the clip, or on the range picked in it. Each has a button to
/// delete it. See docs/keywords.md.
struct KeywordShelf: View {
    /// Every keyword in the project, sorted.
    let names: [String]
    /// How many clips listed have each, by `Keywords.key`; "" for none.
    let counts: [String: Int]
    @Binding var filter: KeywordFilter
    /// Whether clips are picked to put a keyword on without dragging.
    let canApply: Bool
    let onCreate: ([String]) -> Void
    let onApply: (String) -> Void
    let onRename: (String, String) -> Void
    let onRemoveFromClips: (String) -> Void
    let onDelete: (String) -> Void

    @State private var adding = false
    @State private var draft = ""
    @FocusState private var fieldFocused: Bool
    @State private var renaming: String?
    @State private var renameDraft = ""

    private static var listMaxHeight: CGFloat { 168 }

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.close) {
            HStack {
                Text("Keywords")
                    .font(Design.Typeface.groupTitle)
                    .foregroundStyle(Design.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    adding = true
                    fieldFocused = true
                } label: {
                    Image(systemName: Design.Symbol.add)
                }
                .buttonStyle(.icon)
                .help("New keyword")
                .accessibilityLabel("New Keyword")
            }
            if adding {
                TextField("New keyword", text: $draft, prompt: Text("New keyword, then Return"))
                    .textFieldStyle(.roundedBorder)
                    .font(Design.Typeface.label)
                    .focused($fieldFocused)
                    .onSubmit(create)
                    .onExitCommand(perform: endAdding)
                    .onChange(of: fieldFocused) { _, focused in if !focused, draft.isEmpty { adding = false } }
                    .accessibilityHint("Separate several keywords with commas")
            }
            if names.isEmpty {
                Text("No keywords yet. Add one with +, then drag it onto clips.")
                    .font(Design.Typeface.micro)
                    .foregroundStyle(Design.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                list
                Text("Click a keyword to show only its clips. Drag it onto a clip to tag the clip, or the range picked in it.")
                    .font(Design.Typeface.micro)
                    .foregroundStyle(Design.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, Design.Space.group - 2)
        .padding(.vertical, Design.Space.step)
        .background(Design.Surface.raised.color)
        .alert("Rename Keyword", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameDraft)
            Button("Rename") {
                if let renaming { onRename(renaming, renameDraft) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every clip with \u{201C}\(renaming ?? "")\u{201D} takes the new name. A name already used joins the two.")
        }
    }

    private var list: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(names, id: \.self) { name in
                    row(name)
                }
                if (counts[""] ?? 0) > 0 || filter.showsUntagged {
                    untaggedRow
                }
            }
        }
        .frame(maxHeight: Self.listMaxHeight)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ name: String) -> some View {
        let picked = filter.isPicked(name)
        let count = counts[Keywords.key(name)] ?? 0
        return HStack(spacing: Design.Space.close) {
            // The tag and the room after it: click to filter, drag to tag.
            HStack(spacing: Design.Space.close) {
                KeywordChip(name: name, look: picked ? .picked : .plain)
                Spacer(minLength: 0)
                Text("\(count)")
                    .font(Design.Typeface.numericMicro)
                    .foregroundStyle(Design.textTertiary)
            }
            .overlay {
                KeywordDragSource(name: name, onClick: { filter.toggle(name) }, image: { Self.dragImage(name) })
            }
            Button {
                onDelete(name)
            } label: {
                Image(systemName: Design.Symbol.remove)
            }
            .buttonStyle(.icon)
            .help(count > 0 ? "Delete \u{201C}\(name)\u{201D} and take it off its clips" : "Delete \u{201C}\(name)\u{201D}")
            .accessibilityLabel("Delete \(name)")
        }
        .padding(.vertical, 1)
        .contextMenu { menu(name, count: count) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name), \(count == 1 ? "1 clip" : "\(count) clips")")
        .accessibilityValue(picked ? "showing only its clips" : "")
        .accessibilityAddTraits(picked ? [.isSelected, .isButton] : .isButton)
        .accessibilityHint("Shows only clips with it")
        .accessibilityAction { filter.toggle(name) }
        .accessibilityAction(named: "Add to Selected Clips") { apply(name) }
        .accessibilityAction(named: "Rename Keyword") { rename(name) }
        .accessibilityAction(named: "Remove from All Clips") { onRemoveFromClips(name) }
        .accessibilityAction(named: "Delete Keyword") { onDelete(name) }
    }

    @ViewBuilder
    private func menu(_ name: String, count: Int) -> some View {
        Button(filter.isPicked(name) ? "Stop Showing Only Its Clips" : "Show Only Its Clips") { filter.toggle(name) }
        Button("Add to Selected Clips") { apply(name) }
            .disabled(!canApply)
        Divider()
        Button("Rename Keyword…") { rename(name) }
        Button("Remove from All Clips") { onRemoveFromClips(name) }
            .disabled(count == 0)
        Button("Delete Keyword") { onDelete(name) }
    }

    private var untaggedRow: some View {
        let picked = filter.showsUntagged
        let count = counts[""] ?? 0
        return HStack(spacing: Design.Space.close) {
            Button {
                filter.toggleUntagged()
            } label: {
                HStack(spacing: Design.Space.close) {
                    KeywordChip(name: "No keywords", look: picked ? .picked : .plain, isNeutral: true)
                    Spacer(minLength: 0)
                    Text("\(count)")
                        .font(Design.Typeface.numericMicro)
                        .foregroundStyle(Design.textTertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show only clips with no keywords")
            .accessibilityLabel("No keywords, \(count == 1 ? "1 clip" : "\(count) clips")")
            .accessibilityValue(picked ? "showing only those clips" : "")
            .accessibilityAddTraits(picked ? [.isSelected] : [])
            // Room where the keywords have their delete button, so the
            // counts line up.
            Button {} label: { Image(systemName: Design.Symbol.remove) }
                .buttonStyle(.icon)
                .hidden()
                .accessibilityHidden(true)
        }
        .padding(.vertical, 1)
    }

    private func apply(_ name: String) {
        guard canApply else {
            RefusalNotice.shared.tell("Select clips, scenes or a range in the browser to give them \u{201C}\(name)\u{201D}, or drag it onto a clip.")
            return
        }
        onApply(name)
    }

    private func rename(_ name: String) {
        renameDraft = name
        renaming = name
    }

    private func create() {
        let names = Keywords.parse(draft)
        guard !names.isEmpty else {
            endAdding()
            return
        }
        onCreate(names)
        endAdding()
    }

    private func endAdding() {
        draft = ""
        adding = false
    }

    /// The tag a dragged keyword shows under the pointer.
    @MainActor
    private static func dragImage(_ name: String) -> NSImage? {
        let renderer = ImageRenderer(content: KeywordChip(name: name, look: .picked).environment(\.colorScheme, .dark))
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
        return renderer.nsImage
    }
}
