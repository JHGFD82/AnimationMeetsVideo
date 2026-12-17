import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Times all the app works out about an episode as it is imported: reading
/// its details (for a Matroska file, making its reference movie), then what
/// `AssetAnalysis` runs, one stage after another, through the app's own
/// `Backend`; and the waveform and spectrogram a clip draws. Each with the
/// processor time it took and the process's peak memory by then. With an
/// `episode.json` beside the file (`scripts/make-episode.py`), the cuts and
/// beats found are compared with those it was made with; nothing is
/// asserted but that every stage gave a result.
///
///     scripts/make-episode.py <folder>
///     EPISODE_BENCHMARK=<folder>/episode-h264.mkv swift test -c release \
///         -Xswiftc -enable-testing --filter EpisodeBenchmark
///
/// Several files are separated by commas; one a process keeps their peaks
/// apart. `EPISODE_READER_SHRINKS=1` scores it the slow way too, and counts
/// the scores that differ. Run it alone, in a release build.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["EPISODE_BENCHMARK"] != nil))
struct EpisodeBenchmark {
    private struct Truth: Decodable {
        var frames: Int
        var cuts: [Int]
        var fades: [Int]
        var flashes: [[Int]]
        var beats: [Double]
    }

    /// Past the buffer of a pipe, so a run stopped early keeps its rows.
    private static func say(_ row: String) {
        print("EpisodeBenchmark: \(row)")
        fflush(stdout)
    }

    private static func processorSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1e6 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    private func time<Value>(_ what: String, _ body: () async throws -> Value) async rethrows -> Value {
        let processor = Self.processorSeconds(), start = ContinuousClock.now
        let value = try await body()
        let took = (ContinuousClock.now - start) / .seconds(1)
        Self.say(String(
            format: "  %@ %8.2f s, %8.2f of processor time, peak %d MB",
            what.padding(toLength: 30, withPad: " ", startingAt: 0), took, Self.processorSeconds() - processor, ProcessMemory.peakMegabytes
        ))
        return value
    }

    @Test func run() async throws {
        let files = try #require(ProcessInfo.processInfo.environment["EPISODE_BENCHMARK"]).split(separator: ",")
        for file in files { try await measure(URL(fileURLWithPath: String(file))) }
    }

    private func measure(_ url: URL) async throws {
        let package = FileManager.default.temporaryDirectory.appending(path: "amv-episode-\(UUID().uuidString).amv", directoryHint: .isDirectory)
        try ProjectStore.preparePackage(at: package)
        defer { try? FileManager.default.removeItem(at: package) }
        Self.say(url.lastPathComponent)
        let clip = try await time("read its details") { try await MediaImporter.importClip(at: url, packageURL: package) }
        let backend = AssetAnalysis.Backend.live
        let reference = try await time("reference data") { try await backend.captureReference(url) { _ in } }
        #expect(reference.metadata.isVideo)
        if ProcessInfo.processInfo.environment["EPISODE_READER_SHRINKS"] != nil {
            let byReader = try await time("scores, shrunk by the reader") { try await FrameScorer.score(url: url, readerShrinks: true) }
            let here = try await FrameScorer.score(url: url)
            Self.say("  scores that differ from the reader's: \(zip(byReader.scores, here.scores).filter { $0 != $1 }.count)")
        }
        let track = try await time("scores") { try await backend.scoreFrames(url) { _ in } }
        let times = ReferenceThumbnailCapture.times(for: track)
        let pictures = try await time("\(times.count) reference pictures") { try await backend.capturePictures(url, track) { _ in } }
        #expect(pictures.frames.count == times.count)
        let beats = try await time("beats") { try await backend.detectBeats(url) { _ in } }
        _ = try await time("waveform") { try await Waveform.read(url: url) }
        _ = try await time("spectrogram") { try await Spectrogram.read(url: url) }
        let cuts = await time("cuts from the scores, 20 times") {
            var cuts: [CMTime] = []
            for _ in 0..<20 { cuts = SceneDetector.autoCuts(in: track, defaultSensitivity: SceneDetector.balancedSensitivity) }
            return cuts
        }
        try await time("save it all") {
            try await backend.perform(package) { package in
                try ProjectStore.writeReference(reference, for: clip.id, in: package)
                try ProjectStore.writeChangeScores(track, for: clip.id, in: package, source: clip.acceptedStamp)
                try ProjectStore.writeThumbnails(pictures, for: clip.id, in: package)
                try ProjectStore.writeBeats(beats, for: clip.id, in: package, source: clip.acceptedStamp)
            }
        }
        Self.say("  \(track.frameCount) frames, \(String(format: "%.1f", clip.duration.seconds / 60)) minutes, \(cuts.count) cuts, \(beats.times.count) beats")

        let known = url.deletingLastPathComponent().appending(path: "episode.json")
        guard let data = try? Data(contentsOf: known) else { return }
        let truth = try JSONDecoder().decode(Truth.self, from: data)
        let found = Set(cuts.compactMap { track.index(ofFrameAt: $0) }), real = Set(truth.cuts)
        let missed = real.subtracting(found).sorted(), false_ = found.subtracting(real).sorted()
        Self.say("  cuts: \(found.intersection(real).count) of \(real.count) on their exact frame; \(missed.count) missed, at \(missed.prefix(12)); "
            + "\(false_.count) that aren't, at \(false_.prefix(12)); frames \(track.frameCount) of \(truth.frames)")
        let placed = beats.times.map { Double($0) / Double(beats.timescale) }
        let hit = truth.beats.filter { beat in placed.contains { abs($0 - beat) < 0.05 } }.count
        Self.say("  beats: \(hit) of the songs' \(truth.beats.count) within 50 ms")
        // Each song apart: one placed on the offbeats is steady but off.
        for song in [truth.beats.filter { $0 < 120 }, truth.beats.filter { $0 >= 120 }] where !song.isEmpty {
            let offsets = song.compactMap { beat in placed.map { $0 - beat }.min { abs($0) < abs($1) } }.sorted()
            let inside = placed.filter { $0 >= song[0] && $0 <= song[song.count - 1] }.count
            Self.say(String(format: "    song at %.0f s: %d beats placed for %d, %.0f ms off in the middle", song[0], inside, song.count, offsets[offsets.count / 2] * 1000))
        }
    }
}
