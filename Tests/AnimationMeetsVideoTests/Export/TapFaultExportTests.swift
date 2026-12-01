import AVFoundation
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// An export whose audio tap runs late either keeps all of its sound or
/// fails and leaves no file; it never saves silence and says it finished.
/// When a tap's `process` is held for 200 ms or more in an offline read,
/// `AVAssetReader` unprepares the tap under it, stops, and reports that it
/// completed, with the rest of the sound silent (F131,
/// code-review-notes.md; `TapOverrunRepro` shows it without the app).
///
/// Holds the app's taps through `AudioTapFaults`, which is process-wide,
/// so it runs only alone, with `TAP_FAULTS` set; with two or more tapped
/// tracks a hold that long crashes AudioToolbox, so the project here has
/// one. A known tone is the reference, so silence can be told from
/// sound that is legitimately quiet.
///
///     TAP_FAULTS=1 swift test --filter TapFaultExportTests
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["TAP_FAULTS"] != nil))
struct TapFaultExportTests {
    /// The loudest sample of each 100 ms of the file's left channel.
    private func windows(of url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let per = Int(file.processingFormat.sampleRate / 10)
        return stride(from: 0, to: Int(buffer.frameLength), by: per).map { start in
            (start..<min(start + per, Int(buffer.frameLength))).reduce(0) { max($0, abs(buffer.floatChannelData![0][$1])) }
        }
    }

    enum Outcome: Equatable {
        case keptAllTheSound
        case failed
        case savedSilence(windows: [Int])
    }

