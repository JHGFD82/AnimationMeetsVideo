import CoreMedia
import SwiftUI

/// Under the Generators tab's tiles, the shapes and text the project has
/// already: a click puts a copy at the playhead of the timeline or pattern
/// in front. The copy is its own; changing one leaves the other.
struct PlacedShapesSection: View {
    /// The timeline a copy goes in.
    let timelineID: UUID
    let columns: [GridItem]
    let onAdd: (PlacedShape) -> Void

    /// Read here and not handed in: the browser is drawn again only when
    /// the project's structure changes, and these when they look different.
    @Environment(ProjectState.self) private var projectState: ProjectState?

    var body: some View {
        let shapes = projectState?.value.placedShapes(activeIn: timelineID) ?? []
        if !shapes.isEmpty {
            VStack(alignment: .leading, spacing: Design.Space.close) {
                Text("Shapes in This Project")
                    .font(Design.Typeface.groupTitle)
                    .foregroundStyle(Design.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: columns, spacing: Design.Space.step) {
                    ForEach(shapes) { shape in
                        PlacedShapeTile(shape: shape) { onAdd(shape) }.equatable()
                    }
                }
            }
            .padding([.horizontal, .bottom], Design.Space.group)
        }
    }
}

private struct PlacedShapeTile: View, Equatable {
    let shape: PlacedShape
    let action: () -> Void

    @State private var isHovering = false

    nonisolated static func == (lhs: PlacedShapeTile, rhs: PlacedShapeTile) -> Bool { lhs.shape == rhs.shape }

    var body: some View {
        Button(action: action) {
            VStack(spacing: Design.Space.close) {
                Canvas { context, size in Self.draw(shape, size, in: &context) }
                    .frame(height: 40)
                    .beveledChip(fill: isHovering ? Design.Surface.floating.color : Design.Surface.well.color, radius: Design.Radius.control)
                Text(shape.name)
                    .font(Design.Typeface.micro)
                    .foregroundStyle(Design.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(Design.Space.tight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .contextMenu { Button("Add a Copy at the Playhead", action: action) }
        .help("\(shape.name), from \u{201C}\(shape.timelineName)\u{201D}: click to put a copy at the playhead")
        .accessibilityLabel("\(shape.name), from \(shape.timelineName)")
        .accessibilityHint("Puts a copy at the playhead.")
    }

    /// Its shapes in their own colors, fitted to the tile, without the
    /// moves and looks after them.
    private static func draw(_ shape: PlacedShape, _ size: CGSize, in context: inout GraphicsContext) {
        let steps = StackFolding.steps(effects: shape.effects, anchorPoint: AnimatedValue(.zero), at: shape.time, center: .zero)
        let paints = steps.compactMap { step -> ShapeStep? in
            guard case .shape(let drawn) = step else { return nil }
            return drawn
        }.flatMap(\.paints)
        let box = paints.reduce(CGRect.null) { $0.union($1.area.boundingBoxOfPath) }
        guard !box.isNull, !box.isInfinite, max(box.width, box.height) > 0 else { return }
        let room = CGRect(origin: .zero, size: size).insetBy(dx: 5, dy: 5)
        let scale = min(room.width / max(box.width, 0.001), room.height / max(box.height, 0.001))
        let fit = CGAffineTransform(translationX: room.midX, y: room.midY).scaledBy(x: scale, y: scale).translatedBy(x: -box.midX, y: -box.midY)
        context.withCGContext { context in
            context.concatenate(fit)
            for paint in paints {
                context.saveGState()
                context.addPath(paint.area)
                if let gradient = paint.gradient {
                    context.clip()
                    GradientRendering.draw(gradient, in: context, covering: paint.area.boundingBoxOfPath, space: ShapeRendering.space)
                } else if paint.color.count == 4 {
                    context.setFillColor(CGColor(srgbRed: paint.color[0], green: paint.color[1], blue: paint.color[2], alpha: paint.color[3]))
                    context.fillPath()
                }
                context.restoreGState()
            }
        }
    }
}
