import SwiftUI

/// A color well whose changes, as the color panel's sliders and wheel are
/// dragged, are held to one side of the project and written to it when they
/// have paused for a moment (`HeldColorChange`).
struct HeldColorWell: View {
    let name: String
    let selection: Binding<CGColor>
    var supportsOpacity = true

    @Environment(\.projectHistory) private var history
    @Environment(ProjectState.self) private var projectState: ProjectState?
    @State private var held = HeldColorChange()

    var body: some View {
        ColorPicker(
            name,
            selection: Binding(get: { held.picked ?? selection.wrappedValue }, set: { color in
                held.change(to: color, in: projectState, history: history) { selection.wrappedValue = $0 }
            }),
            supportsOpacity: supportsOpacity
        )
    }
}

/// A stream of colors from the color panel, as its sliders and wheel are
/// dragged: held to one side of the project (`ProjectState.hold`) and
/// written to it when it has paused for a moment, as one undo step.
@MainActor @Observable
final class HeldColorChange {
    /// The color picked last, for the well to show until the project has it.
    private(set) var picked: CGColor?
    @ObservationIgnored private var isHolding = false
    @ObservationIgnored private var settle: Task<Void, Never>?
    /// Ends the hold and writes the last color.
    @ObservationIgnored private var write: (() -> Void)?

    /// How long the color must hold still for the project to take it.
    private static let pause = Duration.milliseconds(400)

    func change(to color: CGColor, in projectState: ProjectState?, history: ProjectHistory?, write: @escaping (CGColor) -> Void) {
        guard let projectState else { return write(color) }
        if !isHolding {
            isHolding = true
            history?.beginGesture()
            projectState.beginHold()
        }
        picked = color
        projectState.hold { write(color) }
        self.write = {
            // A designer that closed meanwhile has kept the color, or put
            // back the one before it (`ProjectHistory.settleGesture`).
            guard history?.isInGesture != false else { return }
            projectState.endHold()
            write(color)
            history?.endGesture()
        }
        settle?.cancel()
        settle = Task { [weak self] in
            try? await Task.sleep(for: Self.pause)
            guard !Task.isCancelled else { return }
            self?.finish()
        }
    }

    /// Has the project take the last color. The well goes on showing it
    /// until the project's has reached it, unless what comes next is
    /// something else's color.
    func finish(keepsShowing: Bool = true) {
        guard isHolding else { return }
        settle?.cancel()
        isHolding = false
        write?()
        write = nil
        guard keepsShowing else { return picked = nil }
        settle = Task { [weak self] in
            // Until the project's color has reached the well.
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            self?.picked = nil
        }
    }
}
