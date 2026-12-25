import AppKit
import CoreMedia

/// Corrections of where a song is sung, made on its Music clips.
extension TimelineView {
    /// Takes `sung` as where the clip's song is sung, in every clip of it;
    /// nil goes back to what listening finds.
    func correctSinging(of clip: TimelineClip, to sung: SungRanges?) {
        guard case .media(let id) = clip.source else { return }
        host.dispatch(.editProject { $0.correctSinging(sung, ofAsset: id) })
    }

    /// Does `command` at the playhead. Beeps when the playhead isn't over
    /// the clip, or there is nothing there for it to do.
    func correctSinging(of clip: TimelineClip, by command: SingingCommand) {
        let time = livePlayheadTime
        guard case .media(let id) = clip.source, let media = project.mediaClip(id: id),
              clip.startOffset <= time, time < clip.endOffset,
              let sung = SungRangesCache.shared.singing(in: media, starts: false)
        else { return NSSound.beep() }
        let moment = media.fileTime(forSourceTime: clip.sourceTime(atTimelineTime: time)).seconds
        let corrected = sung.applying(command, at: moment, backwards: clip.isReversed)
        guard corrected != sung else { return NSSound.beep() }
        correctSinging(of: clip, to: corrected)
    }
}
