import AVFoundation
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// No export reads its sound through the audio taps (F131,
/// code-review-notes.md): when a tap's `process` is held for 200 ms or more
/// in an offline read, `AVAssetReader` unprepares the tap under it, stops,
/// and reports that it completed with the rest of the sound silent, and
/// with two or more tapped tracks AudioToolbox then crashes
/// (`TapOverrunRepro` shows it without the app). Exports mix without taps
/// (`TapFreeMix`), so holding the taps every way that did that changes
/// nothing: each export keeps all of its sound, and makes no tap. Before
/// exports switched, the held ones failed, and two tracks held crashed the
/// test process.
///
/// Holds the app's taps through `AudioTapFaults`, which is process-wide,
/// so it runs only alone, with `TAP_FAULTS` set. A known tone is the
/// reference, so silence can be told from sound that is legitimately
/// quiet.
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
        case failed(String)
        case savedSilence(windows: [Int])
    }

    /// A project of two seconds of tone on `tracks` composition tracks, one
    /// layer each, and its files.
    private func project(tracks: Int) throws -> (EditingProject, [URL]) {
        var files: [URL] = []
        var project = EditingProject.empty
        for track in 0..<tracks {
            let tone = try AudioMixSupport.tone(frequency: 440 * Double(track + 1), amplitude: 0.25, seconds: 2)
            files.append(tone)
            let media = MediaClip(
                name: "Tone \(track)", kind: .audio, url: tone, duration: CMTime(seconds: 2, preferredTimescale: 48_000),
                frameRate: 0, colorSpace: .rec709, codecName: "PCM", hasAudio: true
            )
            let imported = project.importClip(media, intoTimeline: project.rootTimelineID)
            _ = try #require(imported)
        }
        return (project, files)
    }

    private func export(
        holding milliseconds: Int, at place: AudioTapFaults.Place, loudness: LoudnessTarget, tracks: Int = 1
    ) async throws -> Outcome {
        let (project, files) = try project(tracks: tracks)
        defer { for file in files { try? FileManager.default.removeItem(at: file) } }
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        try #require(composed.audioTracks.count == tracks)
        let url = FileManager.default.temporaryDirectory.appending(path: "amv-fault-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }

        let before = AudioTapCounts.shared.snapshot.created
        if milliseconds > 0 { AudioTapFaults.arm(for: milliseconds, at: place) }
        defer { AudioTapFaults.disarm() }
        do {
            try await AudioExport.exportMix(project: project, timelineID: project.rootTimelineID, loudness: loudness, to: url)
        } catch {
            #expect(!FileManager.default.fileExists(atPath: url.path), "a failed export left its file")
            return .failed(error.localizedDescription)
        }
        #expect(AudioTapCounts.shared.snapshot.created == before, "the export made audio taps")
        // The tone is 0.25 throughout; mastering may move it, not to nothing.
        let silent = try windows(of: url).enumerated().filter { $0.element < 0.05 }.map(\.offset)
        return silent.isEmpty ? .keptAllTheSound : .savedSilence(windows: silent)
    }

    @Test(arguments: [0, 100, 200, 300], [AudioTapFaults.Place.beforeSourceAudio, .afterSourceAudio])
    func anAsMixedExportKeepsItsSound(milliseconds: Int, place: AudioTapFaults.Place) async throws {
        let outcome = try await export(holding: milliseconds, at: place, loudness: .asMixed)
        print("TapFaultExportTests: as mixed, held \(milliseconds) ms \(place): \(outcome)")
        #expect(outcome == .keptAllTheSound)
    }

    /// Mastered, the mix is measured first: a measurement of silence would
    /// make it far too loud.
    @Test(arguments: [0, 300])
    func aMasteredExportKeepsItsSound(milliseconds: Int) async throws {
        let outcome = try await export(holding: milliseconds, at: .beforeSourceAudio, loudness: .streaming)
        print("TapFaultExportTests: mastered, held \(milliseconds) ms: \(outcome)")
        #expect(outcome == .keptAllTheSound)
    }

    /// Two tracks, the hold that crashed AudioToolbox when exports read
    /// through taps, in the test process: run before the switch, it ends
    /// the process.
    @Test(arguments: [AudioTapFaults.Place.beforeSourceAudio, .afterSourceAudio])
    func twoTracksHeldKeepTheirSound(place: AudioTapFaults.Place) async throws {
        let outcome = try await export(holding: 500, at: place, loudness: .asMixed, tracks: 2)
        print("TapFaultExportTests: two tracks, held 500 ms \(place): \(outcome)")
        #expect(outcome == .keptAllTheSound)
    }

    /// A slowed clip whose tap is held partway, after it has its audio:
    /// read through a tap, it stopped there and said it completed, 65%, 75%
    /// and 86% of the way (F141). Its sound is all kept.
    @Test(arguments: [0, 120, 140, 160])
    func aSlowedClipHeldPartwayKeepsItsSound(passing: Int) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-fault-slowed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let test = ExportReachTests.Case(name: "a second of tone at half speed", sounds: [.init(tone: 1, speed: 50)], heard: [0...2])
        let project = try await ExportReachTests.project(test, in: directory)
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
            outcome = .failed(error.localizedDescription)
        }
        print("TapFaultExportTests: slowed, held after \(passing) buffers: \(outcome)")
        #expect(outcome == .keptAllTheSound)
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

    /// The movie export, one track or two, held: it keeps all of its sound,
    /// makes no tap, and takes no defensive branch.
    @Test(arguments: [0, 200, 500], [1, 2])
    func aMovieExportKeepsItsSound(milliseconds: Int, tracks: Int) async throws {
        let (project, files) = try project(tracks: tracks)
        defer { for file in files { try? FileManager.default.removeItem(at: file) } }
        let movie = FileManager.default.temporaryDirectory.appending(path: "amv-fault-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: movie) }
        let before = AudioTapCounts.shared.snapshot

        if milliseconds > 0 { AudioTapFaults.arm(for: milliseconds, at: .beforeSourceAudio) }
        defer { AudioTapFaults.disarm() }
        _ = try await CompositionExporter.export(project: project, timelineID: project.rootTimelineID, preset: .proRes422, to: movie)
        let windows = try await ExportReachTests.windows(of: movie).windows
        let silent = windows.prefix(20).enumerated().filter { $0.element < 0.1 }.map(\.offset)
        print("TapFaultExportTests: movie, \(tracks) tracks, held \(milliseconds) ms: silent windows \(silent)")
        #expect(silent.isEmpty, "a movie export saved silence: windows \(silent)")
        #expect(AudioTapCounts.shared.snapshot.created == before.created, "the export made audio taps")
        #expect(Defenses(AudioTapCounts.shared.snapshot, since: before) == Defenses())
    }

    /// A clip whose volume is down to silence stays silent when its taps go
    /// without their epoch for a stretch, as a `process` overlapping another
    /// does: those buffers are silenced, not passed through unmixed, and
    /// each is counted. Read offline as playback hears it; exported, which
    /// goes through no tap, it is silent and whole.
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

        // Exported, it doesn't go through the taps: whole, and silent.
        let url = FileManager.default.temporaryDirectory.appending(path: "amv-fault-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        AudioTapFaults.arm(droppingEpochsOf: dropped)
        defer { AudioTapFaults.disarm() }
        try await AudioExport.exportMix(project: project, timelineID: project.rootTimelineID, loudness: .asMixed, to: url)
        let exported = try windows(of: url)
        #expect(exported.count >= 20 && exported.allSatisfy { $0 < 0.001 }, "\(exported)")
    }
}
