import AppKit
import SwiftUI

/// A generator (text or a shape) being dragged from the browser onto the
/// timeline, where it makes a clip of its own. It travels as an
/// `amv-generator:` URL, like the app's other drags, so the drop targets
/// that take effects never mistake it for one: a generator isn't an
/// effect and goes into no footage clip's stack.
struct GeneratorDragPayload: Transferable {
    private static let scheme = "amv-generator"

    var kind: EffectKind

    init(kind: EffectKind) {
        self.kind = kind
    }

    init?(url: URL) {
        guard url.scheme == Self.scheme,
              let kind = EffectKind(rawValue: String(url.absoluteString.dropFirst(Self.scheme.count + 1))),
              kind.offeredAsGenerator
        else { return nil }
        self.kind = kind
    }

    var url: URL { URL(string: "\(Self.scheme):\(kind.rawValue)")! }

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: { $0.url }, importing: { url in
            guard let payload = GeneratorDragPayload(url: url) else { throw CocoaError(.coderInvalidValue) }
            return payload
        })
    }
}

extension ClipDropPayload {
    var generator: GeneratorDragPayload? { GeneratorDragPayload(url: url) }
}

/// What the Generators tab makes: one tile for each designer that makes a
/// clip or a pattern from nothing, and a Solid, which needs none.
enum NewObjectTile: CaseIterable, Identifiable {
    case text, shape, waveform, pattern, solid

    var id: Self { self }

    var name: String {
        switch self {
        case .text: "Text"
        case .shape: "Shape"
        case .waveform: "Waveform"
        case .pattern: "Pattern"
        case .solid: "Solid"
        }
    }

    var symbol: String {
        switch self {
        case .text: EffectKind.text.systemImage
        case .shape: "square.on.circle"
        case .waveform: EffectKind.waveform.systemImage
        case .pattern: "square.grid.3x3"
        case .solid: EffectKind.solid.systemImage
        }
    }

    /// The kinds it makes: the shapes have one tile between them. None for
    /// a pattern, which is a timeline of its own.
    var kinds: [EffectKind] {
        switch self {
        case .text: [.text]
        case .shape: EffectKind.generators.filter { EffectDesignerKind.designing($0) == .shape }
        case .waveform: [.waveform]
        case .pattern: []
        case .solid: [.solid]
        }
    }

    /// What dragging it onto the timeline makes; nothing for a pattern.
    var dragged: EffectKind? { kinds.first }

    var help: String {
        switch self {
        case .text: "Text: click to add one at the playhead and open it in the Text Designer, or drag it onto the timeline"
        case .shape: "Shape: click to choose one, added at the playhead and opened in the Shape Designer, or drag a rectangle onto the timeline"
        case .waveform: "Waveform: click to add one at the playhead and open it in the Waveform Designer, or drag it onto the timeline"
        case .pattern: "Pattern: art repeated without seams, drawn on a timeline of its own; click to make one and open it in the Pattern Designer"
        case .solid: "Solid: one flat color; click to add one at the playhead, or drag it onto the timeline"
        }
    }

    /// What VoiceOver adds to its name.
    var hint: String {
        switch self {
        case .shape: "Its actions add each shape at the playhead and open it in the Shape Designer."
        case .pattern: "Makes a pattern and opens it in the Pattern Designer."
        case .solid: "Adds a solid at the playhead."
        case .text, .waveform: "Adds one at the playhead and opens it in the \(name) Designer."
        }
    }
}

/// The browser's Generators tab: text, shapes, waveforms and patterns,
/// which aren't effects but clips of their own (see
/// docs/graphic-layers.md), each made in its designer. A click makes one at
/// the playhead and opens it there; dragged onto the timeline, it lands
/// where it is dropped and opens the same way. Dropped on a text or shape
/// clip, or added to the selected one from its menu, it joins that clip,
/// below what is there, so text can follow the path of a shape above it.
struct GeneratorsList: View {
    /// Makes a clip of one with no designer (a Solid) at the playhead, and
    /// selects it.
    let onAdd: (EffectKind) -> Void
    /// Makes a clip as `onAdd` does and opens it in its designer.
    var onDesign: (EffectKind) -> Void = { _ in }
    /// Makes a pattern and opens it.
    var onNewPattern: () -> Void = {}
    /// Adds one to the selected text or shape clip; nil when none is
    /// selected.
    let onAddToSelected: ((EffectKind) -> Void)?
    /// The timeline in front, and what puts a copy of a shape the project
    /// has in it (`PlacedShapesSection`); nil to list none.
    var placed: (timelineID: UUID, onAdd: (PlacedShape) -> Void)?

    /// The narrowest a tile goes, and the room between tiles, which the
    /// rule between them runs down.
    nonisolated static let minimumTileWidth: CGFloat = 84
    nonisolated static let tileSpacing: CGFloat = 8

    @State private var width: CGFloat = 0
    @State private var choosingShape = false

    /// As many tiles to a row as fit `width`, the grid's own padding
    /// taken off.
    nonisolated static func columnCount(width: CGFloat) -> Int {
        let room = width - 2 * Design.Space.group
        return max(1, Int((room + tileSpacing) / (minimumTileWidth + tileSpacing)))
    }

