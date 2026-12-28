import CoreMedia
import SwiftUI

/// The project's shapes and text at the end of the browser's Assets tab, a
/// tile each: double-clicked one opens in its designer, on the timeline it
/// is on. Its menu and Return put a copy at the playhead of the timeline or
/// pattern in front, and a drag puts one where it is dropped. The copy is
/// its own; changing one leaves the other.
struct ShapeAssets: View {
    let timelineID: UUID
    let width: CGFloat
    /// The button went down on one, for the list around them to leave its
    /// click to them.
    var onPress: () -> Void = {}
    /// A click on one, which takes the place of what is picked above.
    let onPick: () -> Void
    let onAdd: (PlacedShape) -> Void
    /// Opens one in its designer, for a double-click; nil while a pattern is
    /// designed, when a double-click does nothing.
    let onDesign: ((PlacedShape) -> Void)?
    var onDuplicate: ((PlacedShape) -> Void)?

    /// Read here and not handed in: the browser is drawn again only when
    /// the project's structure changes, and these when they look different.
    @Environment(ProjectState.self) private var projectState: ProjectState?

    var body: some View {
        let shapes = projectState?.value.placedShapes(activeIn: timelineID) ?? []
        if !shapes.isEmpty {
            VStack(alignment: .leading, spacing: Design.Space.close) {
                Text("Shapes")
                    .font(Design.Typeface.groupTitle)
                    .foregroundStyle(Design.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                ShapeAssetGrid(shapes: shapes, width: width, action: "Add a Copy at the Playhead", isDraggable: true, onPress: onPress, onPick: onPick, onAdd: onAdd, onDesign: onDesign, onDuplicate: onDuplicate)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Tiles of shapes, as many to a row as fit `width`.
struct ShapeAssetGrid: View {
    let shapes: [PlacedShape]
    let width: CGFloat
    /// What `onAdd` does, as its menu and VoiceOver say it.
    let action: String
    var isDraggable = false
    var onPress: () -> Void = {}
    var onPick: () -> Void = {}
    let onAdd: (PlacedShape) -> Void
    /// Opens one in its designer, for a double-click. Without it that adds
    /// one, or does nothing where it can be dragged in.
    var onDesign: ((PlacedShape) -> Void)?
    /// Makes one like it, in its menu; nil where there is no such item.
    var onDuplicate: ((PlacedShape) -> Void)?

    var body: some View {
        let count = max(1, Int((width + Design.Space.step) / (GeneratorsList.minimumTileWidth + Design.Space.step)))
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Design.Space.step), count: count), spacing: Design.Space.step) {
            ForEach(shapes) { shape in
                ShapeAssetTile(
                    shape: shape, action: action, isDraggable: isDraggable, onPress: onPress, onPick: onPick,
                    onDesign: onDesign.map { design in { design(shape) } }, onDuplicate: onDuplicate.map { duplicate in { duplicate(shape) } }, onAdd: { onAdd(shape) }
                )
                .equatable()
            }
        }
    }
}

/// A shape dragged from the Assets tab onto the timeline. It travels as an
/// `amv-shape:` URL, which targets for effects and generators leave alone.
struct ShapeDragPayload: Transferable, Equatable {
    private static let scheme = "amv-shape"

    var timelineID: UUID
    var clipID: UUID

    init(timelineID: UUID, clipID: UUID) {
        self.timelineID = timelineID
        self.clipID = clipID
    }

    init?(url: URL) {
        guard url.scheme == Self.scheme else { return nil }
        let ids = url.absoluteString.dropFirst(Self.scheme.count + 1).split(separator: "/").compactMap { UUID(uuidString: String($0)) }
        guard ids.count == 2 else { return nil }
        self.init(timelineID: ids[0], clipID: ids[1])
    }

    var url: URL { URL(string: "\(Self.scheme):\(timelineID.uuidString)/\(clipID.uuidString)")! }

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: { $0.url }, importing: { url in
            guard let payload = ShapeDragPayload(url: url) else { throw CocoaError(.coderInvalidValue) }
            return payload
        })
    }
}

extension ClipDropPayload {
    var shape: ShapeDragPayload? { ShapeDragPayload(url: url) }
}

private struct ShapeAssetTile: View, Equatable {
    let shape: PlacedShape
    let action: String
    let isDraggable: Bool
    let onPress: () -> Void
    let onPick: () -> Void
    let onDesign: (() -> Void)?
    let onDuplicate: (() -> Void)?
    let onAdd: () -> Void

    @State private var isHovering = false
    /// Picked: what Return adds.
    @FocusState private var isFocused: Bool

    nonisolated static func == (lhs: ShapeAssetTile, rhs: ShapeAssetTile) -> Bool {
        lhs.shape == rhs.shape && lhs.action == rhs.action && lhs.isDraggable == rhs.isDraggable
            && (lhs.onDesign == nil) == (rhs.onDesign == nil) && (lhs.onDuplicate == nil) == (rhs.onDuplicate == nil)
    }

    var body: some View {
        Group {
            if isDraggable {
                face.overlay {
                    ShapeDragSource(
                        url: ShapeDragPayload(timelineID: shape.timelineID, clipID: shape.clipID).url, onPress: onPress,
                        onClick: { clicks in if clicks == 2 { onDesign?() } else { pick() } },
                        image: { ImageRenderer(content: face.frame(width: 90)).nsImage }
                    )
                }
            } else {
                face
                    .onTapGesture(count: 2, perform: onDesign ?? onAdd)
                    .onTapGesture(perform: pick)
            }
        }
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(.return) {
            onAdd()
            return .handled
        }
        .onHover { isHovering = $0 }
        .contextMenu {
            if let onDesign { Button("\(designer.name)…", action: onDesign) }
            Button(action, action: onAdd)
            if let onDuplicate { Button("Duplicate", action: onDuplicate) }
        }
        .help("\(shape.name), from \u{201C}\(shape.timelineName)\u{201D}. \(clicksHelp)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(shape.name), from \(shape.timelineName)")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("\(action).")
        .accessibilityAction { onAdd() }
        .accessibilityActions {
            if let onDesign { Button(designer.openAction, action: onDesign) }
            if let onDuplicate { Button("Duplicate", action: onDuplicate) }
        }
    }

    private var clicksHelp: String {
        if onDesign != nil { return "Double-click: open in the \(designer.name)." }
        return isDraggable ? "Drag it onto the timeline." : "Double-click: \(action.lowercased())."
    }

    private func pick() {
        onPick()
        isFocused = true
    }

    private var designer: EffectDesignerKind { .main(ofDrawing: shape.effects) }

    private var face: some View {
        VStack(spacing: Design.Space.close) {
            Canvas { context, size in Self.draw(shape, size, in: &context) }
                .frame(height: 40)
                .beveledChip(fill: isHovering ? Design.Surface.floating.color : Design.Surface.well.color, radius: Design.Radius.control)
                .overlay {
                    if isFocused {
                        RoundedRectangle(cornerRadius: Design.Radius.control, style: .continuous).strokeBorder(Design.accent, lineWidth: 2)
                    }
                }
            Text(shape.name)
                .font(Design.Typeface.micro)
                .foregroundStyle(Design.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .contentShape(Rectangle())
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
