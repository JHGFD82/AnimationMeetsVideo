import SwiftUI

/// The popover that edits the keywords of what is picked in the Assets tab:
/// a field to type new ones into (several at once, between commas), the
/// keywords already on them to take off, and the project's others to put
/// on with a click. See docs/keywords.md.
struct KeywordEditor: View {
    /// What the keywords go on: "Skate.mov", "Scene 3 of Skate.mov", "3 clips".
    let subject: String
    /// Every keyword in the project, sorted, with how much of what is
    /// picked has it.
    let keywords: [(name: String, coverage: KeywordCoverage)]
    let onAdd: ([String]) -> Void
    let onRemove: (String) -> Void

    @State private var draft = ""
    @FocusState private var fieldFocused: Bool

    private var applied: [(name: String, coverage: KeywordCoverage)] {
        keywords.filter { $0.coverage != .none }
    }

    /// The project's keywords not on all of what is picked, narrowed to
    /// what is being typed.
    private var suggestions: [String] {
        let typed = Keywords.parse(draft).last ?? ""
        return keywords.filter { $0.coverage == .none }.map(\.name)
            .filter { typed.isEmpty || $0.localizedStandardContains(typed) }
    }

    var body: some View {
        PopoverFrame(spacing: Design.Space.group) {
            Text("Keywords for \(subject)")
                .font(Design.Typeface.groupTitle)
                .foregroundStyle(Design.textPrimary)
                .lineLimit(2)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: Design.Space.tight) {
                TextField("New keywords", text: $draft, prompt: Text("Type a keyword, then Return"))
                    .textFieldStyle(.roundedBorder)
                    .focused($fieldFocused)
                    .onSubmit(add)
                    .accessibilityHint("Separate several keywords with commas")
                Text("Separate several with commas.")
                    .font(Design.Typeface.micro)
                    .foregroundStyle(Design.textTertiary)
            }
            if !applied.isEmpty {
                group("On these clips") {
                    ForEach(applied, id: \.name) { keyword in
                        appliedChip(keyword.name, coverage: keyword.coverage)
                    }
                }
            }
            if !suggestions.isEmpty {
                group(applied.isEmpty ? "In this project" : "Others in this project") {
                    ForEach(suggestions, id: \.self) { name in
                        Button {
                            onAdd([name])
                        } label: {
                            KeywordChip(name: name, symbol: "plus")
                        }
                        .buttonStyle(.plain)
                        .help("Add \u{201C}\(name)\u{201D}")
                        .accessibilityLabel("Add \(name)")
                    }
                }
            }
        }
        .onAppear { fieldFocused = true }
    }

    private func group(_ title: String, @ViewBuilder chips: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Design.Space.close) {
            Text(title)
                .font(Design.Typeface.micro)
                .foregroundStyle(Design.textSecondary)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.vertical) {
                FlowLayout { chips() }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 120)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// A keyword on what is picked: a click on one on only some of it puts
    /// it on the rest; the cross takes it off all of it.
    private func appliedChip(_ name: String, coverage: KeywordCoverage) -> some View {
        HStack(spacing: 0) {
            Button {
                if coverage == .some { onAdd([name]) }
            } label: {
                KeywordChip(name: name, look: coverage == .all ? .picked : .partial)
            }
            .buttonStyle(.plain)
            .help(coverage == .some ? "On some of these clips: click to add it to the rest" : "On every one of these clips")
            .accessibilityLabel(coverage == .some ? "\(name), on some of these clips" : name)
            .accessibilityHint(coverage == .some ? "Adds it to the rest" : "")
            Button {
                onRemove(name)
            } label: {
                Image(systemName: Design.Symbol.close)
                    .font(Design.Typeface.glyphTiny.weight(.bold))
            }
            .buttonStyle(.icon)
            .help("Remove \u{201C}\(name)\u{201D} from these clips")
            .accessibilityLabel("Remove \(name)")
        }
    }

    /// Return: what is typed goes on, and the field empties for the next.
    private func add() {
        let names = Keywords.parse(draft)
        guard !names.isEmpty else { return }
        onAdd(names)
        draft = ""
    }
}
