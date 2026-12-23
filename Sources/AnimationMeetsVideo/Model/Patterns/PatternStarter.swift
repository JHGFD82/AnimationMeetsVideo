import CoreGraphics
import CoreMedia

/// A pattern to begin from in place of an empty one: a layout, its cell, a
/// background and one clip of shapes, all of them ordinary and there to be
/// changed (docs/pattern-designer.md, "Starters").
enum PatternStarter: String, CaseIterable, Identifiable, Sendable {
    case dots, polkaDots, stripes, checks, bricks, halftone

    var id: Self { self }

    var name: String {
        switch self {
        case .dots: "Dots"
        case .polkaDots: "Polka Dots"
        case .stripes: "Stripes"
        case .checks: "Checks"
        case .bricks: "Bricks"
        case .halftone: "Halftone"
        }
    }

    /// One shape of the art, centered at `place` from the cell's Center.
    struct Shape: Equatable {
        var kind = EffectKind.ellipse
        var size: CGSize
        var place = CGPoint.zero
        var corners = 0.0
    }

    /// What it is made of, in whole pixels, so that its edges are sharp.
    struct Design: Equatable {
        var arrangement: PatternArrangement
        var cell: CGSize
        var shapes: [Shape]
        /// Whether its art fills the cell from edge to edge, and stops there.
        var isCut = false

        /// Gives `setup` its layout and cell, in place of what they were.
        func apply(to setup: inout PatternSetup, in frame: CGSize) {
            setup.cell.controls = PatternSetup(in: frame).cell.controls
            setup.arrange(arrangement)
            setup.cell.set(.cellSize, to: [Double(cell.width), Double(cell.height)])
        }
    }

    static let ink = [0.13, 0.19, 0.31, 1.0]
    static let paper = [0.96, 0.79, 0.45, 1.0]

    /// Its design for a frame of `frame`: about four to the frame's height.
    func design(in frame: CGSize) -> Design {
        // A multiple of 8, as Halftone's rows divide it so.
        let unit = max(16, (Double(frame.height) / 32).rounded(.down) * 8)
        // Drawn past the cell, which cuts them: they still reach its edge if
        // it is made larger.
        let past = max(Double(frame.width), Double(frame.height), 2 * unit)
        switch self {
        case .dots:
            return Design(arrangement: .layout(.grid), cell: CGSize(width: unit, height: unit), shapes: [Shape(size: CGSize(width: unit / 2, height: unit / 2))])
        case .polkaDots:
            return Design(arrangement: .brick, cell: CGSize(width: unit, height: unit / 2), shapes: [Shape(size: CGSize(width: unit * 3 / 8, height: unit * 3 / 8))])
        case .stripes:
            return Design(
                arrangement: .layout(.grid), cell: CGSize(width: unit, height: unit),
                shapes: [Shape(kind: .rectangle, size: CGSize(width: unit / 2, height: past))], isCut: true
            )
        case .checks:
            // One square to a cell: the next row's is half a cell along.
            return Design(
                arrangement: .brick, cell: CGSize(width: unit, height: unit / 2),
                shapes: [Shape(kind: .rectangle, size: CGSize(width: unit / 2, height: past))], isCut: true
            )
        case .bricks:
            let mortar = max(2, (unit / 16).rounded())
            return Design(
                arrangement: .brick, cell: CGSize(width: unit, height: unit / 2),
                shapes: [Shape(kind: .rectangle, size: CGSize(width: unit - mortar, height: unit / 2 - mortar), corners: (mortar / 2).rounded())]
            )
        case .halftone:
            // Rows of dots half a step apart, growing down the cell to its
            // middle and shrinking again, so its top and bottom meet. Every
            // other row lies on the cell's sides, and its neighbors' dots
            // are the other halves.
            let step = unit / 2, rows = 8
            let shapes = (0..<rows).map { row in
                let grown = (1 - cos(2 * .pi * Double(row) / Double(rows))) / 2
                let across = (step * (0.14 + 0.62 * grown)).rounded()
                return Shape(
                    size: CGSize(width: across, height: across),
                    place: CGPoint(x: row.isMultiple(of: 2) ? 0 : step / 2, y: Double(row - rows / 2) * step / 2)
                )
            }
            return Design(arrangement: .layout(.grid), cell: CGSize(width: step, height: Double(rows) * step / 2), shapes: shapes)
        }
    }
}

extension PatternStarter.Shape {
    fileprivate func effect(_ color: [Double]) -> Effect {
        var effect = Effect(kind: kind)
        effect.set(.shapeSize, to: [Double(size.width), Double(size.height)])
        effect.set(.shapePosition, to: [Double(place.x), Double(place.y)])
        effect.set(.fill, to: color)
        if corners > 0 { effect.set(.cornerRadius, to: [corners]) }
        return effect
    }
}

private extension Effect {
    mutating func set(_ kind: ControlKind, to values: [Double]) {
        changeControl(kind) { control in
            control.enabled = true
            control.number = AnimatedValue(ComponentValue(values: values))
        }
    }
}

extension EditingProject {
    /// Fills the empty pattern `timelineID` with `starter`: its layout and
    /// cell, in place of what they were, and a background under its art.
    /// They last as long as the pattern does. Nothing for one with clips.
    @discardableResult
    mutating func start(_ timelineID: UUID, with starter: PatternStarter) -> Bool {
        guard let empty = timeline(id: timelineID), empty.isPattern, !empty.hasClips else { return false }
        let design = starter.design(in: empty.frameSize)
        editPattern(timelineID) { design.apply(to: &$0, in: empty.frameSize) }
        guard let background = addShapeLayer(.solid, to: timelineID), let art = addShapeLayer(design.shapes[0].kind, to: timelineID) else { return false }
        editClip(background.clipID, in: timelineID) { $0.effects[0].set(.solidColor, to: PatternStarter.ink) }
        editClip(art.clipID, in: timelineID) { $0.effects = design.shapes.map { $0.effect(PatternStarter.paper) } }
        if design.isCut { updateLayer(art.layerID, in: timelineID) { $0.cellReach = .cutToCell } }
        return true
    }
}
