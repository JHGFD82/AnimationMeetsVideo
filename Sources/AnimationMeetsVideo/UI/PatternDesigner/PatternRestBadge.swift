import SwiftUI

/// Over the viewer while the pattern being designed is shown without its
/// ripples (docs/pattern-ripples.md, "In the designer"): says so, with a way
/// to see them.
struct PatternRestBadge: View {
    let design: PatternDesignController

    var body: some View {
        HStack(spacing: Design.Space.close) {
            Label("Ripple Shown at Rest", systemImage: "eye.slash")
                .font(Design.Typeface.label)
                .foregroundStyle(Design.textPrimary)
            Button("Show") { design.seesRipple = true }
                .controlSize(.small)
                .help("Show the finished pattern with its ripple. Art is edited where the layout places it, without the ripple.")
                .accessibilityLabel("Show Ripple")
        }
        .padding(.horizontal, Design.Space.step)
        .padding(.vertical, Design.Space.tight)
        .beveledChip(fill: Design.Surface.overlay.color, radius: Design.Radius.control, strong: true)
        .padding(.top, 10)
        .accessibilityElement(children: .contain)
    }
}
