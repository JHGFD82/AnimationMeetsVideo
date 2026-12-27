import CoreMedia
import SwiftUI

/// The top of a designer that works on one thing of a clip on the picture,
/// an effect or a transition: Play, the time and a loop of the clip, then
/// the designer's own controls, and Undo, Redo, Cancel and Done.
struct EffectDesignerBar<Controls: View>: View {
    let hud: KeyframeGraphHUDs
    let tone: Design.ToolTone
    let key: KeyframeDesignerKey
    /// Nil in a picture of the designer.
    var session: KeyframeDesignSession?
    /// Whether the clip's stretch of the timeline is under the bar
    /// (`DesignerTimeStrip`): not for a designer that shows time itself.
    var showsTime = true
    @ViewBuilder let controls: () -> Controls

    var body: some View {
        VStack(spacing: 0) {
            bar
            if showsTime {
                DesignerTimeStrip(hud: hud, key: key)
                Groove(axis: .horizontal)
            }
        }
    }

    private var bar: some View {
        HStack(spacing: Design.Space.step) {
            ToolGlyph(tone: tone)
            PlayControls(hud: hud, frameRate: hud.project.timeline(id: key.timelineID)?.frameRate ?? 24)
            Toggle(isOn: Binding(get: { hud.loops(key) }, set: { hud.setLoops($0, over: key) })) {
                Image(systemName: Design.Symbol.loop)
            }
            .toggleStyle(.icon)
            .help(hud.loops(key) ? "Stop looping the clip" : "Play the clip round and round while you adjust it")
            .accessibilityLabel("Loop Clip")
            DesignerBeatsToggle()
            Groove(axis: .vertical).frame(height: 18)
            controls()
            Spacer(minLength: 0)
            KeyframeDesignerFooter(session: session, onDone: { hud.closeDesigner() }, onCancel: { hud.cancelDesigner() })
                .fixedSize()
        }
        .font(Design.Typeface.label)
        .controlSize(.small)
        .padding(.leading, Design.Space.rail)
        .frame(minHeight: 36)
        .rail(.raised)
    }

    /// A view of its own, since it alone follows playing.
    private struct PlayControls: View {
        let hud: KeyframeGraphHUDs
        let frameRate: Double

        var body: some View {
            let playing = hud.playback?.isPlaying == true
            let time = playing ? hud.playback?.currentTime ?? hud.playhead : hud.playhead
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
                .frame(width: 100)
                .accessibilityLabel("Playhead")
                .accessibilityValue(time.timecode(frameRate: frameRate))
        }
    }
}

extension KeyframeGraphHUDs {
    /// Whether the loop is on over part of `key`'s clip.
    func loops(_ key: KeyframeDesignerKey) -> Bool {
        guard let loop = playback?.loop, loop.isOn else { return false }
        return region(loop.region, isOver: key)
    }

    private func region(_ region: LoopRegion?, isOver key: KeyframeDesignerKey) -> Bool {
        guard let region, let clip = project.clipAndLayer(key.clipID, in: key.timelineID)?.clip else { return false }
        return region.start < clip.endOffset && region.end > clip.startOffset
    }

    /// Loops `key`'s clip: the region there is, if it is over the clip,
    /// and else one the clip's length; or turns the loop off.
    func setLoops(_ on: Bool, over key: KeyframeDesignerKey) {
        guard let loop = playback?.loop, on != loops(key) else { return }
        if !on || region(loop.region, isOver: key) {
            loop.toggle()
        } else if let timeline = project.timeline(id: key.timelineID), let clip = project.clipAndLayer(key.clipID, in: key.timelineID)?.clip,
                  let made = timeline.resolvedLoop(from: clip.startOffset, to: clip.endOffset, within: GraphLoopBar.limits(clip: clip, timeline: timeline)) {
            loop.draw(LoopRegion(start: made.start, end: made.end))
        }
        if loop.isOn { TimelineAreaLayout.showLoopRow() }
    }

    /// Loops from `start` to `end`, within `key`'s clip (or, past its ends
    /// too, anywhere in the timeline), and goes there.
    func loop(from start: CMTime, to end: CMTime, over key: KeyframeDesignerKey, pastClip: Bool = false) {
        guard let loop = playback?.loop, let timeline = project.timeline(id: key.timelineID),
              let clip = project.clipAndLayer(key.clipID, in: key.timelineID)?.clip,
              let made = timeline.resolvedLoop(from: start, to: end, within: GraphLoopBar.limits(clip: pastClip ? nil : clip, timeline: timeline))
        else { return }
        loop.draw(LoopRegion(start: made.start, end: made.end))
        TimelineAreaLayout.showLoopRow()
        onSeek(made.start)
    }

    /// The source time of `key`'s clip shown now: the player's while it
    /// plays, the playhead's while it doesn't, held in the clip. Not
    /// `followingPlay`, always the playhead's, for a view that needn't be
    /// drawn again with every frame.
    func sourceTime(of key: KeyframeDesignerKey, followingPlay: Bool = true) -> CMTime {
        guard let clip = project.clipAndLayer(key.clipID, in: key.timelineID)?.clip, let timeline = project.timeline(id: key.timelineID) else { return .zero }
        return clip.shownSourceTime(atTimelineTime: timelineTime(over: key, followingPlay: followingPlay), frame: timeline.frameDuration)
    }

    /// The same moment in the timeline's time.
    func timelineTime(over key: KeyframeDesignerKey, followingPlay: Bool = true) -> CMTime {
        guard let clip = project.clipAndLayer(key.clipID, in: key.timelineID)?.clip, let timeline = project.timeline(id: key.timelineID) else { return .zero }
        let playing = followingPlay && playback?.isPlaying == true
        return CMTimeMaximum(clip.startOffset, CMTimeMinimum(
            timeline.snappedToFrame(playing ? playback?.currentTime ?? playhead : playhead), CMTimeSubtract(clip.endOffset, timeline.frameDuration)
        ))
    }

    /// Whether a Keyframing effect writes the setting `kind` of an effect of
    /// `key`'s clip.
    func isDriven(_ kind: ControlKind, of effectID: UUID, _ key: KeyframeDesignerKey) -> Bool {
        guard let clip = project.clipAndLayer(key.clipID, in: key.timelineID)?.clip, let control = clip.effect(id: effectID)?.control(kind) else { return false }
        return clip.effects.contains { $0.keyframing?.target == .control(effectID: effectID, controlID: control.id) }
    }
}
