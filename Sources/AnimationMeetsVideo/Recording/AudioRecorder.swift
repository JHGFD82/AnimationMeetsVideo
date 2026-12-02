import AVFoundation
import CoreMedia
import Foundation
import Observation

/// Records a take from an input device or an app while the timeline plays,
/// and works out where it belongs on the timeline. See docs/audio.md,
/// "Recording".
@MainActor
@Observable
final class AudioRecorder {
    /// A finished take: its file, and where on the timeline its first
    /// sample belongs.
    struct Take: Equatable {
        var url: URL
        var start: CMTime
    }

    private(set) var isRecording = false
    /// How long the take is so far.
    private(set) var seconds: Double = 0
    /// The loudest recent sample, 0...1, for a level meter.
    private(set) var level: Float = 0
    /// Recording, but no sound has come in at all since `silenceNotice`
    /// after the take started: not quiet, nothing. macOS gives nothing,
    /// and no error, to a build of the app whose microphone permission
    /// belongs to an earlier one, as each ad-hoc-signed build is; the take
    /// counted at 0:00 and Stop then said only that nothing was recorded.
    private(set) var hearsNothing = false
    /// How long a take may go without any sound before `hearsNothing`.
    static let silenceNotice: Duration = .seconds(1.5)
    /// Makes the capture for a source: the real one, which a test stands
    /// in for.
    @ObservationIgnored var makeCapture: (RecordingSource) throws -> AudioCapture = { try $0.makeCapture() }
    /// Why this build can't record from inputs, or nil when it can
    /// (`MicrophoneAvailability`); a test sets it.
    @ObservationIgnored var inputsOff: String? = MicrophoneAvailability.current
    /// Whether macOS lets this build record from inputs, asking the first
    /// time; a test stands in for it, so it doesn't depend on whether the
    /// process running it may use the microphone.
    @ObservationIgnored var microphoneAllowed: () async -> Bool = { await AudioRecorder.askForMicrophone() }
    @ObservationIgnored private var startedAt = ContinuousClock.now

    @ObservationIgnored private var capture: AudioCapture?
    @ObservationIgnored private var writer: TakeWriter?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var playedPlayer: AVPlayer?
    @ObservationIgnored private var playhead = CMTime.zero

    /// Starts recording `source`. With `playing`, the timeline plays from
    /// the playhead while it records, and the take lands where it was
    /// heard; otherwise it lands at the playhead.
    func start(_ source: RecordingSource, player: AVPlayer, from playhead: CMTime, playing: Bool) async throws {
        guard !isRecording else { return }
        // Before the permission is asked for, which would be in vain.
        if case .input = source, let inputsOff { throw RecordingError.inputsOff(inputsOff) }
        if case .input = source, !(await microphoneAllowed()) { throw RecordingError.microphoneDenied }
        let capture = try makeCapture(source)
        let url = FileManager.default.temporaryDirectory.appending(path: "Recording-\(UUID().uuidString).caf")

        let anchor: @Sendable (UInt64) -> CMTime?
        let timebase = playing ? player.currentItem?.timebase : nil
        if let timebase {
            // Each buffer is stamped when it reached the computer; the
            // sound was made `latency` before that. Until the timeline is
            // moving there is nothing to line it up with.
            let held = HandedOver(value: timebase)
            let latency = AVAudioTime.hostTime(forSeconds: capture.latency)
            anchor = { host in
                let timebase = held.value
                guard CMTimebaseGetRate(timebase) > 0 else { return nil }
                let made = CMClockMakeHostTimeFromSystemUnits(host > latency ? host - latency : host)
                return CMSyncConvertTime(made, from: CMClockGetHostTimeClock(), to: timebase)
            }
        } else {
            anchor = { _ in playhead }
        }
        let writer = try TakeWriter(url: url, format: capture.format, anchor: anchor)
        do {
            try capture.start(writing: writer)
        } catch {
            writer.finish()
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        self.capture = capture
        self.writer = writer
        self.playhead = playhead
        isRecording = true
        seconds = 0
        hearsNothing = false
        startedAt = .now
        if timebase != nil {
            player.play()
            playedPlayer = player
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let writer = self.writer else { return }
                self.seconds = writer.seconds
                self.level = writer.takePeak()
                let silent = writer.seconds == 0 && ContinuousClock.now - self.startedAt >= Self.silenceNotice
                if silent != self.hearsNothing { self.hearsNothing = silent }
            }
        }
    }

