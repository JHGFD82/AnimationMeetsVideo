import CoreGraphics
import CoreMedia
import SwiftUI

/// What a graph editor shows: how far it is zoomed and scrolled each way,
/// which components are drawn, and whether they share one value scale.
/// Kept by the graph while its panel is open.
struct KeyframeGraphViewport: Equatable {
    /// The seconds shown across, in the parameter's time; nil fits the
    /// keyframes.
    var times: ClosedRange<Double>?
    /// How many times closer than fitted the values are drawn.
    var valueZoom = 1.0
    /// How far the values are scrolled, in fitted heights: 0.5 is half the
    /// fitted range up.
    var valuePan = 0.0
    /// Components not drawn (Position's y, say).
    var hidden: Set<Int> = []
    /// Whether each component is drawn on a scale of its own, so a small
    /// move of one isn't flattened by a large one of another.
    var separateScales = false

    static let valueZooms = 0.25...1000.0
    /// The fewest frames across when zoomed all the way in.
    static let fewestFrames = 4.0

    /// The time shown across: `times`, or `fit`, kept inside `span`.
    func shownTimes(fit: ClosedRange<Double>, span: ClosedRange<Double>) -> ClosedRange<Double> {
        Self.clamped(times ?? fit, to: span)
    }

    /// Zooms time in by `factor` (above 1 shows less), keeping `anchor`
    /// where it is on screen, no closer than `fewestFrames` and no further
    /// out than `span`.
    mutating func zoomTimes(by factor: Double, around anchor: Double, fit: ClosedRange<Double>, span: ClosedRange<Double>, frame: Double) {
        let shown = shownTimes(fit: fit, span: span)
        let length = shown.upperBound - shown.lowerBound
        let shortest = min(Self.fewestFrames * frame, span.upperBound - span.lowerBound)
        let newLength = (length / factor).clamped(between: shortest, and: span.upperBound - span.lowerBound)
        let fraction = length > 0 ? (anchor - shown.lowerBound) / length : 0.5
        let start = anchor - fraction * newLength
        times = Self.clamped(start...(start + newLength), to: span)
    }

    /// How many times closer than `span` time is shown, for its slider.
    func timeZoom(fit: ClosedRange<Double>, span: ClosedRange<Double>) -> Double {
        let shown = shownTimes(fit: fit, span: span)
        let length = shown.upperBound - shown.lowerBound
        return length > 0 ? (span.upperBound - span.lowerBound) / length : 1
    }

    /// The time zooms `zoomTimes` reaches: all of `span` to `fewestFrames`.
    static func timeZooms(span: ClosedRange<Double>, frame: Double) -> ClosedRange<Double> {
        let length = span.upperBound - span.lowerBound
        let shortest = min(fewestFrames * frame, length)
        return 1...max(shortest > 0 ? length / shortest : 1, 1)
    }

    /// Scrolls time by `seconds`, inside `span`.
    mutating func panTimes(by seconds: Double, fit: ClosedRange<Double>, span: ClosedRange<Double>) {
        let shown = shownTimes(fit: fit, span: span)
        times = Self.clamped((shown.lowerBound + seconds)...(shown.upperBound + seconds), to: span)
    }

    /// Zooms values in by `factor`, keeping the value `fraction` up the
    /// plot (0 the bottom, 1 the top) where it is.
    mutating func zoomValues(by factor: Double, around fraction: Double) {
        let zoom = (valueZoom * factor).clamped(between: Self.valueZooms.lowerBound, and: Self.valueZooms.upperBound)
        valuePan += (fraction - 0.5) * (1 / valueZoom - 1 / zoom)
        valueZoom = zoom
    }

    /// The values shown for a component fitted to `fit`.
    func shownValues(fit: ClosedRange<Double>) -> ClosedRange<Double> {
        let length = fit.upperBound - fit.lowerBound
        let center = (fit.lowerBound + fit.upperBound) / 2 + valuePan * length
        let half = length / valueZoom / 2
        return (center - half)...(center + half)
    }

