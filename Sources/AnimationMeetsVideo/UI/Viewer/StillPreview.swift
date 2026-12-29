import SwiftUI

/// A still pointed at in the browser, as large as the viewer: its thumbnail
/// at once, then the picture itself.
struct StillPreview: View {
    let url: URL?

    @State private var loaded: (key: String, image: NSImage)?

    /// With how often files were swapped under their paths, so a picture of
    /// the file as it was is read again.
    private var key: String { "\(url?.path ?? "")|\(FrameThumbnails.generation)" }

    private var shown: NSImage? {
        if let loaded, loaded.key == key { return loaded.image }
        guard let url else { return nil }
        return FrameThumbnails.keptStill(url) ?? FrameThumbnails.nearestKept(url: url, time: .zero)?.image
    }

    var body: some View {
        ZStack {
            // Takes the room there is, with a picture or before there is one.
            Color.clear
            if let shown {
                Image(nsImage: shown)
                    .resizable()
                    .scaledToFit()
            }
        }
        .task(id: key) {
            let key = key
            guard let url, let image = await FrameThumbnails.viewedStill(url), !Task.isCancelled else { return }
            loaded = (key, image)
        }
    }
}
