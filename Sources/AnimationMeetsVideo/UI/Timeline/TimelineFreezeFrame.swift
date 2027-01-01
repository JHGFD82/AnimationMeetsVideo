import CoreMedia
import SwiftUI

// Add Freeze Frame (⌥F), from the Clip menu and a clip's own: see
// docs/timeline.md, "Freeze frames".
extension TimelineView {
    /// The clips on this timeline that show something, where a freeze frame
    /// can be made.
    var freezableClipIDs: Set<UUID> { Set(project.freezableClips(in: timeline).map(\.id)) }

    /// Keeps all that the timeline shows at the playhead
    /// (`EditingProject.freezeFrameSource`) as a still in Assets, picked and
    /// scrolled to. The timeline stays as it is. With `clipID`, keeps that
    /// clip alone. False, saying why, where there is nothing to keep. A
    /// failure to draw or keep the frame is shown in an alert.
    @discardableResult
    func addFreezeFrame(ofClip clipID: UUID? = nil) -> Bool {
        let time = livePlayheadTime
        let found = if let clipID {
            project.freezeFrameSource(ofClip: clipID, in: timelineID, at: time)
        } else {
            project.freezeFrameSource(in: timelineID, at: time)
        }
        guard let source = found else {
            RefusalNotice.shared.tell(clipID == nil
                ? "Nothing shows at the playhead to make a freeze frame of."
                : "The playhead isn\u{2019}t on this clip. Put it on the frame to keep.")
            return false
        }
        FreezeFrames.add(packageURL: renderer?.packageURL, edit: { [host] edit in host.dispatch(.editProject(edit)) }) { [project, copies = renderer?.viewerCopies.index] packageURL in
            try await FreezeFrameCapture.capture(source, in: project, copies: copies, packageURL: packageURL)
        } adding: { project, still in
            if case .footage(let target) = source { return project.addFreezeFrame(still, of: target) }
            project.addFreezeFrame(still)
            return true
        } failed: {
            freezeFrameError = $0
        }
        return true
    }
}

/// Makes a freeze frame's still, puts it in the project, and has the browser
/// show it, for the timeline and the scene splitter.
@MainActor
enum FreezeFrames {
    static func add(
        packageURL: URL?, edit: @escaping (@escaping (inout EditingProject) -> Void) -> Void,
        making make: @escaping (URL?) async throws -> MediaClip,
        adding add: @escaping (inout EditingProject, MediaClip) -> Bool, failed: @escaping (String) -> Void
    ) {
        // Where the package is now, followed if it was moved (F123).
        let packageURL = ProjectSession.packageNow(packageURL)
        Task {
            do {
                let still = try await make(packageURL)
                var added = false
                edit { added = add(&$0, still) }
                guard added else {
                    // Nothing uses the picture just kept for it.
                    if let url = still.url { try? FileManager.default.removeItem(at: url) }
                    return failed("The video was removed from the project while its frame was being read.")
                }
                // The browser may have the project with it only later, and
                // waits for it (`BrowserPanel`).
                NotificationCenter.default.post(
                    name: .revealInBrowser, object: MediaPiece(assetID: still.id, start: .zero, end: still.duration)
                )
            } catch {
                failed(ErrorAdvice.sentence(for: error))
            }
        }
    }
}
