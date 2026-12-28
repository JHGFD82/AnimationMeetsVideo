import SwiftUI

/// The browser while the Shape Designer is open: the project's other shapes
/// and text, to put copies of in the design. Footage and timelines can't go
/// in one, so they aren't here until it closes.
struct DesignerAssets: View {
    let hud: KeyframeGraphHUDs
    let onAdd: (PlacedShape) -> Void
    /// A click beside the shapes, which picks none in the design either.
    var onDeselect: () -> Void = {}

    /// Where it is in the window: the card covers its lower part.
    @State private var frame = CGRect.zero
    /// The list's own, which a click beside the shapes can be anywhere in.
    @State private var height: CGFloat = 0

    var body: some View {
        let clipID = hud.effectDesign?.clipID
        let timelineID = clipID.flatMap { hud.project.timeline(holdingClip: $0)?.id } ?? hud.project.rootTimelineID
        let shapes = hud.project.placedShapes(activeIn: timelineID).filter { $0.clipID != clipID && $0.hasDesignedShapes }
        let covered = max(0, frame.maxY - (hud.designerCard?.top ?? .infinity))
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Assets")
                    .font(Design.Typeface.panelTitle)
                    .foregroundStyle(Design.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Design.Space.step)
                Text("Double-click to add to the design")
                    .font(Design.Typeface.micro)
                    .foregroundStyle(Design.textTertiary)
                    .lineLimit(1)
            }
            .frame(minHeight: 24)
            .padding(.horizontal, Design.Space.group)
            .padding(.vertical, Design.Space.close)
            Groove(axis: .horizontal)
            if shapes.isEmpty {
                Text("The project\u{2019}s other shapes and text show here, to add copies of to this design.")
                    .font(Design.Typeface.micro)
                    .foregroundStyle(Design.textTertiary)
                    .padding(Design.Space.group)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .sunken(.sunken)
            } else {
                ScrollView {
                    ShapeAssetSections(
                        shapes: shapes, width: frame.width - 2 * Design.Space.group, actions: ShapeAssetActions(addName: "Add to the Design", add: onAdd)
                    )
                        .padding(Design.Space.group)
                        .frame(maxWidth: .infinity, minHeight: max(0, height - covered), alignment: .top)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            // The tile picked is the one with the keys.
                            NSApp.keyWindow?.makeFirstResponder(nil)
                            onDeselect()
                        }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                // The last row clears the card.
                .contentMargins(.bottom, covered, for: .scrollContent)
                .sunken(.sunken)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
    }
}
