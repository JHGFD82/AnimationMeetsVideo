import AppKit

/// A small picture of a layout for its menu: instances of one lopsided
/// shape in their cells, with the mirror lines and turning points drawn
/// in, since those are what limit the art (docs/pattern-designer.md,
/// "Layouts").
@MainActor
enum PatternLayoutPicture {
    static let size = CGSize(width: 54, height: 36)
    private static var made: [PatternArrangement: NSImage] = [:]

    static func image(_ arrangement: PatternArrangement) -> NSImage {
        if let image = made[arrangement] { return image }
        let geometry = geometry(of: arrangement)
        let image = NSImage(size: size, flipped: true) { rect in
            // Drawn again for each appearance, in its colors.
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw(geometry, in: rect, context)
            return true
        }
        made[arrangement] = image
        return image
    }

    /// The layout with cells of one size to the eye in every picture.
    static func geometry(of arrangement: PatternArrangement) -> PatternGeometry {
        var cell = PatternCell(width: 20, height: 15, size: 20)
        let layout: PatternLayout
        switch arrangement {
        case .brick:
            layout = .grid
            GridStyle.brick.apply(to: &cell)
        case .halfDrop:
            layout = .grid
            GridStyle.halfDrop.apply(to: &cell)
        case .layout(let picked): layout = picked
        }
        let scale = (300 / PatternGeometry(layout, cell).cellArea).squareRoot()
        cell.width *= scale
        cell.height *= scale
        cell.size *= scale
        return PatternGeometry(layout, cell)
    }

    private static func draw(_ geometry: PatternGeometry, in rect: CGRect, _ context: CGContext) {
        context.clip(to: rect)
        let toMiddle = CGAffineTransform(translationX: rect.midX, y: rect.midY)
        let instances = geometry.instances(touching: rect, art: geometry.cellBox, placedBy: toMiddle)
        // A hook, which no turn or flip leaves as it was.
        let reach = geometry.narrowestWidth
        let hook = CGMutablePath()
        hook.addLines(between: [
            CGPoint(x: -0.17, y: 0.2), CGPoint(x: -0.17, y: -0.2), CGPoint(x: 0.2, y: -0.2), CGPoint(x: -0.03, y: 0.02), CGPoint(x: -0.03, y: 0.2),
        ].map { CGPoint(x: $0.x * reach, y: $0.y * reach) })
        hook.closeSubpath()

        context.setLineWidth(0.5)
        for instance in instances {
            let move = geometry.move(instance).concatenating(toMiddle)
            context.saveGState()
            context.concatenate(move)
            context.addPath(geometry.cellPath)
            context.setStrokeColor(NSColor.tertiaryLabelColor.cgColor)
            context.strokePath()
            context.addPath(hook)
            context.setFillColor(NSColor.secondaryLabelColor.cgColor)
            context.fillPath()
            context.restoreGState()
        }
        let symmetries = geometry.symmetries()
        let far = rect.width + rect.height
        for instance in instances {
            let move = geometry.move(instance).concatenating(toMiddle)
            for (_, symmetry) in symmetries {
                switch symmetry {
                case .mirror(let point, let direction):
                    let middle = point.applying(move)
                    let end = CGPoint(x: point.x + direction.dx, y: point.y + direction.dy).applying(move)
                    let along = CGVector(dx: (end.x - middle.x) * far, dy: (end.y - middle.y) * far)
                    context.setStrokeColor(NSColor.controlAccentColor.cgColor)
                    context.setLineWidth(1)
                    context.strokeLineSegments(between: [
                        CGPoint(x: middle.x - along.dx, y: middle.y - along.dy), CGPoint(x: middle.x + along.dx, y: middle.y + along.dy),
                    ])
                case .turn(let center, _):
                    let point = center.applying(move)
                    context.setFillColor(NSColor.systemOrange.cgColor)
                    context.fillEllipse(in: CGRect(x: point.x - 1.75, y: point.y - 1.75, width: 3.5, height: 3.5))
                case .none, .slide, .glide:
                    break
                }
            }
        }
    }
}
