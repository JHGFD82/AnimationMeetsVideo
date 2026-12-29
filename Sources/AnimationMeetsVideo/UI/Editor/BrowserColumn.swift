import SwiftUI

/// The project window's library, left of the viewer, as wide as it was
/// dragged.
struct BrowserColumn<Library: View>: View {
    let activePanel: ActivePanel
    /// How wide the window is, which the browser takes a share of at most.
    let available: CGFloat
    @ViewBuilder let library: () -> Library

    @AppStorage(Preferences.browserWidth) private var width = 260.0

    private var minWidth: CGFloat { 200 }
    private var maxWidth: CGFloat { available * 0.4 }

    var body: some View {
        library()
            .frame(width: CGFloat(PanelResizeHandle.clamped(width, min: minWidth, max: maxWidth)))
            .editorPanel(.browser, activePanel)
            .overlay(alignment: .trailing) {
                PanelResizeHandle(
                    width: $width, minWidth: minWidth, maxWidth: maxWidth, edge: .trailing, help: "Drag to resize the browser"
                )
            }
    }
}
