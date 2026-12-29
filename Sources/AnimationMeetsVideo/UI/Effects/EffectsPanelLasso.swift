import SwiftUI

/// A lasso dragged across the effects panel's lanes, in window coordinates.
/// Scrolled under it, the lanes take its start along.
struct KeyframeLasso: Equatable {
    var start: CGPoint
    var current: CGPoint
    /// Keyframes picked when it began, kept with Shift or Command.
    var kept: Set<LaneKeyframePicks.Key>
    /// Whether it began with Shift or Command, so a click doesn't let go.
    var adds: Bool
    /// Where the pointer is, which may be outside the lanes.
    var pointer: CGPoint
    /// Where it began across the lanes, in their own points
    /// (`LaneViewport`), and how far down the stack was scrolled then.
    var laneStart: Double
    var pressedY: CGFloat
    var stackOffset: CGFloat

    var rect: CGRect {
        CGRect(x: min(start.x, current.x), y: min(start.y, current.y), width: abs(start.x - current.x), height: abs(start.y - current.y))
    }

    /// Less than a few points of travel is a click.
    var isClick: Bool { rect.width < 4 && rect.height < 4 }
}

// Picking keyframes in the lanes with a lasso: a press in the lanes that
// isn't on a keyframe begins one, and a click there lets go of what is
// picked (see docs/effects.md, "Keyframes in the panel").
extension EffectsPanel {
    var keyframeLassoMonitor: LassoMonitor {
        let picks = state.keyframes
        return LassoMonitor(
            onDown: { point, flags in
                guard stackFrame.contains(point), lanes.column.contains(point.x), !lanes.isOnWideRow(point), !picks.isNearKeyframe(point) else { return false }
                let adds = SelectClick.lassoAdds(flags)
                keyframeLasso = KeyframeLasso(
                    start: point, current: point, kept: adds ? picks.picked.items : [], adds: adds, pointer: point,
                    laneStart: lanes.seconds(atX: point.x - lanes.column.lowerBound), pressedY: point.y, stackOffset: stackScroller.offset ?? 0
                )
                laneScroll.begin()
                picks.onMoved = { followKeyframeLasso() }
                return true
            },
            onDrag: { followKeyframeLasso(to: $0) },
            onUp: { _ in
                followKeyframeLasso()
                endKeyframeLassoScroll()
                guard let lasso = keyframeLasso else { return }
                keyframeLasso = nil
                if lasso.isClick, !lasso.adds { picks.clear() }
            }
        )
    }

    /// The lasso reaches to `pointer`, or with none, the lanes moved under
    /// it: picks what it covers, and scrolls the lanes across and the stack
    /// up and down at their edges, while there is more past them.
    private func followKeyframeLasso(to pointer: CGPoint? = nil) {
        guard var lasso = keyframeLasso else { return }
        if let pointer { lasso.pointer = pointer }
        let column = lanes.column
        lasso.start.x = column.lowerBound + lanes.x(of: lasso.laneStart)
        lasso.start.y = lasso.pressedY - (stackScroller.offset ?? 0) + lasso.stackOffset
        // A diamond at either end of the lanes is drawn half past it.
        lasso.current.x = lasso.pointer.x.clamped(between: column.lowerBound - Self.diamondReach, and: column.upperBound + Self.diamondReach)
        lasso.current.y = lasso.pointer.y.clamped(between: stackFrame.minY, and: max(stackFrame.minY, stackFrame.maxY))
        if keyframeLasso != lasso { keyframeLasso = lasso }
        guard !lasso.isClick else { return }
        state.keyframes.lasso(lasso.rect, keeping: lasso.kept)
        guard pointer != nil else { return }
        laneScroll.track(pointerX: lasso.pointer.x, from: { keyframeLasso?.start.x ?? lasso.start.x }) { followKeyframeLasso() }
        stackScroller.onScroll = { followKeyframeLasso() }
        stackScroller.dragMoved(toward: lasso.pointer.y < lasso.pressedY ? .top : .bottom)
    }

    private static var diamondReach: CGFloat { 6 }

    func endKeyframeLassoScroll() {
        laneScroll.end()
        stackScroller.end()
        stackScroller.onScroll = nil
        state.keyframes.onMoved = nil
    }

    /// What the lasso is drawn as, over the lanes.
    var keyframeLassoOverlay: some View {
        GeometryReader { proxy in
            if let lasso = keyframeLasso, !lasso.isClick {
                let origin = proxy.frame(in: .global).origin
                // Its start may be scrolled out of view.
                let column = lanes.column, reach = Self.diamondReach
                let rect = lasso.rect.intersection(CGRect(
                    x: column.lowerBound - reach, y: stackFrame.minY, width: column.upperBound - column.lowerBound + 2 * reach, height: stackFrame.height
                ))
                LassoRectangle(size: rect.size)
                    .offset(x: rect.minX - origin.x, y: rect.minY - origin.y)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
