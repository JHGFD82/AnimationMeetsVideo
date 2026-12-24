import CoreGraphics
import CoreMedia
import Foundation
import simd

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
    /// The layers whose colors are the same in every instance.
    var plainLayers: Set<UUID> = []
    /// The layers its ripples leave as they are.
    var stillLayers: Set<UUID> = []
    /// What each coloring makes of the art's colors, the first nothing, and
    /// which one each instance has.
    var colorings = [ColorChange.none]
    /// The waves crossing it (docs/pattern-ripples.md).
    var ripples: [PatternRipple] = []
    /// The Center from the middle of the pattern's frame, which ripples are
    /// measured from.
    var rippleCenter = CGPoint.zero
    /// Set to draw the pattern as it is around an instance of that coloring.
    var firstColoring = 0
    var coloring: ColoringMap {
        var map = ColoringMap(colorings.count, on: geometry)
        map.start = firstColoring
        return map
    }
    /// Art with Neighbors, for the pattern's designer (`PatternNeighbors`).
    var dimsNeighbors = false
    /// Follow Art's Spacing, for a render's key: the cell then depends on
    /// the art as well.
    var follows: Double?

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

/// A pattern clip's pattern throughout its range, as the timeline is built:
/// `drawn(atRoot:in:)` is what it is at one moment.
struct PatternPlan: @unchecked Sendable {
    /// What doesn't change over time; all of it, when `cell` is nil.
    var still: PatternDraw
    /// The pattern's cell and Offset, as a clip of the pattern's own time
    /// holding them (`Timeline.cellClip`).
    var cell: ClipStack?
    /// The pattern's frame, and that of the timeline the clip is in.
    var frameSize = CGSize.zero
    var outerFrame = CGSize.zero
    /// How long its ripples' waves have to go round in
    /// (`Timeline.waveDuration`).
    var waveDuration: CMTime?

    /// One that stays as it is.
    init(_ still: PatternDraw) { self.still = still }

    init(layout: PatternLayout, cell: ClipStack, frameSize: CGSize, outerFrame: CGSize, cutLayers: Set<UUID>, plainLayers: Set<UUID> = []) {
        still = PatternDraw(layout: layout, fit: PatternDraw.fit(frameSize, in: outerFrame), cutLayers: cutLayers, plainLayers: plainLayers)
        self.cell = cell
        self.frameSize = frameSize
        self.outerFrame = outerFrame
    }

    /// The pattern at root time `time`, placed as `stack`, the clip's, says,
    /// its cell sized by `sizing` where it follows the art.
    func drawn(atRoot time: CMTime, in stack: ClipStack, sizing: ((ResolvedPattern) -> PatternCell)? = nil) -> PatternDraw {
        guard let cell, let effect = cell.effects.first(where: { $0.kind == .patternCell }) else { return still }
        let own = cell.sourceTime(atLocal: cell.localTime(atRoot: time))
        var pattern = ResolvedPattern(layout: still.layout, cell: effect, at: own)
        let placement = ResolvedPlacement(stack.effects.first { $0.kind == .patternClip }, at: stack.sourceTime(atLocal: stack.localTime(atRoot: time)))
        var drawn = still
        if pattern.followsArt {
            drawn.follows = pattern.spacing
            if let sizing { pattern.cell = sizing(pattern) }
        }
        drawn.cell = pattern.cell
        drawn.colorings = pattern.colorings
        drawn.center = CGPoint(x: frameSize.width / 2 + pattern.center.x, y: frameSize.height / 2 + pattern.center.y)
        drawn.bounds = placement.size ?? outerFrame
        if still.dimsNeighbors {
            // The home instance where its art is.
            drawn.contents = CGAffineTransform(translationX: pattern.center.x * drawn.fit, y: pattern.center.y * drawn.fit)
            return drawn
        }
        drawn.offset = pattern.offset
        drawn.rippleCenter = pattern.center
        drawn.ripples = cell.effects.compactMap { PatternRipple($0, at: own, duration: waveDuration) }
        // A stride as it is on the timeline, before Contents.
        let strides = pattern.coloredStrides
        drawn.contents = placement.matrix(strides: strides.map { stride in
            let end = CGPoint(x: stride.dx, y: stride.dy).applying(pattern.offset), start = CGPoint.zero.applying(pattern.offset)
            return CGVector(dx: (end.x - start.x) * drawn.fit, dy: (end.y - start.y) * drawn.fit)
        })
        return drawn
    }

