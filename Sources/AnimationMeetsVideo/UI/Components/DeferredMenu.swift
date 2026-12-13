import SwiftUI

/// A menu's items, worked out only when the menu is built: a context
/// menu's content is otherwise worked out each time its view is drawn,
/// which for every clip of a long list scrolling by was most of what
/// scrolling cost (a scene's menu reads all its video's scenes).
struct DeferredMenu<Content: View>: View {
    let content: () -> Content

    init(@ViewBuilder _ content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View { content() }
}
