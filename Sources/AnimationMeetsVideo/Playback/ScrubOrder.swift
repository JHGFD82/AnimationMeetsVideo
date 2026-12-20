import Foundation

/// Which pictures a fast scrub shows. They come from rough seeks, which
/// land near where they were sent and some time after, and from filmstrip
/// pictures standing in meanwhile, which may be seconds off. Shown as they
/// came, an older one after a newer one, the footage jumped back and forth
/// under a steady drag. So a picture replaces the one on screen only when
/// it is nearer the latest move, and not against the way the moves go
/// (docs/rendering.md, "Rough, then exact").
///
/// Times are seconds on the timeline.
struct ScrubOrder {
    /// The moment of the picture on screen; nil when it isn't known.
    private(set) var shown: Double?
    /// Where the latest move went.
    private(set) var target: Double?
    /// The way the moves go: 1 later, -1 earlier, 0 before any did.
    private var direction = 0.0

    /// Half of any frame, about: moments closer are the same picture.
    private static let same = 0.01

    mutating func noteMove(to target: Double) {
        if let last = self.target, target != last { direction = target > last ? 1 : -1 }
        self.target = target
    }

    mutating func noteShown(_ seconds: Double?) { shown = seconds }

    /// Whether a picture of `seconds` is to replace the one on screen.
    func takes(_ seconds: Double) -> Bool {
        guard let shown, let target else { return true }
        // As near: perhaps the same frame, sharper.
        guard abs(seconds - target) <= abs(shown - target) + Self.same else { return false }
        // The one on screen is ahead of the moves: it waits for them to
        // catch up, unless it is too far ahead to be a rough seek's.
        let ahead = (shown - target) * direction
        let goesBack = (shown - seconds) * direction > Self.same
        return !(goesBack && ahead > 0 && ahead <= ScrubPacing.farthest)
    }
}
