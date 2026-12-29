import AppKit
import CoreMedia
import Observation

/// A take recorded from the timeline's record button (`RecordPopover`),
/// from Record until it is on its new Sound layer. The timeline keeps one
/// of these; what it does to the recorder, the player and the project is
/// here, so none of it is the view's to keep track of. See docs/audio.md,
/// "Recording".
@MainActor
@Observable
final class TakeRecording {
    /// What a take is recorded against, as it was when it began: the take
    /// lands in that timeline wherever the view has gone since.
    struct Place {
        let timelineID: UUID
        let playback: PlaybackModel
        /// The window of the timeline, for closing it to find its take.
        weak var window: NSWindow?
        /// Where the project's package is; nil for one not saved yet.
        let packageURL: @MainActor () -> URL?
        /// Puts a kept take on a new Sound layer of a timeline.
        let add: @MainActor (_ clip: MediaClip, _ start: CMTime, _ timelineID: UUID) -> Void
    }

    let recorder: AudioRecorder
    /// Whether the popover is open.
    var isShown = false
    /// Why the last take failed, if it did.
    private(set) var error: String?
    /// A stopped take is being kept and imported: no new one starts yet.
    private(set) var isSaving = false

    @ObservationIgnored private var place: Place?
    /// The take recording now, as closing and quitting find it.
    @ObservationIgnored private var underWay: TakesUnderWay.Take?

    init(recorder: AudioRecorder = AudioRecorder()) { self.recorder = recorder }

    /// Whether there is a take to stop, to wait for, or to say something
    /// of, so that the button stays in a timeline that takes none.
    var isInUse: Bool { recorder.isRecording || isSaving || isShown }

    /// Starts a take at `playhead`, playing the timeline meanwhile if
    /// `playing`. A failure is said in the popover.
    func start(_ source: RecordingSource, playing: Bool, from playhead: CMTime, in place: Place) async {
        guard !isSaving, !recorder.isRecording else { return }
        error = nil
        hold(place.playback, playing: playing)
        do {
            try await recorder.start(source, player: place.playback.player, from: playhead, playing: playing)
        } catch {
            letGo(of: place.playback)
            self.error = error.localizedDescription
            return
        }
        self.place = place
        // Closing the window or project, or quitting, asks about it and
        // keeps it (code-review-notes.md, F133). Held by that until it is
        // stopped, so it is kept even once its timeline is gone.
        underWay = TakesUnderWay.began(window: place.window, packageURL: place.packageURL()) { await self.stopAndKeep() }
    }

    /// Stops the take, keeps its file with the project, and puts it on a
    /// new Sound layer where it was recorded. Returns once it is on its
    /// timeline, or kept beside it when that failed: what closing and
    /// quitting wait for. A failure opens the popover again to say why, as
    /// it may have been closed meanwhile.
    func stopAndKeep() async {
        guard recorder.isRecording, let place else { return }
        if let underWay { TakesUnderWay.ended(underWay) }
        underWay = nil
        self.place = nil
        letGo(of: place.playback)
        do {
            let take = try recorder.stop()
            // Where the package is now, followed if it was moved (F123).
            let packageURL = ProjectSession.packageNow(place.packageURL())
            isSaving = true
            defer { isSaving = false }
            let url = try await AudioRecorder.keep(take.url, packageURL: packageURL)
            var clip = try await MediaImporter.importClip(at: url, packageURL: packageURL)
            clip.name = url.deletingPathExtension().lastPathComponent
            place.add(clip, take.start, place.timelineID)
            isShown = false
        } catch {
            self.error = error.localizedDescription
            isShown = true
        }
    }

    /// A take over the playing timeline lines up with it, so the loop lets
    /// it play straight on until the take stops; and the pointer doesn't
    /// skim while the take records.
    private func hold(_ playback: PlaybackModel, playing: Bool) {
        if playing { playback.loop.isSuspended = true }
        playback.holdsSkimming = true
    }

    private func letGo(of playback: PlaybackModel) {
        playback.loop.isSuspended = false
        playback.holdsSkimming = false
    }
}
