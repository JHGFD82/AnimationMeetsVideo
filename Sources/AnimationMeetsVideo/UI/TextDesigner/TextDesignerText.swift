import CoreMedia
import SwiftUI

/// The Text Designer's Text page: the words, typed in place, and all the
/// inspector has for them (font, paragraph, fill and stroke) at the left,
/// and every setting of the text with its keyframes, as the effects panel
/// lists them, at the right.
struct TextDesignerText<Settings: View>: View {
    let hud: KeyframeGraphHUDs
    let key: KeyframeDesignerKey
    let text: Effect
    let clip: TimelineClip
    let effects: EffectsPanelState
    let playhead: PlayheadState
    @ViewBuilder let settings: (UUID) -> Settings

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                groups
                    .padding(Design.Space.group)
                    .onMouseDown { _ in effects.pressedInInspector(of: clip) }
            }
            .numericFieldTabOrder()
            .panelSurface(.base)
            .frame(width: 330)
            .frame(maxHeight: .infinity)
            Groove(axis: .vertical)
            settings(text.id)
                .id(text.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private var groups: some View {
        if let timeline = hud.project.timeline(id: key.timelineID) {
            let clip = clip
            let now = PlayheadTime(playhead) {
                timeline.snappedToFrame(clip.shownSourceTime(atTimelineTime: $0, frame: timeline.frameDuration))
            }
            let onEdit: ((inout Effect) -> Void) -> Void = { change in
                hud.onEdit { $0.editEffect(text.id, ofClip: key.clipID, in: key.timelineID, change) }
            }
            let onSeek: (CMTime) -> Void = { hud.onSeek(clip.timelineTime(forShownSourceTime: $0, frame: timeline.frameDuration)) }
            VStack(alignment: .leading, spacing: Design.Space.group) {
                TextInspectorGroup(effect: text, prefix: nil, playhead: now, onEdit: onEdit, onSeek: onSeek)
                if !clip.effects.isPainted(byAnother: text) {
                    PaintInspectorGroup(effect: text, title: "Fill & Stroke", playhead: now, onEdit: onEdit, onSeek: onSeek)
                }
            }
            .environment(effects)
            .environment(\.parameterRowMenuTarget, ParameterRowMenuTarget(timelineID: key.timelineID, clip: clip))
            .environment(\.gradientHost, GradientHost(clip: clip, frameSize: timeline.frameSize))
        }
    }
}

/// The text's words over its motions, so that they can be changed while
/// what moves them is worked on.
struct TextDesignerWords: View {
    let text: Effect
    let onChange: (TextContent) -> Void

    @State private var selection = NSRange(location: 0, length: 0)

    var body: some View {
        TextWordsEditor(content: text.text ?? TextContent(), selection: $selection, onChange: onChange)
            .frame(height: 40)
            .background(Design.Surface.sunken.color, in: RoundedRectangle(cornerRadius: Design.Radius.control))
            .help("The words these motions move. The Text page has their font, color and the rest.")
            .padding(.horizontal, Design.Space.rail)
            .padding(.vertical, Design.Space.close)
    }
}
