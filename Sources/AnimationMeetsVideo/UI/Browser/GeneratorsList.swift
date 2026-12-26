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

/// The browser's Generators tab: text and the shapes, which aren't
/// effects but clips of their own (see docs/graphic-layers.md). One
/// dragged onto the timeline makes a clip where it lands; double-clicked,
/// it makes a clip at the playhead. Dropped on a text or shape clip,
/// or added to the selected one from its menu, it joins that clip, below
/// what is there, so text can follow the path of a shape above it.
struct GeneratorsList: View {
    /// Makes a clip of one at the playhead, and selects it.
    let onAdd: (EffectKind) -> Void
    /// Makes a clip as `onAdd` does and opens it in its designer.
    var onDesign: (EffectKind) -> Void = { _ in }
    /// Makes a pattern and opens it.
    var onNewPattern: () -> Void = {}
    /// Adds one to the selected text or shape clip; nil when none is
    /// selected.
    let onAddToSelected: ((EffectKind) -> Void)?

    /// The narrowest a tile goes, and the room between tiles, which the
    /// rule between them runs down.
    nonisolated static let minimumTileWidth: CGFloat = 84
    nonisolated static let tileSpacing: CGFloat = 8

    @State private var width: CGFloat = 0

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
                    ForEach(Array(EffectKind.generators.enumerated()), id: \.element) { index, kind in
                        tile(kind)
                            .padding(.vertical, Design.Space.step / 2)
                            .browserCellRule(gap: Self.tileSpacing, shown: index % count != 0)
                            .browserShelf(.bottom, bleed: Self.tileSpacing / 2)
                    }
                }
                .padding(Design.Space.group)
            }
            .sunken(.sunken)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }

            newInDesigner
                .padding(.horizontal, Design.Space.group)
                .padding(.vertical, Design.Space.step)
                .background(Design.Surface.base.color)
                .overlay(alignment: .top) { Groove() }

            Text("Drag onto the timeline, or double-click to add at the playhead.")
                .help("Double-clicking adds a clip at the playhead, on the selected clip\u{2019}s layer where there is room or on a new one. Dropped on a text or shape clip, it joins that clip.")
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
    /// Makes each kind of object there is a designer for, and opens it there.
    private var newInDesigner: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 116), spacing: Design.Space.close)], spacing: Design.Space.close) {
            Button { onDesign(.text) } label: { newLabel("New Text", EffectKind.text.systemImage) }
                .help("Add a text at the playhead and open it in the Text Designer")
            Menu {
                ForEach(EffectKind.generators.filter { EffectDesignerKind.designing($0) == .shape }) { kind in
                    Button(kind.name, systemImage: kind.systemImage) { onDesign(kind) }
                }
            } label: {
                newLabel("New Shape", "square.on.circle")
            }
            .help("Add a shape at the playhead and open it in the Shape Designer")
            Button { onDesign(.waveform) } label: { newLabel("New Waveform", EffectKind.waveform.systemImage) }
                .help("Add a waveform at the playhead and open it in the Waveform Designer")
            Button(action: onNewPattern) { newLabel("New Pattern", "square.grid.3x3") }
                .help("Make a pattern: art repeated without seams, drawn on a timeline of its own, which opens in the Pattern Designer")
        }
        .controlSize(.small)
    }

    private func newLabel(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
    }

    /// A generator's tile with what it does: dragged, double-clicked, from
    /// its menu and to VoiceOver.
    private func tile(_ kind: EffectKind) -> some View {
        // The double-click goes inside the drag: on the outside its tap
        // gesture takes the mouse down first, and the tile never starts a
        // drag.
        GeneratorTile(kind: kind)
            .onTapGesture(count: 2) { onAdd(kind) }
            .draggable(GeneratorDragPayload(kind: kind)) { GeneratorTile(kind: kind) }
            .contextMenu {
                Button("Add at the Playhead") { onAdd(kind) }
                if let designer = EffectDesignerKind.designing(kind) {
                    Button("Add and Open in \(designer.name)") { onDesign(kind) }
                }
                Button("Add to the Selected Clip") { onAddToSelected?(kind) }
                    .disabled(onAddToSelected == nil)
            }
            .accessibilityAction { onAdd(kind) }
            .accessibilityAction(named: "Add at the playhead") { onAdd(kind) }
            .accessibilityActions {
                if let designer = EffectDesignerKind.designing(kind) {
                    Button("Add and open in \(designer.name)") { onDesign(kind) }
                }
            }
            .accessibilityAction(named: "Add to the selected clip") {
                if let onAddToSelected {
                    onAddToSelected(kind)
                } else {
                    RefusalNotice.shared.tell("Select a text or shape clip on the timeline to add \(kind.name) to.")
                }
            }
    }
}

/// One generator in the tab: its glyph and name.
private struct GeneratorTile: View {
    let kind: EffectKind

    @State private var isHovering = false

    var body: some View {
        VStack(spacing: Design.Space.close) {
            Image(systemName: kind.systemImage)
                .font(Design.Typeface.glyphLarge)
                .foregroundStyle(isHovering ? Design.textPrimary : Design.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 40)
                .beveledChip(
                    fill: isHovering ? Design.Surface.floating.color : Design.Surface.overlay.color,
                    radius: Design.Radius.control
                )
            Text(kind.name)
                .font(Design.Typeface.micro)
                .foregroundStyle(Design.textSecondary)
                .lineLimit(1)
        }
        .padding(Design.Space.tight)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .editorAnimation(Design.Motion.select, value: isHovering)
        .help(kind == .text
              ? "Text: drag onto the timeline, or double-click to add a text at the playhead; type its words in the inspector"
              : "\(kind.name): drag onto the timeline, or double-click to add one at the playhead")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind.name)
        .accessibilityHint("Makes a \(kind == .text ? "text" : "shape") clip. Drag onto the timeline, or double-click to add one at the playhead.")
        .accessibilityAddTraits(.isButton)
    }
}
