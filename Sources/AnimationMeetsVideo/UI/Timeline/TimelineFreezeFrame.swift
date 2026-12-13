import CoreMedia
import SwiftUI

// Add Freeze Frame (⌥F), from the Timeline menu: see docs/timeline.md,
// "Freeze frames".
extension TimelineView {
    /// The clips on this timeline that play video footage, which a freeze
    /// frame can be made from.
    var freezableClipIDs: Set<UUID> {
        let videos = Set(project.clips.filter { $0.kind == .video }.map(\.id))
        var ids = Set<UUID>()
        for layer in timeline.layers {
            for clip in layer.clips where clip.streams != .audio {
                if case .media(let assetID) = clip.source, videos.contains(assetID) { ids.insert(clip.id) }
            }
        }
        return ids
    }

    /// Holds the frame at the playhead of the clip of video there
    /// (`EditingProject.freezeFrameTarget`, picking among the selected
    /// clips as a split at the playhead does): the frame is read and kept
    /// with the project as a still, then put in at the playhead, the clip
    /// split around it. False when there is no clip to freeze. A failure
    /// to read or keep the frame is shown in an alert.
    @discardableResult
    func addFreezeFrame() -> Bool {
        var chosen = groupSelection
        if chosen.isEmpty, let selection, selection.timelineID == timelineID { chosen = [selection.timelineClipID] }
        guard let target = project.freezeFrameTarget(
            in: timelineID, at: livePlayheadTime, selected: chosen, locked: projectState?.lockedClipIDs ?? []
        ), let media = project.mediaClip(id: target.assetID) else {
            return false
        }
        let timelineID = timelineID
        // Where the package is now, followed if it was moved (F123).
        let packageURL = ProjectSession.packageNow(renderer?.packageURL)
        Task {
            do {
                let still = try await FreezeFrameCapture.capture(media, at: target.sourceTime, packageURL: packageURL)
                var added: UUID?
                host.dispatch(.editProject { added = $0.insertFreezeFrame(still, for: target, in: timelineID) })
                if added == nil {
                    // Nothing uses the picture just kept for it.
                    if let url = still.url { try? FileManager.default.removeItem(at: url) }
                    freezeFrameError = "The clip moved or changed while its frame was being read. Try again."
                }
            } catch {
                freezeFrameError = ErrorAdvice.sentence(for: error)
            }
        }
        return true
    }
}
