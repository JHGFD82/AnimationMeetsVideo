import SwiftUI

/// The browser while the Shape Designer is open: the project's other shapes
/// and text, to put copies of in the design. Footage and timelines can't go
/// in one, so they aren't here until it closes.
struct DesignerAssets: View {
    let hud: KeyframeGraphHUDs
    let onAdd: (PlacedShape) -> Void

    /// Where it is in the window: the card covers its lower part.
    @State private var frame = CGRect.zero

    var body: some View {
        let clipID = hud.effectDesign?.clipID
        let timelineID = clipID.flatMap { hud.project.timeline(holdingClip: $0)?.id } ?? hud.project.rootTimelineID
        let shapes = hud.project.placedShapes(activeIn: timelineID).filter { $0.clipID != clipID && $0.hasDesignedShapes }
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
                    ShapeAssetGrid(shapes: shapes, width: frame.width - 2 * Design.Space.group, action: "Add to the Design", onAdd: onAdd)
                        .padding(Design.Space.group)
                }
                // The last row clears the card.
                .contentMargins(.bottom, max(0, frame.maxY - (hud.designerCard?.top ?? .infinity)), for: .scrollContent)
                .sunken(.sunken)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
    }
}
