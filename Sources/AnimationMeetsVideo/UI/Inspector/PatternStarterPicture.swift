import AppKit

/// A small picture of a starter, drawn from the design it makes, so that
/// the two can't differ.
@MainActor
enum PatternStarterPicture {
    static let size = CGSize(width: 84, height: 54)
    private static var made: [PatternStarter: NSImage] = [:]

    static func image(_ starter: PatternStarter) -> NSImage {
        if let image = made[starter] { return image }
        let image = NSImage(size: size, flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw(starter, in: rect, context)
            return true
        }
        made[starter] = image
        return image
    }

    private static func draw(_ starter: PatternStarter, in rect: CGRect, _ context: CGContext) {
        let frame = CGSize(width: 1920, height: 1080)
        let design = starter.design(in: frame)
        var setup = PatternSetup(in: frame)
        design.apply(to: &setup, in: frame)
        let geometry = setup.resolved(at: .zero).geometry
        // Half the frame from top to bottom, or a whole cell if that is more.
        let shown = max(frame.height / 2, design.cell.height)
        let placed = CGAffineTransform(translationX: rect.midX, y: rect.midY).scaledBy(x: rect.height / shown, y: rect.height / shown)

        context.clip(to: rect)
        context.setFillColor(color(PatternStarter.ink))
        context.fill(rect)
        context.setFillColor(color(PatternStarter.paper))
        // Cells cut with smoothed edges would leave a line between them.
        // What is cut is upright, so it needs none.
        context.setShouldAntialias(!design.isCut)
        for instance in geometry.instances(touching: rect, art: geometry.cellBox.insetBy(dx: -design.cell.width, dy: -design.cell.height), placedBy: placed) {
            context.saveGState()
            context.concatenate(geometry.move(instance).concatenating(placed))
            if design.isCut {
                context.addPath(geometry.cellPath)
                context.clip()
            }
            for shape in design.shapes {
                let box = CGRect(
                    x: shape.place.x - shape.size.width / 2, y: shape.place.y - shape.size.height / 2, width: shape.size.width, height: shape.size.height
                )
                if shape.kind == .ellipse {
                    context.fillEllipse(in: box)
                } else {
                    context.addPath(CGPath(roundedRect: box, cornerWidth: shape.corners, cornerHeight: shape.corners, transform: nil))
                    context.fillPath()
                }
            }
            context.restoreGState()
        }
    }

    private static func color(_ values: [Double]) -> CGColor {
        CGColor(srgbRed: values[0], green: values[1], blue: values[2], alpha: values[3])
    }
}
