import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

@Suite struct RecordingTests {
    /// Held, since its stream description points into it.
    private let avFormat = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
    private var format: AudioStreamBasicDescription { avFormat.streamDescription.pointee }

    /// Writes `count` buffers of 4800 frames (a tenth of a second) at
    /// `amplitude`.
    private func write(_ count: Int, amplitude: Float = 0.5, to writer: TakeWriter) throws {
        let avFormat = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: avFormat, frameCapacity: 4800))
        buffer.frameLength = 4800
        for channel in 0..<2 { buffer.floatChannelData![channel].update(repeating: amplitude, count: 4800) }
        for index in 0..<count {
            writer.write(buffer.audioBufferList, frames: 4800, hostTime: UInt64(index))
        }
    }

    @Test func aTakeIsPlacedBackFromWhenTheTimelineStartedMoving() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "amv-take-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        // The timeline is still for the first two buffers, then the third
        // arrives at 10 s.
        let writer = try TakeWriter(url: url, format: format) { host in
            host < 2 ? nil : CMTime(value: 10, timescale: 1)
        }
        try write(5, to: writer)
        #expect(writer.takePeak() == 0.5)
        #expect(writer.takePeak() == 0)
        writer.finish()
        // Two buffers, 0.2 s, came in before it.
        let start = try #require(writer.start)
        #expect(abs(start.seconds - 9.8) < 0.0001)
        #expect(abs(writer.seconds - 0.5) < 0.0001)
        let file = try AVAudioFile(forReading: url)
        #expect(file.length == 24_000)
    }

    @Test func aTakeIsKeptInTheProjectsMedia() async throws {
        let package = FileManager.default.temporaryDirectory.appending(path: "amv-package-\(UUID().uuidString).amv", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: package) }
        // In a folder of its own: keeping it renames it to a name fixed by
        // the date, which runs sharing the temporary folder would fight over.
        let takes = FileManager.default.temporaryDirectory.appending(path: "amv-takes-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: takes, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: takes) }
        let take = takes.appending(path: "take.caf")
        let writer = try TakeWriter(url: take, format: format) { _ in .zero }
        try write(1, to: writer)
        writer.finish()

        var parts = DateComponents()
        (parts.year, parts.month, parts.day, parts.hour, parts.minute, parts.second) = (2026, 10, 17, 22, 5, 9)
        let date = try #require(Calendar.current.date(from: parts))
        let kept = try await AudioRecorder.keep(take, packageURL: package, recordedAt: date)
        #expect(kept.lastPathComponent == "Recording 2026-10-17 at 22.05.09.caf")
        #expect(kept.deletingLastPathComponent().lastPathComponent == "Media")
        #expect(FileManager.default.fileExists(atPath: kept.path))
        #expect(!FileManager.default.fileExists(atPath: take.path))
    }

    /// A take that can't be copied into the project is the only copy of
    /// what was recorded: it is kept where an unsaved project's takes go,
    /// and the error says where, never deleted.
    @Test func aTakeThatCantBeCopiedInIsKeptElsewhere() async throws {
        let scratch = FileManager.default.temporaryDirectory.appending(path: "amv-keep-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        // A file where the package should be: nothing can be copied into it.
        let package = scratch.appending(path: "Not a package.amv")
        try Data().write(to: package)
        let recordings = scratch.appending(path: "Recordings", directoryHint: .isDirectory)
        let take = scratch.appending(path: "take.caf")
        let writer = try TakeWriter(url: take, format: format) { _ in .zero }
        try write(1, to: writer)
        writer.finish()

        do {
            _ = try await AudioRecorder.keep(take, packageURL: package, recordings: recordings)
            Issue.record("Keeping the take into a file should have failed")
        } catch RecordingError.notCopiedIntoProject(let kept, _) {
            #expect(kept.deletingLastPathComponent().standardizedFileURL == recordings.standardizedFileURL)
            #expect(FileManager.default.fileExists(atPath: kept.path))
            // The one 0.1 s buffer written, all of it.
            let file = try AVAudioFile(forReading: kept)
            #expect(file.length == 4_800)
        }
    }

    /// Two takes kept in the same second, as in the hour that repeats when
    /// clocks go back, are both kept, under two names: the second's move
    /// had failed and left it in the temporary folder (F80).
    @Test func twoTakesInOneSecondAreBothKept() async throws {
        let scratch = FileManager.default.temporaryDirectory.appending(path: "amv-keep-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let recordings = scratch.appending(path: "Recordings", directoryHint: .isDirectory)
        let package = scratch.appending(path: "Project.amv", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let date = Date(timeIntervalSince1970: 1_793_500_000)

        func take(_ name: String) throws -> URL {
            let folder = scratch.appending(path: name, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appending(path: "take.caf")
            let writer = try TakeWriter(url: url, format: format) { _ in .zero }
            try write(1, to: writer)
            writer.finish()
            return url
        }
        // A take's temporary folder can hold one of that name already.
        let first = try take("unsaved")
        try Data().write(to: first.deletingLastPathComponent().appending(path: "Recording \(stamp(date)).caf"))
        let unsaved = [
            try await AudioRecorder.keep(first, packageURL: nil, recordedAt: date, recordings: recordings),
            try await AudioRecorder.keep(try take("unsaved 2"), packageURL: nil, recordedAt: date, recordings: recordings),
        ]
        let saved = [
            try await AudioRecorder.keep(try take("saved"), packageURL: package, recordedAt: date, recordings: recordings),
            try await AudioRecorder.keep(try take("saved 2"), packageURL: package, recordedAt: date, recordings: recordings),
        ]
        for kept in [unsaved, saved] {
            #expect(Set(kept.map(\.lastPathComponent)).count == 2)
            for url in kept { #expect(try AVAudioFile(forReading: url).length == 4_800) }
        }
    }

    private func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return formatter.string(from: date)
    }

    @Test func aRecordingGoesOnANewSoundLayer() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let clip = MediaClip(
            name: "Recording", kind: .audio, url: nil, duration: CMTime(value: 3, timescale: 1),
            frameRate: 0, colorSpace: .rec709, codecName: "PCM", hasAudio: true
        )
        let start = CMTime(value: 2_550, timescale: 1_000)
        let added = project.addRecording(clip, at: start, in: timelineID)
        let layerID = try #require(added)
        let layer = try #require(project.timeline(id: timelineID)?.layer(id: layerID))
        #expect(layer.kind == .sound)
        // Sound isn't held to frames: it lands exactly where it was heard.
        #expect(layer.clips.first?.startOffset == start)
    }

    @Test func appsLeaveThisOneOut() {
        let own = Bundle.main.bundlePath
        for app in AudioApps.list() {
            #expect(!app.processes.isEmpty)
            #expect(!app.name.isEmpty)
            #expect(app.id != own)
        }
    }

    @Test @MainActor func durationsRead() {
        #expect(RecordPopover.duration(7.9) == "0:07")
        #expect(RecordPopover.duration(3727) == "1:02:07")
    }

    /// A take macOS gives no sound at all, as it does a build whose
    /// microphone permission belongs to an earlier one, counted at 0:00
    /// and then said only that nothing was recorded. It now says, while
    /// recording, that nothing is coming in; a take that gets sound
    /// doesn't.
    @Test @MainActor func aTakeThatHearsNothingSaysSo() async throws {
        for delivers in [false, true] {
            let recorder = AudioRecorder()
            recorder.makeCapture = { _ in StandInCapture(delivers: delivers) }
            recorder.microphoneAllowed = { true }
            try await recorder.start(.input(uid: nil), player: AVPlayer(), from: .zero, playing: false)
            #expect(!recorder.hearsNothing)
            try await Task.sleep(for: AudioRecorder.silenceNotice + .milliseconds(400)) // real time: the notice comes after a wall-clock time since the recording's start
            #expect(recorder.hearsNothing == !delivers)
            if delivers {
                let take = try recorder.stop()
                try? FileManager.default.removeItem(at: take.url)
            } else {
                #expect(throws: RecordingError.self) { try recorder.stop() }
            }
            #expect(!recorder.hearsNothing)
        }
    }

    /// The Info.plist key the build sets where it signs ad hoc for Cortex
    /// XDR turns recording from inputs off; without it, or false, they
    /// stay on.
    @Test func inputsAreOffOnlyWhereTheBuildSaysSo() {
        #expect(MicrophoneAvailability.reason(info: [MicrophoneAvailability.infoKey: true]) == MicrophoneAvailability.offReason)
        #expect(MicrophoneAvailability.reason(info: [MicrophoneAvailability.infoKey: false]) == nil)
        #expect(MicrophoneAvailability.reason(info: ["CFBundleShortVersionString": "0.1"]) == nil)
        #expect(MicrophoneAvailability.reason(info: nil) == nil)
        // The tests run without an app's Info.plist, so with inputs on.
        #expect(MicrophoneAvailability.current == nil)
    }

    /// With inputs off, a take from an input is refused with the reason,
    /// before any capture is made or the permission asked for; an app's
    /// sound still records.
    @Test @MainActor func aBuildWithInputsOffRefusesThemAndRecordsApps() async throws {
        let recorder = AudioRecorder()
        recorder.inputsOff = MicrophoneAvailability.offReason
        var captures = 0
        recorder.makeCapture = { _ in
            captures += 1
            return StandInCapture(delivers: true)
        }
        for uid in [nil, "some-interface"] {
            do {
                try await recorder.start(.input(uid: uid), player: AVPlayer(), from: .zero, playing: false)
                Issue.record("an input was recorded from")
            } catch let error as RecordingError {
                #expect(error.localizedDescription == MicrophoneAvailability.offReason)
            }
        }
        #expect(captures == 0)
        #expect(!recorder.isRecording)

        let app = AudioApp(id: "/Applications/Stand-in.app", name: "Stand-in", processes: [], isPlaying: true)
        try await recorder.start(.app(app), player: AVPlayer(), from: .zero, playing: false)
        #expect(captures == 1)
        #expect(recorder.isRecording)
        let take = try recorder.stop()
        try? FileManager.default.removeItem(at: take.url)
    }
}

/// A capture that hands its writer one buffer of sound when it starts, or
/// nothing at all.
private final class StandInCapture: AudioCapture {
    private let avFormat = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    private let delivers: Bool
    var format: AudioStreamBasicDescription { avFormat.streamDescription.pointee }
    let latency = 0.0

    init(delivers: Bool) {
        self.delivers = delivers
    }

    func start(writing writer: TakeWriter) throws {
        guard delivers, let buffer = AVAudioPCMBuffer(pcmFormat: avFormat, frameCapacity: 4800) else { return }
        buffer.frameLength = 4800
        buffer.floatChannelData![0].update(repeating: 0.25, count: 4800)
        writer.write(buffer.audioBufferList, frames: 4800, hostTime: 0)
    }

    func stop() {}
}
