import CoreGraphics
import CoreMedia
import Foundation

/// What Check finds in one frame of a pattern (docs/pattern-designer.md,
/// "Over time"), in the pixels of its frame.
struct PatternFaults: @unchecked Sendable {
    var time: CMTime
    /// Narrow openings between the art of one instance and the next, which
    /// show what is behind the pattern. A wide one is taken as meant: a
    /// pattern of dots has nothing between them.
    var gaps: [CGPath] = []
    /// Where art lies over the next instance's.
    var overlaps: [CGPath] = []
    /// The same, where the next instance has another coloring, so that it
    /// shows whatever the art is.
    var mixedOverlaps: [CGPath] = []
    var overlapCount: Int { overlaps.count + mixedOverlaps.count }
    /// The layers whose soft edge is all that covers a part of the cell, so
    /// that it is see-through there and was perhaps meant to be.
    var softLayers: Set<UUID> = []
    /// Whether the art leaves nothing of the cell bare, gaps apart.
    var coversPlane = false

    var isClean: Bool { gaps.isEmpty && overlapCount == 0 && softLayers.isEmpty }
}

extension PatternMeasure {
    /// The widest opening counted as a gap, in parts of the cell's narrowest
    /// width, and the narrowest, in pixels, below which it is rounding.
    static let widestGap = 0.04
    static let narrowestGap = 0.02

    func faults() -> PatternFaults {
        let geometry = pattern.geometry
        let over = shape(cut: false), cut = shape(cut: true)
        var toFrame = CGAffineTransform(translationX: center.x, y: center.y)
        func placed(_ path: CGPath) -> CGPath { path.copy(using: &toFrame) ?? path }
        var found = PatternFaults(time: time)

        let uncovered = Self.uncovered(geometry, over: over, cut: cut)
        found.gaps = uncovered.filter { gap in
            let width = Self.width(of: gap)
            return width > Self.narrowestGap && width < Self.widestGap * geometry.narrowestWidth
        }.map(placed)
        let bare = uncovered.reduce(0) { $0 + PatternGeometry.area($1) }
        found.coversPlane = bare < 0.01 * geometry.cellArea || uncovered.count == found.gaps.count
        // A layer that keeps its colors has one coloring everywhere.
        let isMixed = art.contains { !cutLayers.contains($0.layerID) && !plainLayers.contains($0.layerID) }
        let coloring = isMixed ? pattern.coloring : .one
        for instance in geometry.overlaps(art: over) {
            var move = geometry.move(instance)
            guard let image = over.copy(using: &move) else { continue }
            let shared = placed(over.intersection(image, using: .winding))
            if coloring.coloring(of: instance) == coloring.coloring(of: .home) { found.overlaps.append(shared) } else { found.mixedOverlaps.append(shared) }
        }
        // A soft layer matters where nothing else covers what it does.
        for layer in Set(art.filter(\.isSoft).map(\.layerID)) {
            var without = self
            without.art.removeAll { $0.layerID == layer }
            let bare = Self.uncovered(geometry, over: without.shape(cut: false), cut: without.shape(cut: true))
            let was = uncovered.reduce(0) { $0 + PatternGeometry.area($1) }, left = bare.reduce(0) { $0 + PatternGeometry.area($1) }
            if was < 0.01 * geometry.cellArea, left > was + 0.01 * geometry.cellArea { found.softLayers.insert(layer) }
        }
        return found
    }

    /// The parts of the home cell that no instance's art covers.
    private static func uncovered(_ geometry: PatternGeometry, over: CGPath, cut: CGPath) -> [CGPath] {
        var left = geometry.cellPath
        if !cut.isEmpty { left = left.subtracting(cut, using: .winding) }
        if !over.isEmpty {
            for instance in geometry.instances(touching: geometry.cellBox, art: over.boundingBoxOfPath) {
                guard !left.isEmpty else { return [] }
                var move = geometry.move(instance)
                guard let image = over.copy(using: &move)?.normalized(using: .winding) else { continue }
                left = left.subtracting(image, using: .winding)
            }
        }
        return left.isEmpty ? [] : left.componentsSeparated(using: .winding)
    }

    /// About how wide a long opening is: twice its area by the length of its
    /// edge.
    private static func width(of path: CGPath) -> Double {
        var length = 0.0, last = CGPoint.zero, start = CGPoint.zero
        path.flattened(threshold: 0.05).applyWithBlock { element in
            switch element.pointee.type {
            case .moveToPoint:
                start = element.pointee.points[0]
                last = start
            case .addLineToPoint:
                length += Double((element.pointee.points[0] - last).length)
                last = element.pointee.points[0]
            case .closeSubpath:
                length += Double((start - last).length)
                last = start
            default: break
            }
        }
        return length > 0 ? 2 * PatternGeometry.area(path) / length : 0
    }
}

