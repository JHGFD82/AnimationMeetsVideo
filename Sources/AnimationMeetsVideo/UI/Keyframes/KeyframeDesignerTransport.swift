import SwiftUI

/// The same play, timecode and skimming controls as the other designers.
/// Only this row follows playback; the settings stay at the parked time.
struct KeyframeDesignerTransport: View {
    let hud: KeyframeGraphHUDs
    let frameRate: Double

    var body: some View {
        let playing = hud.playback?.isPlaying == true
        let time = playing ? hud.playback?.currentTime ?? hud.playhead : hud.playhead
        HStack(spacing: Design.Space.step) {
            ToolGlyph(tone: .keyframeDesigner)
            Button(action: hud.onTogglePlayback) {
                Image(systemName: playing ? Design.Symbol.pause : Design.Symbol.play)
                    .frame(width: 18)
            }
            .buttonStyle(.icon)
            .help(playing ? "Pause (Space)" : "Play (Space)")
            .accessibilityLabel(playing ? "Pause" : "Play")
            Text(time.timecode(frameRate: frameRate))
                .font(Design.Typeface.timecode)
                .foregroundStyle(Design.textPrimary)
                .frame(width: 104, alignment: .leading)
                .accessibilityLabel("Playhead")
                .accessibilityValue(time.timecode(frameRate: frameRate))
            Groove(axis: .vertical).frame(height: 18)
            GraphSkimToggle(hud: hud)
            GraphLoopToggle()
            DesignerBeatsToggle()
            PastClipEndsToggle(hud: hud)
            Spacer()
        }
        .controlSize(.small)
        .frame(minHeight: 28)
        .padding(.horizontal, Design.Space.rail)
        .padding(.vertical, Design.Space.close)
        .rail(.raised)
    }
}

/// Lets the playhead and new keyframes outside the clip
/// (`KeyframeGraphHUDs.goesPastClip`).
struct PastClipEndsToggle: View {
    @Bindable var hud: KeyframeGraphHUDs

    var body: some View {
        Toggle(isOn: $hud.goesPastClip) { Image(systemName: Design.Symbol.pastClipEnds) }
            .toggleStyle(.icon)
            .help(hud.goesPastClip
                  ? "Past Clip Ends on: the playhead and new keyframes can go outside the clip"
                  : "Past Clip Ends off: the playhead and new keyframes stay on the clip")
            .accessibilityLabel("Past Clip Ends")
    }
}
