import CoreMedia
import SwiftUI

/// The clips of the page the timeline turns to next while it plays
/// (`TimelineView.page(to:)`), built a few at a time before it is turned.
/// Rows build only the clips in view, so a turn built a whole view of them
/// at once, for up to a fifth of a second on the main thread, which the
/// picture waited out. See docs/timeline.md, "Playhead".
///
/// `LayerClipRow` and `LinkedAudioLane` read it, so a step of it draws only
/// them again.
@MainActor
@Observable
final class TimelinePageAhead {
    /// How much of the next page is built. All in the tracks' own
    /// (unscrolled) coordinates at `pixelsPerSecond`.
    struct Built: Equatable {
        var pixelsPerSecond: CGFloat
        /// What the view will show, once turned.
        var page: ClosedRange<CGFloat>
        /// Clips starting before this are built.
        var limit: CGFloat
    }

    private(set) var built: Built?

    /// What is built past a view of `visibleX`; nil once that page is
    /// turned to, or the timeline scrolled or zoomed away from it.
    func past(_ visibleX: ClosedRange<CGFloat>, pixelsPerSecond: CGFloat) -> Built? {
        guard let built, built.pixelsPerSecond == pixelsPerSecond,
              visibleX.lowerBound < built.page.lowerBound, built.page.lowerBound < visibleX.upperBound
        else { return nil }
        return built
    }

    func clear() {
        if built != nil { built = nil }
    }

    /// How often some are built, in seconds.
    nonisolated static let interval = 0.1
    /// The fewest built at a time.
    nonisolated static let fewest = 2
    /// How much of the time until the turn may be used: it may come early,
    /// at an edit or a seek.
    nonisolated static let share = 0.7

    /// The limits to go through, one an interval: `starts` are where the
    /// next page's clips begin, and `seconds` how long it is until it is
    /// turned to.
    nonisolated static func limits(starts: [CGFloat], seconds: Double) -> [CGFloat] {
        let steps = max(1, Int(seconds * share / interval))
        let sorted = starts.sorted()
        let each = max(fewest, (sorted.count + steps - 1) / steps)
        return stride(from: 0, to: sorted.count, by: each).map { sorted[min($0 + each, sorted.count) - 1] }
    }

    /// Builds the page after `viewport` step by step, until it is all built
    /// or the task is cancelled.
    func build(after viewport: TimelineViewport, of timeline: Timeline, playing seconds: Double) async {
        let page = viewport.nextPage, scale = viewport.pixelsPerSecond, seen = viewport.visibleContentX.upperBound + LayerClipRow.cullMargin
        guard page.lowerBound > viewport.visibleContentX.lowerBound else { return }
        let starts = timeline.layers.lazy.flatMap(\.clips).compactMap { clip -> CGFloat? in
            let start = CGFloat(clip.startOffset.seconds) * scale
            // Those too narrow for a block of their own are drawn together.
            guard start > seen, start <= page.upperBound + LayerClipRow.cullMargin, !LayerClipRow.isNarrow(clip, pixelsPerSecond: scale) else { return nil }
            return start
        }
        // Begun again after an edit, it goes on from what is built.
        let reached = built.map { $0.page == page && $0.pixelsPerSecond == scale ? $0.limit : -.infinity } ?? -.infinity
        for limit in Self.limits(starts: starts.filter { $0 > reached }, seconds: seconds) {
            try? await Task.sleep(for: .seconds(Self.interval))
            guard !Task.isCancelled else { return }
            built = Built(pixelsPerSecond: scale, page: page, limit: limit)
        }
    }
}

/// Has the next page built while the timeline plays and the view follows
/// the playhead: a view of its own, since it reads what playing changes.
struct TimelinePageBuilder: View {
    let ahead: TimelinePageAhead
    let playback: PlaybackModel?
    let timeline: Timeline
    /// Nil while the view doesn't turn pages.
    let viewport: TimelineViewport?

    private struct Key: Equatable {
        var viewport: TimelineViewport?
        var isPlaying: Bool
        /// Changes as the timeline's length and clips do.
        var clips: Int
        var end: CMTime
    }

    var body: some View {
        let isPlaying = playback?.isPlaying == true
        Color.clear
            .frame(width: 0, height: 0)
            .task(id: Key(viewport: viewport, isPlaying: isPlaying, clips: timeline.layers.reduce(0) { $0 + $1.clips.count }, end: timeline.duration)) {
                guard isPlaying, let viewport, let player = playback?.player, player.rate >= 0 else { return ahead.clear() }
                let left = viewport.visibleSeconds.upperBound - player.currentTime().seconds
                guard left.isFinite, left > 0 else { return }
                // 0 while it is still starting.
                await ahead.build(after: viewport, of: timeline, playing: left / Double(player.rate > 0 ? player.rate : 1))
            }
            .accessibilityHidden(true)
    }
}
