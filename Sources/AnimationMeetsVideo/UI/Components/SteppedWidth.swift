import SwiftUI

/// Content drawn in the widest of several steps that fits, for controls
/// that don't shrink, which in a narrow panel would run over what is beside
/// them or squeeze it.
///
/// Not with `ViewThatFits`: that measured every control in AppKit on every
/// layout pass, which each edit in the editor caused, and made dragging a
/// value lag. Each step is measured once here, again only when `key`
/// changes, and only the one shown is laid out.
struct SteppedWidth<Step: Hashable, Key: Hashable, Content: View>: View {
    /// From the widest.
    let steps: [Step]
    /// All that changes how wide a step is.
    let key: Key
    var alignment: Alignment = .leading
    /// A step, and whether it is only being measured, unseen: anything that
    /// does something as it appears is left out then, for its size.
    @ViewBuilder let content: (Step, _ isMeasured: Bool) -> Content

    @State private var measured = Measured()
    /// How much room there is.
    @State private var room: CGFloat?
    /// The step shown last, kept while the steps are measured again.
    @State private var last: Step?

    private struct Measured: Equatable {
        var key: Key?
        var widths: [Step: CGFloat] = [:]
    }

    private var isReady: Bool { measured.key == key && measured.widths.count == steps.count }

    private var step: Step {
        isReady ? WidthSteps.widest(of: steps, in: room, widths: measured.widths) ?? steps[0] : last ?? steps[0]
    }

    var body: some View {
        content(step, false)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: alignment)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { room = $0 }
            .background(alignment: .leading) {
                if !isReady { measuring }
            }
            .onChange(of: step, initial: true) { _, step in last = step }
    }

    /// The content in each step, unseen, until each has been measured.
    private var measuring: some View {
        ZStack(alignment: .leading) {
            ForEach(steps, id: \.self) { step in
                content(step, true)
                    .fixedSize(horizontal: true, vertical: false)
                    .onGeometryChange(for: CGFloat.self, of: \.size.width) { [key] width in
                        if measured.key != key { measured = Measured(key: key) }
                        measured.widths[step] = width
                    }
            }
        }
        // Afresh for each key, so every step says how wide it is.
        .id(key)
        .hidden()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

enum WidthSteps {
    /// The widest of `steps`, listed from the widest, that fits `room`, else
    /// the narrowest; the widest until the room is known.
    static func widest<Step: Hashable>(of steps: [Step], in room: CGFloat?, widths: [Step: CGFloat]) -> Step? {
        guard let room, !widths.isEmpty else { return steps.first }
        return steps.first { (widths[$0] ?? .infinity) <= room } ?? steps.last
    }
}
