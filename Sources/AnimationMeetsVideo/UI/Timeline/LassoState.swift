import SwiftUI

/// Clips and sections picked together.
struct TimelinePicks: Equatable {
    var clips: Set<UUID> = []
    var sections: Set<UUID> = []

    func union(_ other: TimelinePicks) -> TimelinePicks {
        TimelinePicks(clips: clips.union(other.clips), sections: sections.union(other.sections))
    }
}

/// A lasso being dragged across the tracks, in window coordinates (the
/// layers' frames are recorded in those, see `TimelineGeometryStore`).
/// Scrolled under it, the tracks take its start along (`TimelineView.place`).
struct LassoDrag: Equatable {
    var start: CGPoint
    var current: CGPoint
    /// What was already picked when it began, kept when Shift was held.
    var kept = TimelinePicks()
    /// What was picked together when it began, which Escape puts back.
    var before = TimelinePicks()
    /// Where it began: the time, the height in the window, and the area,
    /// nil in the sections' lane.
    var startSeconds: Double = 0
    var pressedY: CGFloat = 0
    var startArea: LayerKind?
    /// How far down each area was scrolled then.
    var offsets: [LayerKind: CGFloat] = [:]
    /// Where the pointer is, which may be outside the tracks.
    var pointer = CGPoint.zero

    var rect: CGRect {
        CGRect(
            x: min(start.x, current.x), y: min(start.y, current.y),
            width: abs(start.x - current.x), height: abs(start.y - current.y)
        )
    }

    /// Less than a few points of travel is a click.
    var isClick: Bool { rect.width < 4 && rect.height < 4 }
}

/// A press in the tracks that no clip takes, from when the button goes
/// down until its lasso has faded: whether it is a lasso, and what it does
/// if it comes up as a click. The timeline says what a lasso covers and
/// carries out what comes of it (`TimelineLasso`); this keeps where the
/// press is at.
@MainActor
@Observable
final class LassoState {
    /// The lasso being dragged across the tracks, or fading out.
    private(set) var drag: LassoDrag?
    /// Whether the lasso, let go, is fading out.
    private(set) var isFading = false
    /// Escape during the lasso, which puts the selection back.
    @ObservationIgnored private let escape = EscapableDrag()
    /// Where the press moves the playhead if it comes up as a click.
    @ObservationIgnored private var playheadClick: CGPoint?
    /// Where the press, with no lasso to begin, lets go of what is
    /// selected if it comes up as a click.
    @ObservationIgnored private var emptyClick: CGPoint?

    /// What a press that came up does.
    struct Click: Equatable {
        /// Where it moves the playhead.
        var playhead: CGPoint?
        var clearsSelection = false
    }

    /// How far a press may move and still be a click, in points: past it, a
    /// clip begins to move.
    private static let slip: CGFloat = 3

    /// The lasso while it still follows the pointer.
    var followed: LassoDrag? { isFading ? nil : drag }

    /// The button went down at `point`.
    func press(at point: CGPoint, movesPlayhead: Bool, clearsSelection: Bool = false) {
        playheadClick = movesPlayhead ? point : nil
        emptyClick = clearsSelection ? point : nil
    }

    /// The press is a lasso's. `onEscape` is given the lasso as it was.
    func begin(_ drag: LassoDrag, onEscape: @escaping (LassoDrag) -> Void) {
        isFading = false
        self.drag = drag
        _ = escape.follow { [weak self] in
            guard let self, let cancelled = self.drag else { return }
            self.drag = nil
            playheadClick = nil
            onEscape(cancelled)
        }
    }

    /// The press moved, which a click hardly does.
    func moved(to point: CGPoint) {
        func isOff(_ start: CGPoint?) -> Bool { start.map { hypot(point.x - $0.x, point.y - $0.y) >= Self.slip } ?? false }
        if isOff(playheadClick) { playheadClick = nil }
        if isOff(emptyClick) { emptyClick = nil }
    }

    /// The lasso reaches elsewhere.
    func follow(_ next: LassoDrag) {
        if drag != nil, drag != next { drag = next }
    }

    /// The button came up at `point`. The lasso is left to be let go.
    func release(at point: CGPoint) -> Click {
        escape.end()
        defer { (playheadClick, emptyClick) = (nil, nil) }
        moved(to: point)
        return Click(playhead: playheadClick, clearsSelection: emptyClick != nil)
    }

    /// The lasso is gone at once.
    func drop() { drag = nil }

    /// Lets the lasso go: its rectangle stays where it was while it fades,
    /// then it is gone.
    func fade() {
        guard let released = drag else { return }
        withAnimation(Design.Motion.respecting(Design.Motion.fade)) { isFading = true }
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard drag == released else { return }
            drag = nil
            isFading = false
        }
    }
}

/// The lasso as it is drawn, over the tracks. A view of its own, so that
/// dragging one redraws only it.
struct LassoOverlay: View {
    let lasso: LassoState

    var body: some View {
        GeometryReader { proxy in
            if let drag = lasso.drag, !drag.isClick {
                let origin = proxy.frame(in: .global).origin
                let rect = drag.rect
                LassoRectangle(size: rect.size)
                    .opacity(lasso.isFading ? 0 : 1)
                    .offset(x: rect.minX - origin.x, y: rect.minY - origin.y)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