    /// `range` moved, and shortened only if it must be, to lie inside
    /// `span`.
    static func clamped(_ range: ClosedRange<Double>, to span: ClosedRange<Double>) -> ClosedRange<Double> {
        let length = min(range.upperBound - range.lowerBound, span.upperBound - span.lowerBound)
        let start = range.lowerBound.clamped(between: span.lowerBound, and: span.upperBound - length)
        return start...(start + length)
    }
}

/// Where a parameter's graph draws things: the parameter's time across, each
/// component's shown value up.
///
/// With a `warp` (a retimed clip shown in timeline time), times are still
/// the keys' own seconds, but they are spaced across as the timeline
/// plays them: `x(_:)` and `seconds(atX:)` go through the warp, so what
/// draws, hit-tests and drags in key seconds needn't know.
struct KeyframeGraphLayout: Equatable {
    /// The shown times, in the keys' own seconds.
    var times: ClosedRange<Double> {
        didSet { shownDisplay = Self.display(times, warp) }
    }
    /// One range of shown values per component; all the same unless the
    /// viewport separates them.
    var values: [ClosedRange<Double>]
    var plot: CGRect
    var warp: GraphTimeWarp? {
        didSet { shownDisplay = Self.display(times, warp) }
    }
    /// `times` through the warp, worked out once.
    private var shownDisplay: ClosedRange<Double>

    static let insets = EdgeInsets(top: 12, leading: 52, bottom: 20, trailing: 14)

    init(times: ClosedRange<Double>, values: [ClosedRange<Double>], plot: CGRect, warp: GraphTimeWarp? = nil) {
        self.times = times
        self.values = values
        self.plot = plot
        self.warp = warp
        shownDisplay = Self.display(times, warp)
    }

    private static func display(_ times: ClosedRange<Double>, _ warp: GraphTimeWarp?) -> ClosedRange<Double> {
        guard let warp else { return times }
        let a = warp.display(times.lowerBound), b = warp.display(times.upperBound)
        return min(a, b)...max(a, b, min(a, b) + 1e-9)
    }

    /// Whether a line in the keys' time is bent on screen, so a linear
    /// blend must be sampled rather than drawn straight.
    var bendsLines: Bool { warp.map { !$0.isLinear } ?? false }

    /// Lays `value` (shown with `offset` added) out in `size` as `viewport`
    /// says, time going no further than `span`, the parameter's own: a
    /// clip's trimmed range, padded a little so points at its ends show.
    /// Given `times`, it shows those instead: a graph linked with others
    /// shows their shared times, which may reach past its span, and a
    /// graph that already has its shown times saves working them out.
    /// `fitValues`, given, fits the values to a set of components in place
    /// of `Self.fitValues`, so a graph can keep the fits between redraws.
    init(_ value: AnimatedValue<ComponentValue>, offset: [Double], size: CGSize, viewport: KeyframeGraphViewport,
         span: ClosedRange<Double>, frame: Double, times shownTimes: ClosedRange<Double>? = nil,
         fitValues: ((_ components: [Int]) -> ClosedRange<Double>)? = nil, warp: GraphTimeWarp? = nil) {
        let insets = Self.insets
        plot = CGRect(
            x: insets.leading, y: insets.top,
            width: max(1, size.width - insets.leading - insets.trailing),
            height: max(1, size.height - insets.top - insets.bottom)
        )
        let times: ClosedRange<Double>
        if let shownTimes {
            times = shownTimes
        } else {
            let padded = Self.padded(span)
            times = viewport.shownTimes(fit: Self.fitTimes(value, span: padded, frame: frame), span: padded)
        }
        self.times = times
        self.warp = warp
        shownDisplay = Self.display(times, warp)
        let count = value.value.values.count
        let shown = (0..<count).filter { !viewport.hidden.contains($0) }
        let fitValues = fitValues ?? { Self.fitValues(value, offset: offset, components: $0) }
        if viewport.separateScales {
            values = (0..<count).map { viewport.shownValues(fit: fitValues([$0])) }
        } else {
            let fit = fitValues(shown.isEmpty ? Array(0..<count) : shown)
            values = Array(repeating: viewport.shownValues(fit: fit), count: count)
        }
    }