    /// The root times its cell or Offset changes in.
    var animatedRanges: [CMTimeRange] { cell?.animatedRanges ?? [] }
}

extension PatternDraw {
    /// The coloring of `layer`'s art in each instance, and what they are.
    func coloring(of layer: UUID) -> (map: ColoringMap, changes: [ColorChange]) {
        colorings.count < 2 || plainLayers.contains(layer) ? (.one, [.none]) : (coloring, colorings)
    }

    /// All it is but which layers it cuts, which keep their colors and which
    /// hold still, for a render's key.
    var keyText: String {
        func number(_ value: Double) -> String { String(format: "%.5f", value) }
        func matrix(_ t: CGAffineTransform) -> [Double] { [t.a, t.b, t.c, t.d, t.tx, t.ty].map(Double.init) }
        let values = [cell.width, cell.height, cell.stagger, cell.lean, cell.point, cell.size, center.x, center.y, bounds.width, bounds.height, fit]
            + matrix(offset) + matrix(contents)
        return (dimsNeighbors ? "N" : "P") + " \(layout.rawValue) \(cell.staggerAxis.rawValue) " + values.map(number).joined(separator: " ") + (follows.map { " follows " + number($0) } ?? "")
            + colorings.dropFirst().map { change in
                " colors " + (0..<3).flatMap { c in (0..<3).map { number(change.matrix[c][$0]) } }.joined(separator: " ")
            }.joined() + ripples.map(\.keyText).joined()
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
    /// Which of the colorings it is drawn with is its.
    var coloring: Int
    /// How much of it shows, of 1.
    var opacity = 1.0
    var instance = PatternInstance.home
    /// Where the layout has it, while a ripple makes it larger and nothing
    /// else moves it: it still covers that, and has to without a seam.
    var resting: CGAffineTransform?
    /// Whether it is the home instance, the art as it is drawn.
    var isHome: Bool { instance == .home }
}

extension PatternGeometry {
    /// The instances whose art, in `art`'s box, may show in `raster`, in
    /// the order they are drawn.
    func placed(_ art: CGRect, on raster: PatternRaster, by placement: CGAffineTransform, coloring: ColoringMap) -> [PlacedInstance] {
        // A pixel of room for the edges' smoothing.
        instances(touching: raster.box.insetBy(dx: -1, dy: -1), art: art, placedBy: placement).map { instance in
            let move = move(instance)
            return PlacedInstance(
                transform: move.concatenating(placement), isFlipped: Self.flips(moves[instance.move]), coloring: coloring.coloring(of: instance),
                instance: instance
            )
        }
    }
}

/// The instances to draw, and the colorings they have among them, the first
/// of which is none.
struct PatternInstances {
    var placed: [PlacedInstance]
    var colorings: [ColorChange]
}

extension PatternDraw {
    /// The pattern as `layer` is drawn in it: without its ripples, for one
    /// that isn't in them.
    func holding(_ layer: UUID?) -> PatternDraw {
        guard !ripples.isEmpty, let layer, stillLayers.contains(layer) else { return self }
        var still = self
        still.ripples = []
        return still
    }

    /// Whether instances of `layer`'s art differ in color, now or as a
    /// ripple passes, so its own grades have to come before.
    func recolors(_ layer: UUID?) -> Bool {
        !(layer.map(plainLayers.contains) ?? false) && (colorings.count > 1 || ripples.contains { $0.change.color != .none })
    }

