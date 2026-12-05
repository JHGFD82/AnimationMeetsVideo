import AVFoundation
import CoreGraphics
import Observation

/// The shape of each file's pictures as shown, width over height, for
/// sizing its thumbnails: every thumbnail in the browser is the same
/// height and as wide as its footage's shape makes it (docs/browser.md,
/// "Filmstrips"). Worked out as the compositor does (`MediaTrackInfo`):
/// stretched to the shape of its pixels when they aren't square
/// (`PixelShape`), then turned by the track's transform, so a portrait
/// phone clip is narrow and a widescreen DVD's 720×480 is 16:9. Read once
/// a file, on
/// first asking; until then, and for a file without pictures, there is
/// no shape, and the browser draws 16:9.
@MainActor @Observable
final class FootageAspects {
    static let shared = FootageAspects()

    private(set) var ratios: [URL: CGFloat] = [:]
    /// Counts ratios learned and forgotten, for whoever keeps a layout
    /// worked out from them.
    private(set) var revision = 0
    @ObservationIgnored private var asked: Set<URL> = []

    /// The shape of `url`'s pictures, if read; asking for one not yet read
    /// starts reading it.
    func ratio(of url: URL?) -> CGFloat? {
        guard let url else { return nil }
        if let known = ratios[url] { return known }
        if asked.insert(url).inserted {
            // Not during the redraw that asked: it would change what the
            // redraw is reading.
            Task { @MainActor in
                guard let ratio = await Self.read(url), self.asked.contains(url) else { return }
                self.ratios[url] = ratio
                self.revision += 1
            }
        }
        return nil
    }

    /// Forgets every shape, for when a file was swapped under its path.
    func invalidate() {
        asked = []
        guard !ratios.isEmpty else { return }
        ratios = [:]
        revision += 1
    }

    /// Width over height of a picture of `size` turned by `transform`; nil
    /// for an empty one.
    nonisolated static func ratio(of size: CGSize, transform: CGAffineTransform = .identity) -> CGFloat? {
        let shown = CGRect(origin: .zero, size: size).applying(transform)
        guard shown.width > 0, shown.height > 0 else { return nil }
        return shown.width / shown.height
    }

    private nonisolated static func read(_ url: URL) async -> CGFloat? {
        let asset = MediaFile.asset(at: url)
        guard let video = try? await asset.loadTracks(withMediaType: .video).first,
              let natural = try? await video.load(.naturalSize),
              let preferred = try? await video.load(.preferredTransform)
        else { return nil }
        let format = try? await video.load(.formatDescriptions).first
        let shape = format.flatMap(PixelShape.init)
        let stored = shape?.stored ?? natural
        return ratio(of: stored, transform: (shape?.stretch ?? .identity).concatenating(preferred))
    }
}