    var body: some View {
        let count = Self.columnCount(width: width)
        let columns = Array(repeating: GridItem(.flexible(), spacing: Self.tileSpacing), count: count)
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                // Ruled like a type case: a rule between tiles across, and
                // a shelf under each row, run out to meet its neighbours'.
                LazyVGrid(columns: columns, spacing: 0) {
                    ForEach(Array(NewObjectTile.allCases.enumerated()), id: \.element) { index, tile in
                        button(tile)
                            .padding(.vertical, Design.Space.step / 2)
                            .browserCellRule(gap: Self.tileSpacing, shown: index % count != 0)
                            .browserShelf(.bottom, bleed: Self.tileSpacing / 2)
                    }
                }
                .padding(Design.Space.group)
                if let placed { PlacedShapesSection(timelineID: placed.timelineID, columns: columns, onAdd: placed.onAdd) }
            }
            .sunken(.sunken)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }

            Text("Click to add at the playhead and open its designer, or drag onto the timeline.")
                .help("A new clip goes on the selected clip\u{2019}s layer where there is room, or on the next layer up that has some, or on a new one. Dropped on a text or shape clip, it joins that clip.")
                .font(Design.Typeface.micro)
                .foregroundStyle(Design.textTertiary)
                .padding(.horizontal, Design.Space.group)
                .padding(.vertical, Design.Space.step)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Design.Surface.base.color)
                .overlay(alignment: .top) { Groove() }
        }
    }
}

extension GeneratorsList {
    /// A tile with what it does: clicked, dragged, from its menu and to
    /// VoiceOver.
    @ViewBuilder
    private func button(_ tile: NewObjectTile) -> some View {
        // The click goes inside the drag: on the outside its tap gesture
        // takes the mouse down first, and the tile never starts a drag.
        let tapped = GeneratorTile(tile: tile)
            .onTapGesture { make(tile) }
        Group {
            if let dragged = tile.dragged {
                tapped.draggable(GeneratorDragPayload(kind: dragged)) { GeneratorTile(tile: tile) }
            } else {
                tapped
            }
        }
        .popover(isPresented: Binding(get: { tile == .shape && choosingShape }, set: { choosingShape = $0 })) {
            ShapeChoices(kinds: tile.kinds) { kind in
                choosingShape = false
                onDesign(kind)
            }
        }
        .contextMenu {
            switch tile {
            case .pattern:
                Button("New Pattern", action: onNewPattern)
            case .shape:
                ForEach(tile.kinds) { kind in Button("New \(kind.name)") { onDesign(kind) } }
                Menu("Add to the Selected Clip") {
                    ForEach(tile.kinds) { kind in Button(kind.name) { onAddToSelected?(kind) } }
                }
                .disabled(onAddToSelected == nil)
            case .text, .waveform, .solid:
                Button("New \(tile.name)") { make(tile) }
                Button("Add to the Selected Clip") { tile.kinds.forEach { onAddToSelected?($0) } }
                    .disabled(onAddToSelected == nil)
            }
        }
        .accessibilityAction { make(tile) }
        .accessibilityActions {
            if tile == .shape {
                ForEach(tile.kinds) { kind in Button("New \(kind.name.lowercased())") { onDesign(kind) } }
            }
            ForEach(tile.kinds) { kind in
                Button(tile == .shape ? "Add \(kind.name.lowercased()) to the selected clip" : "Add to the selected clip") { addToSelected(kind) }
            }
        }
    }

    private func make(_ tile: NewObjectTile) {
        switch tile {
        case .text: onDesign(.text)
        case .shape: choosingShape = true
        case .waveform: onDesign(.waveform)
        case .pattern: onNewPattern()
        case .solid: onAdd(.solid)
        }
    }

    private func addToSelected(_ kind: EffectKind) {
        if let onAddToSelected {
            onAddToSelected(kind)
        } else {
            RefusalNotice.shared.tell("Select a text or shape clip on the timeline to add \(kind.name) to.")
        }
    }
}

/// The shapes the Shape tile offers, each opened in the Shape Designer.
private struct ShapeChoices: View {
    let kinds: [EffectKind]
    let onChoose: (EffectKind) -> Void

    var body: some View {
        PopoverFrame(width: Design.PopoverWidth.compact, spacing: 2) {
            ForEach(kinds) { kind in
                Button { onChoose(kind) } label: {
                    Label(kind.name, systemImage: kind.systemImage)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("Add a \(kind.name.lowercased()) at the playhead and open it in the Shape Designer")
            }
        }
    }
}

/// One tile of the tab: its glyph and name.
private struct GeneratorTile: View {
    let tile: NewObjectTile

    @State private var isHovering = false

    var body: some View {
        VStack(spacing: Design.Space.close) {
            Image(systemName: tile.symbol)
                .font(Design.Typeface.glyphLarge)
                .foregroundStyle(isHovering ? Design.textPrimary : Design.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 40)
                .beveledChip(
                    fill: isHovering ? Design.Surface.floating.color : Design.Surface.overlay.color,
                    radius: Design.Radius.control
                )
            Text(tile.name)
                .font(Design.Typeface.micro)
                .foregroundStyle(Design.textSecondary)
                .lineLimit(1)
        }
        .padding(Design.Space.tight)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .editorAnimation(Design.Motion.select, value: isHovering)
        .help(tile.help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tile.name)
        .accessibilityHint(tile.hint)
        .accessibilityAddTraits(.isButton)
    }
}
