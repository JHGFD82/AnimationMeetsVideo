import CoreGraphics
import Foundation

/// What makes a group of clips a pattern (docs/pattern-designer.md,
/// "Drawing it"): where its instances are, and how they are put into the
/// timeline it is placed in, at one moment.
struct PatternDraw: Sendable {
    var layout = PatternLayout.grid
    var cell = PatternCell()
    /// The cell's Center, in the pattern's frame (pixels, origin top left).
    var center = CGPoint.zero
    /// The Offset, about the Center: the pattern's pixels to themselves.
    var offset = CGAffineTransform.identity
    /// The scale at which the pattern's frame fits the timeline's.
    var fit = 1.0
    /// The clip's Contents, about the middle of its bounds, in the
    /// timeline's pixels.
    var contents = CGAffineTransform.identity
    /// The clip's bounds, in the timeline's pixels, about its frame's
    /// middle.
    var bounds = CGSize.zero
    /// The layers cut to the cell; the others overhang it.
    var cutLayers: Set<UUID> = []
    /// Which coloring each instance has. One, so far.
    var coloring = ColoringMap.one

    var geometry: PatternGeometry { PatternGeometry(layout, cell) }

    /// The scale at which `frame` fits whole in `outer`.
    static func fit(_ frame: CGSize, in outer: CGSize) -> Double {
        guard frame.width > 0, frame.height > 0 else { return 1 }
        return Double(min(outer.width / frame.width, outer.height / frame.height))
    }

    /// From the pattern's pixels, measured from the Center, to those of the
    /// timeline's frame it is in, before the clip's own moves.
    func toFrame(_ frame: CGSize) -> CGAffineTransform {
        offset
            .concatenating(CGAffineTransform(scaleX: fit, y: fit))
            .concatenating(contents)
            .concatenating(CGAffineTransform(translationX: frame.width / 2, y: frame.height / 2))
    }

    /// The clip's bounds in that frame.
    func bounds(in frame: CGSize) -> CGRect {
        CGRect(x: (frame.width - bounds.width) / 2, y: (frame.height - bounds.height) / 2, width: bounds.width, height: bounds.height)
    }
}

/// The whole pixels a pattern is drawn on. Its pictures are worked out in
/// rows from the top, y down, as buffers and textures are; Core Image's
/// rectangles run up.
struct PatternRaster: Equatable {
    /// In Core Image's space.
    let rect: CGRect

    var width: Int { Int(rect.width) }
    var height: Int { Int(rect.height) }
    var box: CGRect { CGRect(origin: .zero, size: rect.size) }
    /// From Core Image's space to rows from the top.
    var fromImage: CGAffineTransform { CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -rect.minX, ty: rect.maxY) }

    /// How far into the picture's columns and rows `part`, a tile Core Image
    /// asks for, starts.
    func start(of part: CGRect) -> SIMD2<Int32> {
        SIMD2(Int32((part.minX - rect.minX).rounded()), Int32((rect.maxY - part.maxY).rounded()))
    }
}

/// An instance where it is drawn.
struct PlacedInstance {
    /// From the pattern's pixels, measured from the Center, to the raster's.
    var transform: CGAffineTransform
    /// Whether it is flipped next to the home instance.
    var isFlipped: Bool
    var coloring: Int
}

extension PatternGeometry {
    /// The instances whose art, in `art`'s box, may show in `raster`, in
    /// the order they are drawn.
    func placed(_ art: CGRect, on raster: PatternRaster, by placement: CGAffineTransform, coloring: ColoringMap) -> [PlacedInstance] {
        // A pixel of room for the edges' smoothing.
        instances(touching: raster.box.insetBy(dx: -1, dy: -1), art: art, placedBy: placement).map { instance in
            let move = move(instance)
            return PlacedInstance(
                transform: move.concatenating(placement), isFlipped: Self.flips(moves[instance.move]), coloring: coloring.coloring(of: instance)
            )
        }
    }
}