    /// The parameter's span with a little room past each end.
    static func padded(_ span: ClosedRange<Double>) -> ClosedRange<Double> {
        let pad = max((span.upperBound - span.lowerBound) * 0.04, 0.05)
        return (span.lowerBound - pad)...(span.upperBound + pad)
    }

    /// The keyframes' span with room either side, at least a second.
    static func fitTimes(_ value: AnimatedValue<ComponentValue>, span: ClosedRange<Double>, frame: Double) -> ClosedRange<Double> {
        let keyTimes = value.keyframes.map(\.time.seconds)
        var start = keyTimes.first ?? span.lowerBound, end = keyTimes.last ?? span.upperBound
        if end - start < 1 {
            let middle = (start + end) / 2
            start = middle - 0.5
            end = middle + 0.5
        }
        let pad = (end - start) * 0.08
        return KeyframeGraphViewport.clamped((start - pad)...(end + pad), to: span)
    }

    /// The range that holds `components` of the curve between its first
    /// and last keyframes, and their handles, with room above and below.
    static func fitValues(_ value: AnimatedValue<ComponentValue>, offset: [Double], components: [Int]) -> ClosedRange<Double> {
        let wanted = Set(components)
        var low = Double.infinity, high = -Double.infinity
        func include(_ shown: Double) {
            low = min(low, shown)
            high = max(high, shown)
        }
        let start = value.keyframes.first?.time.seconds ?? 0, end = value.keyframes.last?.time.seconds ?? 0
        for index in 0...120 {
            let values = value.value(atSeconds: start + (end - start) * Double(index) / 120).values
            for component in values.indices where wanted.contains(component) {
                include(values[component] + (component < offset.count ? offset[component] : 0))
            }
        }
        for segment in segments(of: value) where !segment.from.hold {
            for component in segment.from.value.values.indices where wanted.contains(component) {
                let shift = component < offset.count ? offset[component] : 0
                let a = segment.from.value.values[component] + shift
                let b = segment.to.value.values[component] + shift
                for handle in [KeyframeEase.outgoingHandle(segment.from.easeOut), KeyframeEase.incomingHandle(segment.to.easeIn)] {
                    include(a + Double(handle.y) * (b - a))
                }
            }
        }
        if !low.isFinite { low = 0; high = 1 }
        if high - low < 1e-6 {
            low -= 1
            high += 1
        }
        let pad = (high - low) * 0.1
        return (low - pad)...(high + pad)
    }

    /// Two neighboring keyframes and the curve between them.
    typealias Segment = (from: Keyframe<ComponentValue>, to: Keyframe<ComponentValue>)

    static func segments(of value: AnimatedValue<ComponentValue>) -> [Segment] {
        zip(value.keyframes, value.keyframes.dropFirst()).map { ($0, $1) }
    }

    /// The indices of the keyframes, sorted by time as `AnimatedValue`
    /// keeps them, from `start` through `end` seconds: found by halving, so
    /// what draws or hit-tests a stretch of the graph looks at the
    /// keyframes there and not at every one.
    static func indices(of keyframes: [Keyframe<ComponentValue>], from start: Double, through end: Double) -> Range<Int> {
        guard start <= end else { return 0..<0 }
        // The first index whose keyframe is past `limit` (`orAt`, at it).
        func boundary(_ limit: Double, orAt: Bool) -> Int {
            var low = 0, high = keyframes.count
            while low < high {
                let middle = (low + high) / 2
                let seconds = keyframes[middle].time.seconds
                let past = orAt ? seconds >= limit : seconds > limit
                if past { high = middle } else { low = middle + 1 }
            }
            return low
        }
        let first = boundary(start, orAt: true)
        return first..<max(first, boundary(end, orAt: false))
    }

    /// The indices of the keyframes drawn between `minX` and `maxX` across.
    func keyframeIndices(_ keyframes: [Keyframe<ComponentValue>], fromX minX: CGFloat, toX maxX: CGFloat) -> Range<Int> {
        Self.indices(of: keyframes, from: seconds(atX: minX), through: seconds(atX: maxX))
    }