    private func export(holding milliseconds: Int, at place: AudioTapFaults.Place, loudness: LoudnessTarget) async throws -> Outcome {
        let tone = try AudioMixSupport.tone(frequency: 440, amplitude: 0.25, seconds: 2)
        defer { try? FileManager.default.removeItem(at: tone) }
        let (project, _, _) = try AudioMixSupport.project(playing: tone, seconds: 2)
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        try #require(composed.audioTracks.count == 1, "one tapped track, or the hold crashes AudioToolbox")
        let url = FileManager.default.temporaryDirectory.appending(path: "amv-fault-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }

        if milliseconds > 0 { AudioTapFaults.arm(for: milliseconds, at: place) }
        defer { AudioTapFaults.disarm() }
        do {
            try await AudioExport.exportMix(project: project, timelineID: project.rootTimelineID, loudness: loudness, to: url)
        } catch {
            #expect(!FileManager.default.fileExists(atPath: url.path), "a failed export left its file")
            #expect(!FileManager.default.fileExists(atPath: ExportFile.partial(for: url).path), "a failed export left its partial file")
            return .failed
        }
        // The tone is 0.25 throughout; mastering may move it, not to nothing.
        let silent = try windows(of: url).enumerated().filter { $0.element < 0.05 }.map(\.offset)
        return silent.isEmpty ? .keptAllTheSound : .savedSilence(windows: silent)
    }

    @Test(arguments: [0, 100, 200, 300], [AudioTapFaults.Place.beforeSourceAudio, .afterSourceAudio])
    func anAsMixedExportKeepsItsSoundOrFails(milliseconds: Int, place: AudioTapFaults.Place) async throws {
        let before = AudioTapCounts.shared.snapshot.overWholeBudget
        let outcome = try await export(holding: milliseconds, at: place, loudness: .asMixed)
        print("TapFaultExportTests: as mixed, held \(milliseconds) ms \(place): \(outcome)")
        #expect(outcome.isSafe, "\(outcome)")
        if milliseconds == 0 { #expect(outcome == .keptAllTheSound) }
        // A held call is counted as longer than its buffer lasts (at most
        // 4,096 frames, 85 ms), whether its sound is kept or not.
        if milliseconds >= 100 { #expect(AudioTapCounts.shared.snapshot.overWholeBudget > before) }
    }

    /// Mastered, the mix is measured first: a measurement of silence would
    /// make it far too loud.
    @Test(arguments: [0, 300])
    func aMasteredExportKeepsItsSoundOrFails(milliseconds: Int) async throws {
        let outcome = try await export(holding: milliseconds, at: .beforeSourceAudio, loudness: .streaming)
        print("TapFaultExportTests: mastered, held \(milliseconds) ms: \(outcome)")
        #expect(outcome.isSafe, "\(outcome)")
        if milliseconds == 0 { #expect(outcome == .keptAllTheSound) }
    }

    /// A slowed clip whose tap is held partway, after it has its audio:
    /// the read stops there and says it completed. Its buffers are 512
    /// frames here, so held after 120, 140 or 160 its read stops 65%, 75%
    /// and 86% of the way (measured, `RetimedReachProbe` with
    /// `REACH_HOLD`), where a retimed track judged against half its length
    /// was let through (F141); it must fail or keep all its sound. Unheld,
    /// it keeps it. Held so, the reader also unprepares the tap while its
    /// `process` is under way, a fault the lifecycle counts, so these fail
    /// under the old rule too: the frames are a second net, which
    /// `AudioMixFaultsTests` covers for reads that stop unseen.
    @Test(arguments: [0, 120, 140, 160])
    func aSlowedClipHeldPartwayKeepsItsSoundOrFails(passing: Int) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-fault-slowed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let test = ExportReachTests.Case(name: "a second of tone at half speed", sounds: [.init(tone: 1, speed: 50)], heard: [0...2])
        let project = try await ExportReachTests.project(test, in: directory)
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        try #require(composed.audioTracks.count == 1, "one tapped track, or the hold crashes AudioToolbox")
        let url = directory.appending(path: "export.wav")

        if passing > 0 { AudioTapFaults.arm(for: 300, at: .afterSourceAudio, after: passing) }
        defer { AudioTapFaults.disarm() }
        let outcome: Outcome
        do {
            try await AudioExport.exportMix(project: project, timelineID: project.rootTimelineID, loudness: .asMixed, to: url)
            // The tone is 0.25 slowed; its first and last windows straddle
            // its ends.
            let silent = try windows(of: url).prefix(19).enumerated().dropFirst().filter { $0.element < 0.05 }.map(\.offset)
            outcome = silent.isEmpty ? .keptAllTheSound : .savedSilence(windows: silent)
        } catch {
            #expect(!FileManager.default.fileExists(atPath: url.path), "a failed export left its file")
            outcome = .failed
        }
        print("TapFaultExportTests: slowed, held after \(passing) buffers: \(outcome)")
        #expect(outcome.isSafe, "\(outcome)")
        if passing == 0 { #expect(outcome == .keptAllTheSound) }
    }

    /// The defensive branches a run took: none, without faults.
    private struct Defenses: Equatable, CustomStringConvertible {
        var leakedEpochs = 0, rejectedProcesses = 0, contextsKept = 0, changesOverlapping = 0, silencedBuffers = 0
        init() {}
        init(_ after: AudioTapCounts.Snapshot, since before: AudioTapCounts.Snapshot) {
            leakedEpochs = after.leakedEpochs - before.leakedEpochs
            rejectedProcesses = after.processesOverlap - before.processesOverlap
            contextsKept = after.finalizeWhileActive - before.finalizeWhileActive
            changesOverlapping = after.changesOverlap - before.changesOverlap
            silencedBuffers = after.silencedBuffers - before.silencedBuffers
        }
        var description: String {
            "leaked \(leakedEpochs), rejected \(rejectedProcesses), kept \(contextsKept), "
                + "changes overlapping \(changesOverlapping), silenced \(silencedBuffers)"
        }
    }

    /// The movie export, through `AVAssetExportSession`: held, it fails and
    /// publishes nothing, and leaves no partial file; unheld, it keeps all
    /// of its sound and takes no defensive branch.
    @Test(arguments: [0, 200, 300], [AudioTapFaults.Place.beforeSourceAudio, .afterSourceAudio])
    func aMovieExportKeepsItsSoundOrFails(milliseconds: Int, place: AudioTapFaults.Place) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-fault-movie-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let test = ExportReachTests.Case(name: "two seconds of tone", sounds: [.init(tone: 2)], heard: [0...2])
        let project = try await ExportReachTests.project(test, in: directory)
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        try #require(composed.audioTracks.count == 1, "one tapped track, or the hold crashes AudioToolbox")
        let movie = directory.appending(path: "export.mov")
        let before = AudioTapCounts.shared.snapshot

        if milliseconds > 0 { AudioTapFaults.arm(for: milliseconds, at: place) }
        defer { AudioTapFaults.disarm() }
        do {
            _ = try await CompositionExporter.export(project: project, timelineID: project.rootTimelineID, preset: .proRes422, to: movie)
        } catch {
            print("TapFaultExportTests: movie, held \(milliseconds) ms \(place): failed, \(error.localizedDescription)")
            #expect(milliseconds > 0, "an unheld movie export failed: \(error)")
            #expect(!FileManager.default.fileExists(atPath: movie.path), "a failed export published its file")
            #expect(!FileManager.default.fileExists(atPath: ExportFile.partial(for: movie).path), "a failed export left its partial file")
            return
        }
        let windows = try await ExportReachTests.windows(of: movie).windows
        let silent = windows.prefix(20).enumerated().filter { $0.element < 0.1 }.map(\.offset)
        print("TapFaultExportTests: movie, held \(milliseconds) ms \(place): saved, silent windows \(silent)")
        #expect(silent.isEmpty, "a movie export saved silence: windows \(silent)")
        if milliseconds == 0 {
            #expect(Defenses(AudioTapCounts.shared.snapshot, since: before) == Defenses())
        }
    }

    /// A clip whose volume is down to silence stays silent when its taps go
    /// without their epoch for a stretch, as a `process` overlapping another
    /// does: those buffers are silenced, not passed through unmixed, and
    /// each is counted. Read offline as playback hears it, then exported,
    /// which fails rather than save.
    @Test func aSilencedClipStaysSilentWhenItsTapsLoseTheirEpoch() async throws {
        let tone = try AudioMixSupport.tone(frequency: 440, amplitude: 0.25, seconds: 2)
        defer { try? FileManager.default.removeItem(at: tone) }
        var (project, clipID, _) = try AudioMixSupport.project(playing: tone, seconds: 2)
        project.editClip(clipID, in: project.rootTimelineID) { $0.volume.set(AudioLevel.silence, at: .zero) }
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        try #require(composed.audioTracks.count == 1, "the clip must still be mixed, not left out as a muted one is")

        // Unfaulted, silent, and no defensive branch taken.
        var before = AudioTapCounts.shared.snapshot
        #expect(try await AudioMixSupport.loudest(of: project).x < 0.001)
        #expect(Defenses(AudioTapCounts.shared.snapshot, since: before) == Defenses())

        let dropped = 30
        before = AudioTapCounts.shared.snapshot
        AudioTapFaults.arm(droppingEpochsOf: dropped)
        let loudest = try await AudioMixSupport.loudest(of: project)
        AudioTapFaults.disarm()
        let defenses = Defenses(AudioTapCounts.shared.snapshot, since: before)
        print("TapFaultExportTests: silenced clip, \(dropped) epochs dropped: loudest \(loudest), \(defenses)")
        #expect(loudest.x < 0.001, "a silenced clip was heard at \(loudest.x) without its epoch")
        var expected = Defenses()
        expected.silencedBuffers = dropped
        #expect(defenses == expected)

        let url = FileManager.default.temporaryDirectory.appending(path: "amv-fault-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        AudioTapFaults.arm(droppingEpochsOf: dropped)
        defer { AudioTapFaults.disarm() }
        await #expect(throws: CompositionError.self) {
            try await AudioExport.exportMix(project: project, timelineID: project.rootTimelineID, loudness: .asMixed, to: url)
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
}

extension TapFaultExportTests.Outcome {
    /// Kept or failed; anything but silence saved as if finished.
    var isSafe: Bool {
        if case .savedSilence = self { return false }
        return true
    }
}
