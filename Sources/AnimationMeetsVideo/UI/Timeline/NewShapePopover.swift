import SwiftUI

/// The shapes a new shape layer can start with, from the shape button in
/// the timeline's header: one row each, which adds the layer at the
/// playhead (see docs/graphic-layers.md, "Shapes"), and SVG…, which asks
/// for SVG files and adds a layer drawing each ("SVG").
struct NewShapePopover: View {
    let onAdd: (EffectKind) -> Void
    let onChooseSVG: () -> Void
    var onNewPattern: () -> Void = {}

    var body: some View {
        PopoverFrame(width: Design.PopoverWidth.compact, spacing: 2) {
            Text("New at Playhead")
                .font(Design.Typeface.groupTitle)
                .foregroundStyle(Design.textSecondary)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, Design.Space.tight)
            ForEach(EffectKind.all.filter(\.offeredAsGenerator)) { kind in
                Button {
                    onAdd(kind)
                } label: {
                    Label(kind.name, systemImage: kind.systemImage)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                }
                // Its own style, not the header's icon buttons'.
                .buttonStyle(.borderless)
                .help(EffectDesignerKind.designing(kind).map { "Add a \(kind.name.lowercased()) at the playhead and open it in the \($0.name)" }
                    ?? "Add a \(kind.name.lowercased()) at the playhead")
            }
            Button {
                onChooseSVG()
            } label: {
                Label("SVG\u{2026}", systemImage: EffectKind.svg.systemImage)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("Choose SVG files; each becomes a shape clip at the playhead, drawn sharp at any size")
            Divider()
            Button {
                onNewPattern()
            } label: {
                Label("New Pattern", systemImage: "square.grid.3x3")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("Make a pattern: art repeated without seams, drawn on a timeline of its own, which opens in the Pattern Designer")
        }
    }
}
