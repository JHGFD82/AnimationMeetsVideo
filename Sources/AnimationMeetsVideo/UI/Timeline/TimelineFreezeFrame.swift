import CoreMedia
import SwiftUI

// Add Freeze Frame (⌥F), from the Clip menu: see docs/timeline.md,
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

    /// Keeps the frame at the playhead of the clip of video there
    /// (`EditingProject.freezeFrameTarget`, picking among the selected
    /// clips as a split at the playhead does) as a still in Assets, picked
    /// and scrolled to. The timeline stays as it is. False when there is no clip to freeze. A failure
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
        // Where the package is now, followed if it was moved (F123).
        let packageURL = ProjectSession.packageNow(renderer?.packageURL)
        Task {
            do {
                let still = try await FreezeFrameCapture.capture(media, at: target.shownTime, packageURL: packageURL)
                var added = false
                host.dispatch(.editProject { added = $0.addFreezeFrame(still, of: target) })
                guard added else {
                    // Nothing uses the picture just kept for it.
                    if let url = still.url { try? FileManager.default.removeItem(at: url) }
                    freezeFrameError = "The video was removed from the project while its frame was being read."
                    return
                }
                // Once the browser has the project with it.
                DispatchQueue.main.async {
                    NotificationCenter.default.post(
                        name: .revealInBrowser, object: MediaPiece(assetID: still.id, start: .zero, end: still.duration)
                    )
                }
            } catch {
                freezeFrameError = ErrorAdvice.sentence(for: error)
            }
        }
        return true
    }
}
