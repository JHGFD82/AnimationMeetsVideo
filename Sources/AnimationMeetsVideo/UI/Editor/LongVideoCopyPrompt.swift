import AppKit
import CoreMedia

/// Asks about the long videos whose ProRes copies are held back
/// (`ViewerCopies.awaitingAgreement`): with no detected scenes, a video is
/// copied whole, which for one over three minutes can be many gigabytes.
/// The person can detect its scenes, so only the scenes the timelines use
/// are copied, agree to the whole copy, or leave it for now, and the
/// timelines go on reading the original file. It comes up as a project
/// opens with such a video in a timeline, and when one is placed later.
///
/// Only videos whose scenes won't arrive on their own are asked about:
/// those with detection turned off (Don't Detect Scenes) or failed. One
/// whose scenes are still being found, or read from the package, waits
/// without asking, since its scenes are on their way.
@MainActor
final class LongVideoCopyPrompt {
    enum Choice: Equatable {
        case detectScenes, copyWhole, notNow
    }

    /// One video asked about.
    struct Video: Equatable {
        var id: UUID
        var name: String
        var duration: CMTime
        /// Detection is off for it, rather than having failed.
        var detectionIsOff: Bool
    }

    /// The window the question is shown over.
    weak var window: NSWindow?
    /// Videos already asked about in this window, which aren't asked about
    /// again until the project is opened again.
    private var asked: Set<UUID> = []
    private var isShowing = false
    private var retry: Task<Void, Never>?

    /// The videos of `awaiting` to ask about: each in `project`, and with
    /// detection off or failed (`scenesFailed`).
    static func videos(
        awaiting: [UUID], in project: EditingProject, scenesFailed: (UUID) -> Bool
    ) -> [Video] {
        awaiting.compactMap { id in
            guard let clip = project.mediaClip(id: id), clip.kind == .video,
                  clip.skipsSceneDetection || scenesFailed(id)
            else { return nil }
            return Video(id: id, name: clip.name, duration: clip.duration, detectionIsOff: clip.skipsSceneDetection)
        }
    }

    /// Asks about those of `videos` not asked about yet, all in one
    /// question, once no other sheet is up on the window; `answer` is told
    /// the choice and the videos it is for.
    func ask(about videos: [Video], answer: @escaping (Choice, [Video]) -> Void) {
        let fresh = videos.filter { !asked.contains($0.id) }
        guard !fresh.isEmpty, !isShowing else { return }
        // A sheet already up (the project's missing media, say) goes
        // first; this waits for it.
        if let window, window.attachedSheet != nil || !window.isVisible {
            retry?.cancel()
            retry = Task { [weak self] in
                // real time: waits for another sheet the person is answering.
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                self?.ask(about: videos, answer: answer)
            }
            return
        }
        asked.formUnion(fresh.map(\.id))
        isShowing = true
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = Self.title(for: fresh)
        alert.informativeText = Self.explanation(for: fresh)
        alert.addButton(withTitle: "Detect Scenes")
        alert.addButton(withTitle: fresh.count == 1 ? "Copy Whole Video" : "Copy Whole Videos")
        alert.addButton(withTitle: "Not Now")
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            self?.isShowing = false
            switch response {
            case .alertFirstButtonReturn: answer(.detectScenes, fresh)
            case .alertSecondButtonReturn: answer(.copyWhole, fresh)
            default: answer(.notNow, fresh)
            }
        }
        if let window {
            alert.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(alert.runModal())
        }
    }

    /// Forgets what was asked: a project opened in the window is asked
    /// about afresh.
    func reset() {
        asked = []
        retry?.cancel()
        retry = nil
    }

    // MARK: Text

    static func title(for videos: [Video]) -> String {
        if videos.count == 1, let video = videos.first {
            return "\u{201C}\(video.name)\u{201D} is \(minutes(video.duration)) long and its scenes aren\u{2019}t detected"
        }
        return "\(videos.count) long videos in the timeline don\u{2019}t have their scenes detected"
    }

    static func explanation(for videos: [Video]) -> String {
        let total = videos.reduce(0) { $0 + max($1.duration.seconds, 0) }
        let size = ByteCountFormatter.string(fromByteCount: estimatedBytes(seconds: total), countStyle: .file)
        let names = videos.count > 1 ? "(" + videos.map(\.name).joined(separator: ", ") + ") " : ""
        let one = videos.count == 1
        let failed = videos.contains { !$0.detectionIsOff }
        return "Timelines play, render and export from ProRes copies (proxies) of the clips they use. "
            + "Without scenes, \(one ? "this video is" : "these videos \(names)are") copied whole, "
            + "which could take about \(size) or more of disk space in the project "
            + "(ProRes takes roughly 1 GB a minute of HD video, several times that for 4K).\n\n"
            + "Detect Scenes \(failed ? "tries finding the scenes again, then copies" : "finds the cuts first, then copies") "
            + "only the scenes the timelines use. Until a copy is made, the timelines read the original, compressed file, "
            + "which can play and render more slowly. Exporting a movie copies the parts it plays first."
    }

    /// "12 minutes", "1 hour 5 minutes"; never under "3 minutes" here.
    static func minutes(_ duration: CMTime) -> String {
        let total = Int((max(duration.seconds, 0) / 60).rounded())
        let hours = total / 60, minutes = total % 60
        let minuteText = minutes == 1 ? "1 minute" : "\(minutes) minutes"
        guard hours > 0 else { return minuteText }
        let hourText = hours == 1 ? "1 hour" : "\(hours) hours"
        return minutes == 0 ? hourText : "\(hourText) \(minuteText)"
    }

    /// About what a ProRes 422 copy of `seconds` of 1080p30 video takes:
    /// 147 Mbit/s, Apple's figure. Only the order of size matters here.
    static func estimatedBytes(seconds: Double) -> Int64 {
        Int64(seconds * 147_000_000 / 8)
    }
}
