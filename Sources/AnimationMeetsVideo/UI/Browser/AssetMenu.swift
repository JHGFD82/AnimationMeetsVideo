import SwiftUI

/// The Asset menu: what the right-click menu of the footage picked in the
/// Assets tab has, in the menu bar in place of Clip while the browser is the
/// active panel. Equal to another for the same clips as they are, so it is
/// built again only when they change; what it does reads the project as it
/// runs.
struct AssetMenu: Equatable {
    var state: [AnyHashable]
    /// For what is picked; nil with nothing picked.
    var items: (() -> AnyView)?

    nonisolated static func == (lhs: AssetMenu, rhs: AssetMenu) -> Bool {
        lhs.state == rhs.state
    }
}

private struct AssetMenuKey: FocusedValueKey { typealias Value = AssetMenu }

extension FocusedValues {
    /// The Assets tab's, while it is showing and no designer is over it.
    var assetMenu: AssetMenu? {
        get { self[AssetMenuKey.self] }
        set { self[AssetMenuKey.self] = newValue }
    }
}

struct AssetMenuItems: View {
    let menu: AssetMenu

    var body: some View {
        if let items = menu.items {
            items()
        } else {
            // To be found: a click on a clip brings the rest.
            Button("Add to Timeline") {}.disabled(true)
            Button("Add to Clip Bin") {}.disabled(true)
            Button("Find All") {}.disabled(true)
            Button("Rename") {}.disabled(true)
        }
    }
}