    /// How wide a column keyframes are thinned in, and the fewest to a
    /// column, on average, for it to be worth it.
    static let columnWidth: CGFloat = 2
    static let denseColumn = 3

    /// Whether `count` keyframes drawn across `width` points lie so close
    /// that drawing each shows no more than each column's ends do: a
    /// parameter keyed at every frame of an episode has twenty or more to a
    /// point (code-review-notes.md, F206).
    static func isDense(_ count: Int, across width: CGFloat) -> Bool {
        CGFloat(count) * columnWidth > width * CGFloat(denseColumn)
    }

    /// Of `points`, in order across, those that show: in each column the
    /// first and last, and the highest and lowest, in the order they came.
    static func thinned(_ points: [CGPoint]) -> [CGPoint] {
        var kept: [CGPoint] = []
        var start = 0
        while start < points.count {
            let column = (points[start].x / columnWidth).rounded(.down)
            var end = start + 1, low = start, high = start
            while end < points.count, (points[end].x / columnWidth).rounded(.down) == column {
                if points[end].y < points[low].y { low = end }
                if points[end].y > points[high].y { high = end }
                end += 1
            }
            for index in Set([start, low, high, end - 1]).sorted() { kept.append(points[index]) }
            start = end
        }
        return kept
    }

    /// Round values to label `range` at, about four steps apart, each step
    /// 1, 2, 2.5 or 5 times a power of ten: never fewer than 2 nor more
    /// than 6 (a range of no length has just its one value).
    static func ticks(in range: ClosedRange<Double>) -> [Double] {
        let length = range.upperBound - range.lowerBound
        guard length > 0, length.isFinite else { return [range.lowerBound] }
        func multiples(of step: Double) -> [Double] {
            let first = (range.lowerBound / step).rounded(.up), last = (range.upperBound / step).rounded(.down)
            guard last >= first else { return [] }
            // Exact multiples, not a running sum, so 0.1 steps don't drift.
            return (0...Int(last - first)).map { (first + Double($0)) * step }
        }
        let rough = length / 4
        var power = pow(10, log10(rough).rounded(.down))
        let mantissas = [1, 2, 2.5, 5]
        var index = (0..<mantissas.count).min { abs(log(mantissas[$0] * power / rough)) < abs(log(mantissas[$1] * power / rough)) } ?? 0
        var ticks = multiples(of: mantissas[index] * power)
        // The step nearest a quarter usually gives 3 to 6; past that, the
        // next step up, or below 2 (it can't, but for safety), half.
        while ticks.count > 6 {
            index += 1
            if index == mantissas.count { index = 0; power *= 10 }
            ticks = multiples(of: mantissas[index] * power)
        }
        var step = mantissas[index] * power
        while ticks.count < 2, step > length * 1e-9 {
            step /= 2
            ticks = multiples(of: step)
        }
        return ticks
    }

    /// Where a key's `seconds` is across.
    func x(_ seconds: Double) -> CGFloat {
        let shown = warp?.display(seconds) ?? seconds
        return plot.minX + plot.width * CGFloat((shown - shownDisplay.lowerBound) / (shownDisplay.upperBound - shownDisplay.lowerBound))
    }

    /// The key's seconds at `x` across.
    func seconds(atX x: CGFloat) -> Double {
        let shown = shownDisplay.lowerBound + Double((x - plot.minX) / plot.width) * (shownDisplay.upperBound - shownDisplay.lowerBound)
        return warp?.key(shown) ?? shown
    }

    private func range(_ component: Int) -> ClosedRange<Double> {
        values.indices.contains(component) ? values[component] : (values.first ?? 0...1)
    }

    func y(_ shown: Double, component: Int) -> CGFloat {
        let range = range(component)
        return plot.maxY - plot.height * CGFloat((shown - range.lowerBound) / (range.upperBound - range.lowerBound))
    }

    func value(atY y: CGFloat, component: Int) -> Double {
        let range = range(component)
        return range.lowerBound + Double((plot.maxY - y) / plot.height) * (range.upperBound - range.lowerBound)
    }

    /// Seconds of time per point across.
    var secondsPerPoint: Double { (times.upperBound - times.lowerBound) / Double(plot.width) }
}
