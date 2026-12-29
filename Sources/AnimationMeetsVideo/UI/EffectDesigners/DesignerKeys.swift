import AppKit
import CoreMedia
import SwiftUI

extension View {
    /// The keys every designer over a clip has for its time, since the
    /// timeline's own are behind its card: J, K and L play backward, stop
    /// and play forward, Home and End go to the clip's ends, and with the
    /// viewer active the arrows step the playhead a frame, ten with Shift.
    /// The designer's menu has the clip's ends and its loop from here.
    /// In the card the arrows are its lists' and lanes'. Space and the loop's keys
    /// are heard by `KeyframeGraphHUDs`, for its graph windows too.
    func designerKeys(_ hud: KeyframeGraphHUDs, _ key: KeyframeDesignerKey) -> some View {
        modifier(DesignerKeys(hud: hud, key: key))
    }
}

private struct DesignerKeys: ViewModifier {
    let hud: KeyframeGraphHUDs
    let key: KeyframeDesignerKey

    @Environment(ActivePanel.self) private var activePanel: ActivePanel?

    func body(content: Content) -> some View {
        content
            .background(KeyPressMonitor(handler: handle))
            .focusedSceneValue(\.designerTime, DesignerTime(hud: hud, key: key, loops: hud.loops(key), goToEnd: { go(toEnd: $0) }))
    }

    private func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard flags.isDisjoint(with: [.command, .option, .control]), !event.isForFocusedControl, !DragEscape.isActive else { return false }
        switch event.keyCode {
        case 123, 124:
            guard activePanel?.current == .viewer else { return false }
            step(by: (event.keyCode == 123 ? -1 : 1) * (flags.contains(.shift) ? 10 : 1))
            return true
        case 115, 119:
            guard flags.isEmpty else { return false }
            go(toEnd: event.keyCode == 119)
            return true
        default: break
        }
        guard flags.isEmpty, let playback = hud.playback else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "j": playback.shuttle(forward: false)
        case "k": playback.pause()
        case "l": playback.shuttle(forward: true)
        default: return false
        }
        return true
    }

    private func step(by frames: Int) {
        guard let timeline = hud.project.timeline(id: key.timelineID) else { return }
        let now = hud.timelineTime(over: key, followingPlay: false)
        // The player holds it to what the designer works on.
        hud.onSeek(timeline.snappedToFrame(CMTimeAdd(now, CMTimeMultiply(timeline.frameDuration, multiplier: Int32(frames)))))
    }

    private func go(toEnd: Bool) {
        guard let timeline = hud.project.timeline(id: key.timelineID),
              let clip = hud.project.clipAndLayer(key.clipID, in: key.timelineID)?.clip else { return }
        seek(toEnd ? clip.endOffset : clip.startOffset, in: timeline)
    }

    /// Within the clip, whose last frame starts before its end.
    private func seek(_ time: CMTime, in timeline: Timeline) {
        guard let clip = hud.project.clipAndLayer(key.clipID, in: key.timelineID)?.clip else { return }
        let last = CMTimeSubtract(clip.endOffset, timeline.frameDuration)
        hud.onSeek(CMTimeMaximum(clip.startOffset, CMTimeMinimum(timeline.snappedToFrame(time), last)))
    }
}