    /// Shows a take under way, `seconds` long, hearing nothing or not,
    /// without recording, for a picture of the popover (`UISnapshots`).
    func showRecordingWithoutCapture(seconds: Double, hearsNothing: Bool) {
        isRecording = true
        self.seconds = seconds
        self.hearsNothing = hearsNothing
    }

    /// Stops recording and returns the take, or throws when nothing came in.
    func stop() throws -> Take {
        guard isRecording, let capture, let writer else { throw RecordingError.nothingRecorded }
        capture.stop()
        writer.finish()
        playedPlayer?.pause()
        timer?.invalidate()
        timer = nil
        self.capture = nil
        self.writer = nil
        playedPlayer = nil
        isRecording = false
        level = 0
        hearsNothing = false
        guard writer.seconds > 0 else {
            try? FileManager.default.removeItem(at: writer.url)
            throw RecordingError.nothingRecorded
        }
        // A take that started before the timeline does is put at its start.
        return Take(url: writer.url, start: CMTimeMaximum(.zero, writer.start ?? playhead))
    }

    /// Where the takes of a project not saved yet are kept.
    static var recordingsFolder: URL {
        FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0]
            .appending(path: "Animation Meets Video/Recordings", directoryHint: .isDirectory)
    }

    /// Moves a take's file to where it is kept: the project's Media folder,
    /// or for a project not saved yet `recordings`. Named for when it was
    /// recorded. A take that can't be copied into the project is the only
    /// copy of what was recorded, so it is kept in `recordings` instead
    /// and the error says where.
    static func keep(
        _ take: URL, packageURL: URL?, recordedAt date: Date = Date(), recordings: URL = recordingsFolder
    ) async throws -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        // Named by the second, in local time: two takes in one second, or
        // in the hour that repeats when clocks go back, would share a name,
        // and the move would fail with the take left under its temporary
        // one (code-review-notes.md, F80). A taken name is numbered.
        let named = ProjectStore.uniqueDestination(
            for: "Recording \(formatter.string(from: date)).caf", in: take.deletingLastPathComponent()
        )
        try FileManager.default.moveItem(at: take, to: named)
        guard let packageURL else { return try keep(named, in: recordings) }
        do {
            let kept = try await PackageCoordinator.shared.run(on: [packageURL]) {
                try ProjectStore.copyIntoPackage(named, packageURL: packageURL)
            }
            try? FileManager.default.removeItem(at: named)
            return kept
        } catch {
            let kept = try keep(named, in: recordings)
            throw RecordingError.notCopiedIntoProject(keptAt: kept, because: error.localizedDescription)
        }
    }

    private static func keep(_ named: URL, in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = ProjectStore.uniqueDestination(for: named.lastPathComponent, in: folder)
        try FileManager.default.moveItem(at: named, to: destination)
        return destination
    }

    static func askForMicrophone() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .audio)
        default: false
        }
    }
}

extension EditingProject {
    /// Puts a recorded take on a new Sound layer at the top of its area,
    /// starting at `start`. Returns the new layer.
    @discardableResult
    mutating func addRecording(_ clip: MediaClip, at start: CMTime, in timelineID: UUID) -> UUID? {
        addMedia(clip)
        let piece = MediaPiece(assetID: clip.id, start: .zero, end: clip.duration)
        return addPieces([piece], intoTimeline: timelineID, at: start, kind: .sound)?.layerID
    }
}
