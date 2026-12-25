import CoreGraphics
import Foundation

/// One clip's art as paths: what a pattern fills for all its instances at
/// once. In the pattern's pixels, measured from the cell's Center.
struct PatternArt {
    struct Paint {
        var area: CGPath
        /// Red, green and blue; its alpha is its part's.
        var color: [Double]
        var gradient: GradientPaint?
        /// From the gradient's own pixels to the area's.
        var gradientPlace = CGAffineTransform.identity
    }

    /// Paints that are filled together, in their order, the first at the
    /// bottom: opaque ones, whose instances are one shape, or a single
    /// see-through one.
    struct Part {
        var paints: [Paint]
        var alpha = 1.0
        /// Whether its gradient has an alpha of its own.
        var isSeeThrough = false
        /// The grades of its finished picture, in order.
        var grades: [[ColorOp]] = []
    }

    var parts: [Part] = []

    /// The art `steps` draw on nothing, `move` following them; nil when
    /// they take pixels to draw. `sound` gives what a Waveform hears.
    init?(_ steps: [ResolvedStep], frame: CGSize, then move: CGAffineTransform, sounds: [UUID: WaveformSound]) {
        struct Drawn {
            var paint: ShapeRendering.Paint
            var opacity = 1.0
            var grades: [[ColorOp]] = []
        }
        var drawn: [Drawn] = []
        var edges: [ShapeRendering.Edge] = []
        var outline: ShapeRendering.Edge?
        func add(_ paint: ShapeRendering.Paint) { drawn.append(Drawn(paint: paint)) }

        for step in steps {
            switch step {
            case .place(let matrix, let opacity):
                for index in drawn.indices {
                    drawn[index].paint.transform = drawn[index].paint.transform.concatenating(matrix)
                    drawn[index].opacity *= opacity
                }
                for index in edges.indices { edges[index].transform = edges[index].transform.concatenating(matrix) }
                if let edge = outline { outline?.transform = edge.transform.concatenating(matrix) }
            case .shape(let folded):
                let shape = ShapeRendering.following(folded, outline: outline, current: .identity)
                if case .text = shape.outline {} else { outline = ShapeRendering.Edge(area: shape.path, transform: .identity) }
                for paint in shape.paints {
                    add(ShapeRendering.Paint(area: paint.area, color: paint.color, gradient: paint.gradient, transform: .identity))
                }
                edges.append(ShapeRendering.Edge(area: shape.edge, transform: .identity))
            case .waveform(let folded):
                let wave = ShapeRendering.following(folded, outline: outline, current: .identity)
                for paint in WaveformDrawing.paints(wave, sound: sounds[wave.effectID], frame: CGRect(origin: .zero, size: frame)) {
                    add(ShapeRendering.Paint(area: paint.area, color: paint.color, gradient: paint.gradient, transform: .identity))
                    edges.append(ShapeRendering.Edge(area: paint.area, transform: .identity))
                }
            case .outlineStroke(let style):
                guard let around = ShapeRendering.union(of: edges, current: .identity) else { return nil }
                let area = style.area(around: around)
                let gradient = style.gradient?.placed(item: around.boundingBoxOfPath, frame: CGRect(origin: .zero, size: frame))
                add(ShapeRendering.Paint(area: area, color: style.color, gradient: gradient, transform: .identity))
                edges.append(ShapeRendering.Edge(area: area, transform: .identity))
            case .color(let ops):
                for index in drawn.indices { drawn[index].grades.append(ops) }
            case .pathMask(let mask) where mask.feather == 0 && mask.amount == 1:
                // A hard edge is cut from the paths themselves.
                let kept = mask.area
                for index in drawn.indices {
                    var toPaint = drawn[index].paint.transform
                    guard abs(toPaint.a * toPaint.d - toPaint.b * toPaint.c) > 1e-12 else { continue }
                    toPaint = toPaint.inverted()
                    guard let cut = kept.copy(using: &toPaint) else { continue }
                    drawn[index].paint.area = mask.keepsOutside
                        ? drawn[index].paint.area.subtracting(cut) : drawn[index].paint.area.intersection(cut)
                }
                edges = []
            case .mark:
                // Only a step that can't be drawn here reads it.
                continue
            case .pathMask, .subjectMask, .combinedMask, .matte, .blend, .look:
                return nil
            }
        }

        for item in drawn {
            let paint = item.paint
            var place = paint.transform.concatenating(move)
            guard item.opacity > 0, paint.gradient != nil || paint.color.count == 4, abs(place.a * place.d - place.b * place.c) > 1e-12,
                  let area = paint.area.copy(using: &place)?.normalized(using: .winding), !area.isEmpty
            else { continue }
            let art = Paint(area: area, color: Array(paint.color.prefix(3)), gradient: paint.gradient, gradientPlace: place)
            let own = paint.gradient == nil ? paint.color[3] : 1
            let isSeeThrough = paint.gradient?.fill.gradient.stops.contains { $0.color.count == 4 && $0.color[3] < 1 } ?? false
            guard own > 0 else { continue }
            if own == 1, !isSeeThrough, let last = parts.last, last.alpha == item.opacity, !last.isSeeThrough, last.grades == item.grades,
               lastIsWhole {
                parts[parts.count - 1].paints.append(art)
            } else {
                parts.append(Part(paints: [art], alpha: own * item.opacity, isSeeThrough: isSeeThrough, grades: item.grades))
            }
            lastIsWhole = own == 1 && !isSeeThrough
        }
    }

    /// Whether the last part's paints are opaque but for the opacity of the
    /// art as a whole, so another can be filled with them.
    private var lastIsWhole = false

    /// Keeps the art to `canvas`.
    mutating func limit(to canvas: CGRect) {
        for part in parts.indices {
            for paint in parts[part].paints.indices where !canvas.contains(parts[part].paints[paint].area.boundingBoxOfPath) {
                parts[part].paints[paint].area = parts[part].paints[paint].area.intersection(CGPath(rect: canvas, transform: nil))
            }
            parts[part].paints.removeAll { $0.area.isEmpty }
        }
        parts.removeAll { $0.paints.isEmpty }
    }
}

extension PatternArt.Paint {
    /// The same in another coloring.
    func changed(by change: ColorChange) -> PatternArt.Paint {
        var paint = self
        paint.color = change.applied(to: color)
        if var gradient {
            for index in gradient.fill.gradient.stops.indices {
                gradient.fill.gradient.stops[index].color = change.applied(to: gradient.fill.gradient.stops[index].color)
            }
            paint.gradient = gradient
        }
        return paint
    }
}
