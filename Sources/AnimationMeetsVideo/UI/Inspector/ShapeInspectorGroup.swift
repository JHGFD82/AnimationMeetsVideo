import CoreMedia
import SwiftUI

/// A shape effect's own settings in the inspector (see
/// docs/graphic-layers.md, "Shapes"): a rectangle's size and corners, a
/// star's points and radii, its position; or for a Stroke effect, the
/// stroke it draws. A drawn shape's fill and stroke follow in a group of
/// their own (`PaintInspectorGroup`), as a Text effect's settings are in
/// `TextInspectorGroup`.
///
/// Set outright, not keyframed (that is the effects panel's), except for a
/// Text Animator or Text Behavior: they exist to animate, so their rows
/// keep the stopwatch and keyframe buttons. Driven by the `Effect` it is given alone.
struct ShapeInspectorGroup: View {
    let effect: Effect
    /// The timeline's frame, which a Solid's Fit to Frame sizes it to.
    let frameSize: CGSize
    let playhead: PlayheadTime
    let onEdit: ((inout Effect) -> Void) -> Void
    let onSeek: (CMTime) -> Void
    /// How it joins the shapes above it (`combiningNote(for:)`), or that a
    /// Waveform has none to follow (`followingNote(for:)`).
    var combiningNote: String?

    /// Where an SVG's drawing came from, and what of its file isn't drawn.
    static func svgNote(_ art: VectorArt?) -> String {
        guard let art else { return "Its drawing couldn't be read, so it draws nothing." }
        let from = "Drawn from \u{201C}\(art.name)\u{201D} in its own colors."
        guard !art.leftOut.isEmpty else { return from }
        return from + " Not drawn: " + art.leftOut.joined(separator: ", ") + "."
    }

    var body: some View {
        if effect.kind == .stroke {
            // A Stroke effect is all stroke, shown as a shape's is: its
            // color (a gradient laid over what it outlines,
            // docs/gradients.md), then the stroke's shape while it is on.
            PaintInspectorGroup(
                effect: effect, title: effect.displayName, showsFill: false, playhead: playhead, onEdit: onEdit, onSeek: onSeek
            )
        } else {
            // A shape's paint has its own group. A Waveform's, only those
            // of how it is set now, as a Text Behavior's.
            let kinds = effect.kind.controlKinds.filter {
                !EffectKind.paintControls.contains($0) && effect.waveformShows($0) && effect.behaviorShows($0)
            }
            InspectorGroup(effect.displayName, rowsOf: effect.id, controls: kinds.compactMap { effect.control($0)?.id }) {
                if effect.kind == .waveform {
                    WaveformGraphPicker(effect: effect, onEdit: onEdit)
                }
                InspectorControls(
                    effect: effect, kinds: kinds, playhead: playhead, keyframing: effect.kind.animatesText,
                    onEdit: onEdit, onSeek: onSeek
                )
                if let combiningNote {
                    Text(combiningNote)
                        .font(Design.Typeface.label)
                        .foregroundStyle(Design.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if effect.fitsToFrame {
                    Button("Fit to Frame") {
                        let at = playhead.current
                        onEdit { $0.fitToFrame(frameSize, at: at) }
                    }
                    .controlSize(.small)
                    .disabled(effect.control(.shapeSize)?.isAnimated ?? false)
                    .help("Make the solid the size of the timeline\u{2019}s frame")
                }
                if effect.kind == .svg {
                    Text(Self.svgNote(effect.vector))
                        .font(Design.Typeface.label)
                        .foregroundStyle(Design.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !effect.enabled {
                    Text("Turned off in the effects panel, so it draws nothing.")
                        .font(Design.Typeface.label)
                        .foregroundStyle(Design.textSecondary)
                }
            }
        }
    }
}
