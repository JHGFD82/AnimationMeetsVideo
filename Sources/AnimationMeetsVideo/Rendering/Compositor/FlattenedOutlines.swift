import CoreGraphics
import Foundation

/// The outlines combined shapes came to, so that the same shapes are cut
/// and joined once and not again for every frame they stay as they are
/// (docs/shape-designer.md, "Combining"). Kept by what the shapes are at the
/// moment drawn: one that is edited or keyframed has another outline, and
/// nothing has to be told or thrown away. Shared by the viewer, exports and
/// everything else that draws, on any thread.
enum FlattenedOutlines {
    private final class Kept {
        let path: CGPath
        init(_ path: CGPath) { self.path = path }
    }

    // `NSCache` locks itself.
    nonisolated(unsafe) private static let cache: NSCache<NSString, Kept> = {
        let cache = NSCache<NSString, Kept>()
        cache.countLimit = 256
        return cache
    }()

    /// The outline kept for `key`, or the one `make` works out.
    static func path(for key: String, _ make: () -> CGPath) -> CGPath {
        if let kept = cache.object(forKey: key as NSString) { return kept.path }
        // A copy, which nothing can add to.
        let made = make()
        let path = made.copy() ?? made
        cache.setObject(Kept(path), forKey: key as NSString)
        return path
    }
}
