import CoreMedia
import Observation
import SwiftUI

/// The graphs one graph editor panel shows: a parameter's, or several
/// linked into the panel (see docs/layer-transforms.md, "Linking graph
/// editors"). Linked graphs show one stretch of the timeline across, kept
/// here in timeline seconds, so a zoom or a scroll in any of them moves
/// them all, and the same moment lines up down the panel.
@MainActor @Observable
final class KeyframeGraphLink: Identifiable {
    let id = UUID()
    /// The parameters, top to bottom, all of one timeline.
    var keys: [ParameterKey]
    /// The shared stretch, in timeline seconds; only its time is used, and
    /// nil fits every graph's keyframes.
    var viewport = KeyframeGraphViewport()
    /// Time's edges, shared as the time is.
    var timeBand = RubberBandZoom()
    var timeScrollBand = RubberBandScroll()
    /// Each linked graph's selected keyframes, kept here so the panel's one
    /// row of ease presets can act on them.
    var selected: [ParameterKey: SelectionSet<CMTime>] = [:]
    /// The graph last clicked, which the presets act on; the top one until
    /// another is.
    var active: ParameterKey?
    /// Counts the shared Fit button's presses, which each graph answers by
    /// fitting its values.
    var fits = 0
    /// `bounds(in:)` for the project edit and graphs it was worked out for,
    /// which reads every graph's keyframes: each graph's redraw, and each
    /// step of a scroll or zoom, asks for it. Written as bodies read it, so
    /// not watched.
    @ObservationIgnored private var boundsCache: (editCount: UInt64, keys: [ParameterKey], bounds: Bounds?)?

    /// The time shown at first, where time may go, the time that fits every
    /// keyframe, also those outside their clips, and a frame.
    typealias Bounds = (fit: ClosedRange<Double>, span: ClosedRange<Double>, keyframes: ClosedRange<Double>, frame: Double)

    init(_ keys: [ParameterKey]) {
        self.keys = keys
    }

    /// Whether the panel holds more than one graph, which then share time.
    var isLinked: Bool { keys.count > 1 }

    /// The graph the presets act on.
    var activeKey: ParameterKey? {
        active.flatMap { keys.contains($0) ? $0 : nil } ?? keys.first
    }

    /// Fits the shared time to every graph's keyframes, and each graph's
    /// values to its own.
    func fit(in project: EditingProject) {
        // What shows at first goes on following the keyframes.
        viewport.times = bounds(in: project).flatMap { $0.keyframes == $0.fit ? nil : $0.keyframes }
        fits += 1
    }

    /// Whether `other`'s graphs can join these: graphs of one timeline
    /// only, since a shared time must mean the same moment in each.
    func canLink(_ other: KeyframeGraphLink) -> Bool {
        other !== self && Set((keys + other.keys).map(\.timelineID)).count == 1
    }

    /// Where the graphs' time may go, and where their keyframes are, in
    /// timeline seconds: the spans of all of them, and their fits.
    func bounds(in project: EditingProject) -> Bounds? {
        // A project never stamped says nothing by its count.
        let count = project.editCount
        if count != 0, let boundsCache, boundsCache.editCount == count, boundsCache.keys == keys { return boundsCache.bounds }
        let bounds = workOutBounds(in: project)
        boundsCache = (count, keys, bounds)
        return bounds
    }

    private func workOutBounds(in project: EditingProject) -> Bounds? {
        var fit: ClosedRange<Double>?, span: ClosedRange<Double>?, keyframes: ClosedRange<Double>?, frame = 1.0 / 24
        func onTimeline(_ range: ClosedRange<Double>, _ axis: ParameterTimeAxis) -> ClosedRange<Double> {
            let a = axis.timelineTime(atKey: CMTime(seconds: range.lowerBound, preferredTimescale: ParameterTimeAxis.timescale)).seconds
            let b = axis.timelineTime(atKey: CMTime(seconds: range.upperBound, preferredTimescale: ParameterTimeAxis.timescale)).seconds
            return min(a, b)...max(a, b)
        }
        func union(_ a: ClosedRange<Double>?, _ b: ClosedRange<Double>) -> ClosedRange<Double> {
            a.map { min($0.lowerBound, b.lowerBound)...max($0.upperBound, b.upperBound) } ?? b
        }
        for key in keys {
            guard let axis = project.timeAxis(of: key), let value = project.components(of: key),
                  let timeline = project.timeline(id: key.timelineID) else { continue }
            frame = axis.frameDuration.seconds
            let whole = axis.shownSpan(holding: value.keyframes, reach: .timeline, in: timeline)
            span = union(span, onTimeline(whole, axis))
            fit = union(fit, onTimeline(KeyframeGraphLayout.fitTimes(value, span: axis.shownSpan, frame: frame), axis))
            keyframes = union(keyframes, onTimeline(KeyframeGraphLayout.fitTimes(value, span: whole, frame: frame), axis))
        }
        guard let fit, let span, let keyframes else { return nil }
        return (fit, span, keyframes, frame)
    }

    /// The timeline seconds shown across.
    func shownTimes(in project: EditingProject) -> ClosedRange<Double>? {
        bounds(in: project).map { viewport.shownTimes(fit: $0.fit, span: $0.span) }
    }

    /// The shown stretch in a graph's own time, which it lays out across.
    /// For a clip that ramps its speed, its ends line up with the other
    /// graphs' and the moments between only nearly do.
    func keyTimes(for axis: ParameterTimeAxis, in project: EditingProject) -> ClosedRange<Double>? {
        guard let shown = shownTimes(in: project) else { return nil }
        let a = axis.keyTime(atTimeline: CMTime(seconds: shown.lowerBound, preferredTimescale: ParameterTimeAxis.timescale)).seconds
        let b = axis.keyTime(atTimeline: CMTime(seconds: shown.upperBound, preferredTimescale: ParameterTimeAxis.timescale)).seconds
        return a < b ? a...b : (a - 1e-3)...(a + 1e-3)
    }

    /// Zooms the shared time by `factor` (above 1 shows less) about the
    /// timeline moment `anchor`, and returns how far it zoomed.
    func zoomTimes(by factor: Double, around anchor: Double, in project: EditingProject) -> Double {
        guard let bounds = bounds(in: project) else { return 1 }
        let before = viewport.shownTimes(fit: bounds.fit, span: bounds.span)
        viewport.zoomTimes(by: factor, around: anchor, fit: bounds.fit, span: bounds.span, frame: bounds.frame)
        let after = viewport.shownTimes(fit: bounds.fit, span: bounds.span)
        let length = after.upperBound - after.lowerBound
        return length > 0 ? (before.upperBound - before.lowerBound) / length : 1
    }

    /// Scrolls the shared time by `points` of a plot `width` points wide,
    /// and returns how many points it moved.
    func panTimes(byPoints points: CGFloat, across width: CGFloat, in project: EditingProject) -> CGFloat {
        guard let bounds = bounds(in: project), width > 0 else { return 0 }
        let before = viewport.shownTimes(fit: bounds.fit, span: bounds.span)
        let perPoint = (before.upperBound - before.lowerBound) / Double(width)
        guard perPoint > 0 else { return 0 }
        viewport.panTimes(by: Double(points) * perPoint, fit: bounds.fit, span: bounds.span)
        return CGFloat((viewport.shownTimes(fit: bounds.fit, span: bounds.span).lowerBound - before.lowerBound) / perPoint)
    }
}
