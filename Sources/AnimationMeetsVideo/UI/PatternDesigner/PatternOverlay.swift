import CoreMedia
import SwiftUI

/// Drawn over the viewer's picture while a pattern is designed, under the
/// handles: the tile its art makes of the cell, and what Check found in the
/// frame shown, gaps and overlaps hatched each its own way as well as
/// colored (docs/pattern-designer.md, "Sizing the cell to the art").
struct PatternOverlay: View {
    let design: PatternDesignController
    let source: ViewerHandlesSource
    let mapping: ViewerMapping
    let time: CMTime
    let playback: PlaybackModel
    let showsOtherPicture: Bool
    @AppStorage(Preferences.viewerHandles) private var showsHandles = false

    var body: some View {
        if let timeline = source.project.wrappedValue.timeline(id: source.timelineID), design.session?.timelineID == timeline.id {
            let shows = !playback.isPlaying && !showsOtherPicture && design.view != .pattern
            let faults = shows ? design.checker.faults(in: timeline, at: time) : nil
            // A drag moves the art from under its outline, which is found
            // again as it ends.
            let tile = shows && showsHandles && source.state.drag == nil && design.gauge.isCurrent(for: timeline) ? design.gauge.tile : []
            Canvas { context, _ in
                if let faults { Self.draw(faults, through: mapping, in: &context) }
                Self.draw(tile: tile, through: mapping, in: &context)
            }
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel("Faults in this frame")
            .accessibilityValue(faults.map(Self.text) ?? "")
            .accessibilityHidden(faults == nil)
            // Waits for the pointer to let go, and for the playhead to stop.
            .task(id: Followed(timeline: timeline, time: time, waits: playback.isPlaying || source.state.drag != nil)) {
                guard !playback.isPlaying, source.state.drag == nil else { return }
                await design.gauge.follow(timeline.id, at: time, in: source.project.wrappedValue, copies: design.copies)
            }
        }
    }

    private struct Followed: Equatable {
        var timeline: Timeline
        var time: CMTime
        var waits: Bool
    }

    static func text(_ faults: PatternFaults) -> String {
        var parts: [String] = []
        if !faults.gaps.isEmpty { parts.append(faults.gaps.count == 1 ? "1 gap" : "\(faults.gaps.count) gaps") }
        if !faults.overlaps.isEmpty { parts.append(faults.overlaps.count == 1 ? "1 overlap" : "\(faults.overlaps.count) overlaps") }
        if !faults.mixedOverlaps.isEmpty {
            parts.append(faults.mixedOverlaps.count == 1 ? "1 overlap of two colorings" : "\(faults.mixedOverlaps.count) overlaps of two colorings")
        }
        if !faults.softLayers.isEmpty { parts.append("a soft edge that shows what is behind") }
        return parts.joined(separator: ", ")
    }

    private static func draw(tile: [[CGPoint]], through mapping: ViewerMapping, in context: inout GraphicsContext) {
        var path = Path()
        for ring in tile {
            path.addLines(ring.map(mapping.toView))
            path.closeSubpath()
        }
        context.stroke(path, with: .color(.black.opacity(0.4)), lineWidth: 3)
        context.stroke(path, with: .color(Design.ToolTone.patternDesigner.color), lineWidth: 1.5)
    }

    /// Gaps in lines leaning one way, overlaps crossed, and those of two
    /// colorings crossed closer.
    static func draw(_ faults: PatternFaults, through mapping: ViewerMapping, in context: inout GraphicsContext) {
        let toView = CGAffineTransform(
            scaleX: mapping.pointsPerPixel, y: mapping.pointsPerPixel
        ).concatenating(CGAffineTransform(translationX: mapping.toView(.zero).x, y: mapping.toView(.zero).y))
        func hatch(_ paths: [CGPath], _ color: Color, isCrossed: Bool, apart: CGFloat = 6) {
            for path in paths {
                let area = Path(path).applying(toView), box = area.boundingRect.insetBy(dx: -4, dy: -4)
                    .intersection(CGRect(origin: .zero, size: mapping.wellSize))
                guard !box.isNull, box.width > 0, box.height > 0 else { continue }
                context.drawLayer { layer in
                    layer.clip(to: area)
                    var lines = Path()
                    for x in stride(from: box.minX - box.height, to: box.maxX, by: apart) {
                        lines.move(to: CGPoint(x: x, y: box.maxY))
                        lines.addLine(to: CGPoint(x: x + box.height, y: box.minY))
                        if isCrossed {
                            lines.move(to: CGPoint(x: x, y: box.minY))
                            lines.addLine(to: CGPoint(x: x + box.height, y: box.maxY))
                        }
                    }
                    layer.fill(area, with: .color(color.opacity(0.35)))
                    layer.stroke(lines, with: .color(color), lineWidth: 1.5)
                }
                // A gap can be narrower than a point.
                context.stroke(area, with: .color(.black.opacity(0.6)), lineWidth: 3)
                context.stroke(area, with: .color(color), lineWidth: 1.5)
            }
        }
        hatch(faults.gaps, Design.statusDanger, isCrossed: false)
        hatch(faults.overlaps, Design.statusWarning, isCrossed: true)
        hatch(faults.mixedOverlaps, Design.statusWarning, isCrossed: true, apart: 3)
    }
}
