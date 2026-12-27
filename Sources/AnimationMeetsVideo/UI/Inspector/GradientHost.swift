import CoreMedia
import SwiftUI

/// The clip whose gradients a panel shows, for what the rows can't tell
/// from the control alone: the size a gradient lies over, which its angle
/// is measured in, and the control to highlight for its handles.
struct GradientHost: Equatable {
    var clip: TimelineClip
    var frameSize: CGSize

    /// What the points of `control`'s gradient are shares of at `time` (in
    /// the clip's source time), in the frame's pixels; the frame for a
    /// shape that draws nothing.
    func size(of control: EffectControl, at time: CMTime) -> CGSize {
        guard let effect = clip.effects.first(where: { $0.controls.first(id: control.id) != nil }) else { return frameSize }
        let context = HandleContext(clip: clip, sourceTime: time, frameSize: frameSize, pictureRect: CGRect(origin: .zero, size: frameSize))
        return GradientHandles(effectID: effect.id, controlID: control.id).size(context) ?? frameSize
    }
}

extension EnvironmentValues {
    /// Nil outside a selected clip's panels.
    @Entry var gradientHost: GradientHost?
    /// Whether a gradient's bar and stops are drawn large: in a designer's
    /// settings, whose control column has the room.
    @Entry var hasRoomForGradients = false
}

extension View {
    /// Highlights `control` with a press on its row in the inspector while
    /// it paints a gradient, outlines it while it is, and gives VoiceOver
    /// an action for it (see docs/gradients.md, "Where it lies").
    func highlightsGradient(_ control: EffectControl) -> some View {
        modifier(GradientHighlight(control: control))
    }
}

private struct GradientHighlight: ViewModifier {
    let control: EffectControl
    @Environment(\.gradientHost) private var host
    @Environment(EffectsPanelState.self) private var effectsState: EffectsPanelState?

    func body(content: Content) -> some View {
        if control.kind.takesGradient, let host, let effectsState {
            let paints = control.paint != nil
            content
                .padding(4)
                .selectedRow(paints && effectsState.selectedControlID == control.id)
                .onMouseDown { _ in if paints { effectsState.highlight(control.id, in: host.clip) } }
                .padding(-4)
                .accessibilityElement(children: .contain)
                .accessibilityActions {
                    if paints { Button("Show Handles in Viewer") { effectsState.highlight(control.id, in: host.clip) } }
                }
        } else {
            content
        }
    }
}
