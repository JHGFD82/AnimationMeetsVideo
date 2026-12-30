import CoreMedia
import SwiftUI

/// A heading of the Assets tab over the objects of one type.
struct AssetSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.close) {
            Text(title)
                .font(Design.Typeface.groupTitle)
                .foregroundStyle(Design.textSecondary)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Tiles of shapes under a heading for each type there is of them
/// (`ShapeAssetType`), in the types' order.
struct ShapeAssetSections: View {
    let shapes: [PlacedShape]
    let width: CGFloat
    let actions: ShapeAssetActions
    var isDraggable = false

    var body: some View {
        let byType = Dictionary(grouping: shapes, by: \.type)
        VStack(alignment: .leading, spacing: Design.Space.group) {
            ForEach(ShapeAssetType.allCases) { type in
                if let listed = byType[type] {
                    AssetSection(title: type.title) {
                        ShapeAssetGrid(shapes: listed, width: width, actions: actions, isDraggable: isDraggable)
                    }
                }
            }
        }
    }
}

/// What can be done with the shapes listed; nil for what there is no menu
/// item for.
struct ShapeAssetActions {
    /// What `add` does, as its menu and VoiceOver say it.
    let addName: String
    let add: (PlacedShape) -> Void
    /// The button went down on one, for the list around them to leave its
    /// click to them.
    var press: () -> Void = {}
    /// A click on one, which takes the place of what is picked elsewhere.
    var pick: (PlacedShape) -> Void = { _ in }
    /// One got the keys, or lost them.
    var focus: (PlacedShape, Bool) -> Void = { _, _ in }
    /// Opens one in its designer, for a double-click. Without it that adds
    /// one, or does nothing where it can be dragged in.
    var design: ((PlacedShape) -> Void)?
    /// Makes one like it.
    var duplicate: ((PlacedShape) -> Void)?
    /// Lists where it and its copies are.
    var findAll: ((PlacedShape) -> Void)?
    /// Deletes it and its copies, once agreed to.
    var delete: ((PlacedShape) -> Void)?
}

/// The project's shapes and text at the end of the browser's Assets tab, a
/// tile each: double-clicked one opens in its designer, on the timeline it
/// is on. Its menu and Return put a copy at the playhead of the timeline or
/// pattern in front, and a drag puts one where it is dropped. A copy on a
/// timeline is its own, and one in a pattern follows what it came from
/// (`EditingProject.followShapes`).
struct ShapeAssets: View {
    let timelineID: UUID
    let width: CGFloat
    let actions: ShapeAssetActions

    /// Read here and not handed in: the browser is drawn again only when
    /// the project's structure changes, and these when they look different.
    @Environment(ProjectState.self) private var projectState: ProjectState?

    var body: some View {
        let shapes = projectState?.value.placedShapes(activeIn: timelineID) ?? []
        if !shapes.isEmpty {
            ShapeAssetSections(shapes: shapes, width: width, actions: actions, isDraggable: true)
        }
    }
}

/// Tiles of shapes, as many to a row as fit `width`.
private struct ShapeAssetGrid: View {
    let shapes: [PlacedShape]
    let width: CGFloat
    let actions: ShapeAssetActions
    let isDraggable: Bool

    var body: some View {
        LazyVGrid(columns: AssetTiles.columns(in: width), spacing: Design.Space.step) {
            ForEach(shapes) { shape in
                ShapeAssetTile(shape: shape, actions: actions, isDraggable: isDraggable)
                    .equatable()
            }
        }
    }
}

/// The tiles of the Assets tab's objects.
enum AssetTiles {
    /// How tall a tile's picture is.
    static let height: CGFloat = 40

