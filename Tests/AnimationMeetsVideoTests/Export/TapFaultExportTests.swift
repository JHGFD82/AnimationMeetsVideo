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
        let outcome = try await export(holding: milliseconds, at: place, loudness: .asMixed)
        print("TapFaultExportTests: as mixed, held \(milliseconds) ms \(place): \(outcome)")
        #expect(outcome.isSafe, "\(outcome)")
        if milliseconds == 0 { #expect(outcome == .keptAllTheSound) }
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
}

extension TapFaultExportTests.Outcome {
    /// Kept or failed; anything but silence saved as if finished.
    var isSafe: Bool {
        if case .savedSilence = self { return false }
        return true
    }
}
