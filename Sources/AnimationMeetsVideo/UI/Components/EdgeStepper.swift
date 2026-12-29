import CoreGraphics

/// Scrolls a view along one axis while a drag holds the pointer near either
/// end of it: the deeper into the end the faster, until the view has no more
/// to show, the pointer moves away, or the drag ends. The timeline's tracks
/// and the graphs share it; scroll views have `EdgeAutoScroll`.
@MainActor
final class EdgeStepper {
    /// How close to an end, in points, the pointer starts scrolling.
    static let edgeWidth: CGFloat = 36
    /// The most it scrolls in one step, at the very end or past it.
    static let maximumStep: CGFloat = 24

    private struct Drag {
        var position: CGFloat
        var start: (() -> CGFloat)?
        var span: () -> ClosedRange<CGFloat>
        var scroll: (CGFloat) -> CGFloat
        var onScroll: () -> Void
    }

    private var drag: Drag?
    private var task: Task<Void, Never>?

    /// The pointer is at `position`, in the coordinates of `span`, the
    /// visible part. Near an end this keeps scrolling by `scroll`, which
    /// returns how far the view really went, calling `onScroll` after each
    /// step. `start` is where a lasso began, scrolled along with the view:
    /// it only scrolls the way the lasso is drawn from there, so that one
    /// begun beside an end doesn't set off at once.
    func track(
        _ position: CGFloat, from start: (() -> CGFloat)? = nil, in span: @escaping () -> ClosedRange<CGFloat>,
        by scroll: @escaping (CGFloat) -> CGFloat, onScroll: @escaping () -> Void
    ) {
        drag = Drag(position: position, start: start, span: span, scroll: scroll, onScroll: onScroll)
        guard task == nil, step() != 0 else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let wanted = self.step()
                guard wanted != 0, let drag = self.drag, drag.scroll(wanted) != 0 else { break }
                drag.onScroll()
                try? await Task.sleep(for: .milliseconds(16))
            }
            // One cancelled may have another after it already.
            if !Task.isCancelled { self?.task = nil }
        }
    }

    /// Ends the drag and stops scrolling.
    func end() {
        task?.cancel()
        task = nil
        drag = nil
    }

    /// How far to scroll this step: zero away from the ends, negative near
    /// the lower one.
    private func step() -> CGFloat {
        guard let drag else { return 0 }
        return Self.step(at: drag.position, from: drag.start?(), in: drag.span())
    }

    static func step(at position: CGFloat, from start: CGFloat? = nil, in span: ClosedRange<CGFloat>) -> CGFloat {
        guard span.upperBound - span.lowerBound > edgeWidth * 3 else { return 0 }
        let intoLower = span.lowerBound + edgeWidth - position
        let intoUpper = position - (span.upperBound - edgeWidth)
        if intoLower > 0, position < start ?? .infinity { return -maximumStep * min(1, intoLower / edgeWidth) }
        if intoUpper > 0, position > start ?? -.infinity { return maximumStep * min(1, intoUpper / edgeWidth) }
        return 0
    }
}