/// What Check found in a whole pattern.
struct PatternCheckup: Sendable {
    /// The frames with a fault, in order.
    var faults: [PatternFaults] = []
    var framesLookedAt = 0
    /// Whether the art covers the plane in any of them.
    var coversPlane = false

    /// The first frame with a fault after `time`, or the first of all.
    func next(after time: CMTime) -> PatternFaults? {
        faults.first { $0.time > time } ?? faults.first
    }

    /// The faults at `time`, a frame looked at.
    func faults(at time: CMTime) -> PatternFaults? { faults.first { $0.time == time } }

    /// "2 frames with gaps, 1 with overlaps".
    func text(for timeline: Timeline, in project: EditingProject) -> String {
        func frames(_ count: Int) -> String { count == 1 ? "1 frame" : "\(count) frames" }
        let gaps = faults.count { !$0.gaps.isEmpty }, overlaps = faults.count { $0.overlapCount > 0 }
        var parts: [String] = []
        if gaps > 0 { parts.append("\(frames(gaps)) with gaps") }
        if overlaps > 0 { parts.append("\(frames(overlaps)) with overlaps") }
        let soft = faults.reduce(into: Set<UUID>()) { $0.formUnion($1.softLayers) }
        for layer in timeline.layers where soft.contains(layer.id) { parts.append("a soft edge on \(project.displayName(of: layer, in: timeline))") }
        let found = parts.isEmpty ? "No gaps or overlaps" : parts.joined(separator: ", ")
        // Looked for at rest, where one is a mistake.
        guard coversPlane, let ripples = timeline.pattern?.ripplesThatOpenGaps, !ripples.isEmpty else { return found }
        return found + (ripples.count == 1 ? ". The ripple opens gaps" : ". The ripples open gaps")
    }
}

extension Timeline {
    /// The frames Check looks at: every one of paths; of footage, whose
    /// outlines take longer, every eighth and those with a keyframe.
    func framesToCheck(readsFootage: Bool, isStill: Bool) -> [CMTime] {
        guard duration > .zero, frameDuration > .zero else { return [] }
        if isStill { return [.zero] }
        let last = CMTimeSubtract(duration, CMTime(value: 1, timescale: 600))
        let count = Int((duration.seconds / frameDuration.seconds - 1e-6).rounded(.up))
        var wanted = Set(stride(from: 0, to: count, by: readsFootage ? 8 : 1))
        if readsFootage {
            func add(_ time: CMTime) {
                guard time >= .zero, time <= last else { return }
                wanted.insert(min(count - 1, Int((time.seconds / frameDuration.seconds + 1e-6).rounded(.down))))
            }
            for control in pattern?.cell.controls ?? [] { control.number.keyframes.forEach { add($0.time) } }
            for clip in layers.flatMap(\.clips) {
                for control in clip.effects.flatMap(\.controls) {
                    control.number.keyframes.forEach { add(clip.timelineTime(forShownSourceTime: $0.time, frame: frameDuration)) }
                }
            }
        }
        return wanted.sorted().map { CMTimeMultiply(frameDuration, multiplier: Int32($0)) }
    }
}

extension PatternMeasuring {
    /// Looks through the pattern `timelineID`, saying how far it is.
    static func check(
        _ timelineID: UUID, in project: EditingProject, copies: ViewerCopyIndex?, progress: @Sendable (Double) async -> Void = { _ in }
    ) async throws -> PatternCheckup {
        guard let timeline = project.timeline(id: timelineID), let measuring = try await PatternMeasuring(timelineID, in: project, copies: copies),
              let first = try await measuring.measure(at: .zero)
        else { return PatternCheckup() }
        var checkup = PatternCheckup()
        let times = timeline.framesToCheck(readsFootage: first.readsFootage || timeline.playsFootage, isStill: project.isStillAtRest(timeline))
        for (index, time) in times.enumerated() {
            try Task.checkCancellation()
            guard let measure = try await measuring.measure(at: time) else { continue }
            var faults = await Task.detached(priority: .utility) { measure.faults() }.value
            faults.time = time
            if !faults.isClean { checkup.faults.append(faults) }
            checkup.framesLookedAt += 1
            checkup.coversPlane = checkup.coversPlane || faults.coversPlane
            await progress(Double(index + 1) / Double(times.count))
        }
        return checkup
    }
}

private extension Timeline {
    /// Whether anything on it has to be drawn to find its outline.
    var playsFootage: Bool {
        layers.contains { layer in
            layer.kind == .video && layer.clips.contains { clip in
                switch clip.source {
                case .graphic, .adjustment: false
                case .media, .timeline: true
                }
            }
        }
    }
}