    static func columns(in width: CGFloat) -> [GridItem] {
        let count = max(1, Int((width + Design.Space.step) / (GeneratorsList.minimumTileWidth + Design.Space.step)))
        return Array(repeating: GridItem(.flexible(), spacing: Design.Space.step), count: count)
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
    let actions: ShapeAssetActions
    let isDraggable: Bool

    @State private var isHovering = false
    @State private var skimmer = TileSkimmer()
    @AppStorage(Preferences.browserSkimming) private var skimming = true
    @Environment(\.isEnabled) private var isEnabled
    /// Picked: what Return adds, and Delete deletes.
    @FocusState private var isFocused: Bool
    @Environment(ActivePanel.self) private var activePanel: ActivePanel?
    @Environment(BrowserSkim.self) private var editorSkim: BrowserSkim?
    /// The editor's, which make its picture for the viewer.
    @Environment(NestedTimelinePreviews.self) private var previews: NestedTimelinePreviews?

    /// The viewer's; nil beside a design, which the viewer is showing.
    private var skim: BrowserSkim? { isDraggable ? editorSkim : nil }

    private var skimTarget: BrowserSkim.Target? { previews?.skimTarget(of: shape) }

    nonisolated static func == (lhs: ShapeAssetTile, rhs: ShapeAssetTile) -> Bool {
        MainActor.assumeIsolated {
            lhs.shape == rhs.shape && lhs.actions.addName == rhs.actions.addName && lhs.isDraggable == rhs.isDraggable
                && (lhs.actions.design == nil) == (rhs.actions.design == nil)
        }
    }

    var body: some View {
        Group {
            if isDraggable {
                face(isSkimmed: true).overlay {
                    ShapeDragSource(
                        url: ShapeDragPayload(timelineID: shape.timelineID, clipID: shape.clipID).url, onPress: actions.press,
                        onClick: clicked, onDrag: { skim?.end() },
                        image: { ImageRenderer(content: face().frame(width: 90)).nsImage }
                    )
                }
            } else {
                face()
                    .onTapGesture(count: 2) { (actions.design ?? actions.add)(shape) }
                    .onTapGesture(perform: pick)
            }
        }
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(.return) {
            actions.add(shape)
            return .handled
        }
        .onKeyPress(keys: [.delete, .deleteForward]) { press in
            // The browser keeps the focus while another panel is worked in,
            // whose the keys are then.
            guard let delete = actions.delete, ActivePanel.hasKeys(.browser, activePanel), press.modifiers.isDisjoint(with: [.control, .option, .shift]) else { return .ignored }
            delete(shape)
            return .handled
        }
        .onChange(of: isFocused) { _, focused in actions.focus(shape, focused) }
        .onHover { isHovering = $0 }
        .contextMenu {
            if actions.design != nil { Button("\(designer.name)…", action: open) }
            Button(actions.addName) { actions.add(shape) }
            if let duplicate = actions.duplicate { Button("Duplicate at the Playhead") { duplicate(shape) } }
            if let findAll = actions.findAll { Button("Find All") { findAll(shape) } }
            if let delete = actions.delete {
                Divider()
                Button("Delete \(shape.type.noun.capitalized)") { delete(shape) }
            }
        }
        .help("\(shape.name), from \u{201C}\(shape.timelineName)\u{201D}. \(clicksHelp)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(shape.name), from \(shape.timelineName)")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("\(actions.addName).")
        .accessibilityAction { actions.add(shape) }
        .accessibilityActions {
            if actions.design != nil { Button(designer.openAction, action: open) }
            if skim != nil {
                Button("Skim Forward") { skim?.skim(skimTarget, by: 1) }
                Button("Skim Back") { skim?.skim(skimTarget, by: -1) }
            }
            if let duplicate = actions.duplicate { Button("Duplicate at the Playhead") { duplicate(shape) } }
            if let findAll = actions.findAll { Button("Find All") { findAll(shape) } }
            if let delete = actions.delete { Button("Delete \(shape.type.noun)") { delete(shape) } }
        }
    }

    private var clicksHelp: String {
        if actions.design != nil { return "Double-click: open in the \(designer.name)." }
        return isDraggable ? "Drag it onto the timeline." : "Double-click: \(actions.addName.lowercased())."
    }

    private func pick() {
        actions.pick(shape)
        isFocused = true
    }

    private func clicked(_ clicks: Int) {
        if clicks == 2 { return open() }
        pick()
        // With skimming off, a click shows the frame clicked.
        if !skimming { skimmer.show(in: skim) { skimTarget } }
    }

    private func open() {
        guard let design = actions.design else { return }
        skimmer.opened(in: skim)
        design(shape)
    }

    private var designer: EffectDesignerKind { .main(ofDrawing: shape.effects) }

    /// `isSkimmed`, its picture hears the pointer: not in the image dragged.
    private func face(isSkimmed: Bool = false) -> some View {
        VStack(spacing: Design.Space.close) {
            picture(isSkimmed: isSkimmed)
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

    @ViewBuilder
    private func picture(isSkimmed: Bool) -> some View {
        let canvas = Canvas { context, size in Self.draw(shape, size, in: &context) }
            .frame(height: AssetTiles.height)
        if isSkimmed {
            canvas.skimmedAcross(ShapeTileID(clipID: shape.clipID), in: skim) { across in
                skimmer.moved(to: across, skims: skimming && isEnabled, in: skim) { skimTarget }
            }
        } else {
            canvas
        }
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
