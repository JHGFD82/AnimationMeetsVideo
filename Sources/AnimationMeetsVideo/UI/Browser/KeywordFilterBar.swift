import SwiftUI

/// Over the Clips tab's list: a field searching names and keywords, and
/// the tag button that opens the keyword list (`KeywordShelf`) under it.
/// While the filter shows only some clips, it says which keywords it
/// shows (each a click to drop), whether clips need all of them or any,
/// and how many clips are shown. The keyword editor for what is picked
/// (⌘K, Edit Keywords…) opens from the search field. See docs/keywords.md.
struct KeywordFilterBar<Editor: View>: View {
    @Binding var filter: KeywordFilter
    /// Every keyword in the project, sorted.
    let names: [String]
    let shownCount: Int
    let totalCount: Int
    /// Whether the keyword list is open.
    @Binding var showsKeywords: Bool
    /// Whether the keyword editor is open, for what is picked.
    @Binding var isEditing: Bool
    @ViewBuilder let editor: () -> Editor

    /// The keywords the filter shows clips with, as the project spells them.
    private var picked: [String] { names.filter(filter.isPicked) }

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.close) {
            HStack(spacing: Design.Space.close) {
                searchField
                    .popover(isPresented: $isEditing, arrowEdge: .bottom, content: editor)
                Toggle(isOn: $showsKeywords) {
                    Image(systemName: showsKeywords ? "tag.fill" : "tag")
                }
                .toggleStyle(.icon)
                .help(showsKeywords ? "Hide the keywords" : "Show the keywords: make them, filter by them, drag them onto clips")
                .accessibilityLabel("Keywords")
                .accessibilityValue(showsKeywords ? "on" : "off")
            }
            if !picked.isEmpty || filter.showsUntagged {
                FlowLayout {
                    ForEach(picked, id: \.self) { name in
                        Button {
                            filter.toggle(name)
                        } label: {
                            KeywordChip(name: name, look: .picked, symbol: Design.Symbol.close)
                        }
                        .buttonStyle(.plain)
                        .help("Stop filtering by \u{201C}\(name)\u{201D}")
                        .accessibilityLabel("Stop filtering by \(name)")
                    }
                    if filter.showsUntagged {
                        Button {
                            filter.toggleUntagged()
                        } label: {
                            KeywordChip(name: "No keywords", look: .picked, symbol: Design.Symbol.close, isNeutral: true)
                        }
                        .buttonStyle(.plain)
                        .help("Stop showing only clips with no keywords")
                        .accessibilityLabel("Stop showing only clips with no keywords")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if picked.count > 1 {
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
}
