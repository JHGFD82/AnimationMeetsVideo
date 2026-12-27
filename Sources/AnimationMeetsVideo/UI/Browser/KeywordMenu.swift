import SwiftUI

/// The Keywords submenu of a clip's menu in the Assets tab: each keyword in
/// the project, checked when everything the menu acts on has it, to put
/// on or take off; then Edit Keywords… for new ones, and Remove All
/// Keywords. See docs/keywords.md.
struct KeywordMenu: View {
    /// Every keyword in the project, sorted, with how much of what the
    /// menu acts on has it.
    let keywords: [(name: String, coverage: KeywordCoverage)]
    let onSet: (String, Bool) -> Void
    let onEdit: () -> Void
    let onRemoveAll: () -> Void

    var body: some View {
        Menu("Keywords") {
            ForEach(keywords, id: \.name) { keyword in
                // On some: checking it puts it on the rest.
                Toggle(
                    keyword.coverage == .some ? "\(keyword.name) (on some)" : keyword.name,
                    isOn: Binding(get: { keyword.coverage == .all }, set: { onSet(keyword.name, $0) })
                )
            }
            if !keywords.isEmpty { Divider() }
            Button("Edit Keywords…", action: onEdit)
            if keywords.contains(where: { $0.coverage != .none }) {
                Button("Remove All Keywords", action: onRemoveAll)
            }
        }
    }
}