    /// Whether instances fade as a ripple passes. Not whether any does at
    /// this moment: how the art is drawn mustn't change with the waves.
    var fades: Bool { ripples.contains { $0.change.opacity != 1 } }

    /// Whether instances leave their places or sizes as a ripple passes, and
    /// so may overlap or part.
    var moves: Bool { ripples.contains { !$0.change.isInPlace } }

    /// Whether they do only by getting larger. A cell is convex, so one
    /// grown about its middle covers where it was, and no gap opens.
    var onlySwells: Bool { moves && ripples.allSatisfy { $0.change.scale >= 1 && $0.change.turn == 0 && $0.change.move == .zero } }

    /// The smallest and largest an instance may get, of its size at rest.
    var sizes: ClosedRange<Double> {
        let scales = ripples.map(\.change.scale)
        return max(scales.reduce(1) { $0 * min($1, 1) }, 0)...min(scales.reduce(1) { $0 * max($1, 1) }, InstanceChange.largestScale)
    }

    /// `art`'s box, grown to hold it wherever the ripples may put it.
    private func grown(_ art: CGRect) -> CGRect {
        guard moves, !art.isNull else { return art }
        let middle = geometry.cellMiddle
        let radius = hypot(max(abs(art.minX - middle.x), abs(art.maxX - middle.x)), max(abs(art.minY - middle.y), abs(art.maxY - middle.y)))
        let reach = Double(radius) * sizes.upperBound + ripples.reduce(0) { $0 + Double($1.change.move.length) }
        return CGRect(x: middle.x - reach, y: middle.y - reach, width: 2 * reach, height: 2 * reach)
    }

    /// The instances of `layer`'s art, in the box `art`, that may show in
    /// `raster`, each as its coloring and the ripples have it. With
    /// `holding`, for a picture that has its colorings already: only the
    /// instances with that one show, and the rest have their place but
    /// nothing in it.
    func instances(
        of layer: UUID?, _ art: CGRect, on raster: PatternRaster, by placement: CGAffineTransform, holding: Int? = nil
    ) -> PatternInstances {
        let geometry = geometry
        let (map, changes) = holding == nil ? layer.map(coloring(of:)) ?? (.one, [.none]) : (coloring, [.none])
        var placed = geometry.placed(grown(art), on: raster, by: placement, coloring: map), colorings = changes
        if let holding {
            for index in placed.indices {
                if placed[index].coloring != holding { placed[index].opacity = 0 }
                placed[index].coloring = 0
            }
        }
        guard !ripples.isEmpty else { return PatternInstances(placed: placed, colorings: colorings) }
        // Each instance then has a coloring to itself, its own changed by
        // the ripples.
        let recolors = !(layer.map(plainLayers.contains) ?? false) && ripples.contains { $0.change.color != .none }
        if recolors {
            colorings = [.none]
            colorings.reserveCapacity(placed.count + 1)
        }
        let moves = moves, onlySwells = onlySwells, middle = geometry.cellMiddle, shown = raster.box.insetBy(dx: -2, dy: -2)
        var kept: [PlacedInstance] = []
        kept.reserveCapacity(placed.count)
        for index in placed.indices {
            let change = ripples.change(of: placed[index].instance, in: geometry, offset: offset, center: rippleCenter)
            placed[index].opacity *= change.opacity
            if moves {
                // Of no size, it is nowhere.
                guard change.scale > 1e-3 else { continue }
                if !change.isInPlace {
                    if onlySwells { placed[index].resting = placed[index].transform }
                    placed[index].transform = change.matrix(about: middle).concatenating(placed[index].transform)
                }
                guard art.applying(placed[index].transform).intersects(shown) else { continue }
            }
            if recolors {
                var color = changes[placed[index].coloring]
                if change.color != .none { color.matrix = change.color.matrix * color.matrix }
                placed[index].coloring = colorings.count
                colorings.append(color)
            }
            kept.append(placed[index])
        }
        return PatternInstances(placed: kept, colorings: colorings)
    }
}
