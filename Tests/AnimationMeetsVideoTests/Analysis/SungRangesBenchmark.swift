import Accelerate
import AVFoundation
import Foundation
#if canImport(MusicUnderstanding)
import MusicUnderstanding
#endif
import Testing
@testable import AnimationMeetsVideo

#if canImport(MusicUnderstanding)
/// Scores where Music Understanding hears singing (`SungRanges`) on songs
/// whose vocals are known, and how long it takes:
///
///     VOCALS_BENCH=<as for VocalRemovalBenchmark> swift test -c release \
///         -Xswiftc -enable-testing --filter SungRangesBenchmark
@Suite(.serialized, .enabled(if: StemSongs.areGiven))
struct SungRangesBenchmark {
    private static let rate = 44_100.0
    /// Tenths of a second, each sung or not.
    private static let window = 4410

    /// The songs one after another, each as it is and then again without
    /// its vocals, as one file as long as a song; and which of its tenths
    /// of a second are sung.
    private static func medley() async throws -> (url: URL, truth: [Bool], songs: [(name: String, windows: Range<Int>)]) {
        var mix = StemSongs.Stereo(repeating: [], count: 2), truth: [Bool] = [], songs: [(String, Range<Int>)] = []
        for song in try await StemSongs.files().prefix(20) {
            let tracks = try await StemSongs.tracks(of: song)
            guard tracks.count == 5, let shortest = tracks.map({ $0[0].count }).min() else { continue }
            let count = shortest / window * window
            let vocals = tracks[4].map { Array($0[0..<count]) }
            let rest = (0..<2).map { vDSP.add(vDSP.add(tracks[1][$0][0..<count], tracks[2][$0][0..<count]), tracks[3][$0][0..<count]) }
            for channel in 0..<2 { mix[channel] += vDSP.add(rest[channel], vocals[channel]) + rest[channel] }
            // Sung where the vocals are within 30 dB of the mix's level.
            let level = vDSP.rootMeanSquare(rest[0]) + vDSP.rootMeanSquare(vocals[0])
            let first = truth.count
            truth += stride(from: 0, to: count, by: window).map { vDSP.rootMeanSquare(vocals[0][$0..<$0 + window]) > level * 0.0316 }
            truth += [Bool](repeating: false, count: count / window)
            songs.append((String(song.lastPathComponent.prefix(24)), first..<truth.count))
        }
        return (try write(mix), truth, songs)
    }

    private static func write(_ sound: StemSongs.Stereo) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "sung-\(UUID().uuidString).caf")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sound[0].count)))
        buffer.frameLength = buffer.frameCapacity
        for channel in 0..<2 { buffer.floatChannelData![channel].update(from: sound[channel], count: sound[channel].count) }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        return url
    }

    /// The share of what was marked that is sung, and of what is sung that
    /// was marked.
    private static func score(_ marked: [Bool], _ truth: [Bool]) -> String {
        let both = zip(marked, truth).count { $0 && $1 }
        let wrong = zip(marked, truth).count { $0 && !$1 }, missed = zip(marked, truth).count { !$0 && $1 }
        return String(
            format: "%.0f%% of marked is sung, %.0f%% of sung is marked",
            100 * Double(both) / Double(max(1, both + wrong)), 100 * Double(both) / Double(max(1, both + missed))
        )
    }

    @Test func findsTheSinging() async throws {
        guard #available(macOS 27, *) else { return }
        let (url, truth, songs) = try await Self.medley()
        defer { try? FileManager.default.removeItem(at: url) }
        let clock = ContinuousClock()
        let began = clock.now
        let found = try await SungRanges.find(in: url)
        let took = clock.now - began
        print("Measured: \(Double(truth.count) / 10) s of song took \(took)")
        let marked = truth.indices.map { found.isSung(from: Double($0) / 10, to: Double($0 + 1) / 10) }
        print("Measured: ranges: \(Self.score(marked, truth)); \(found.ranges.count) ranges")
        for song in songs {
            print("Measured: \(song.name): sung   " + song.windows.map { truth[$0] ? "#" : "." }.joined())
            print("Measured: \(song.name): marked " + song.windows.map { marked[$0] ? "#" : "." }.joined())
        }

        let session = try await MusicUnderstandingSession(asset: AVURLAsset(url: url))
        let vocal = try await session.analyze(for: [.instrumentActivity]).instrumentActivity?.activity[.vocal] ?? []
        print("Measured: activity: \(vocal.count) values, \(vocal.prefix(4).map { ($0.time.seconds, $0.value) })")
        for threshold in stride(from: Float(0.1), to: 1, by: 0.1) {
            var active = [Bool](repeating: false, count: truth.count)
            var at = 0
            for index in active.indices {
                while at + 1 < vocal.count, vocal[at + 1].time.seconds <= (Double(index) + 0.5) / 10 { at += 1 }
                active[index] = vocal.indices.contains(at) && vocal[at].value >= threshold
            }
            print(String(format: "Measured: activity from %.1f: ", threshold) + Self.score(active, truth))
        }
        #expect(!found.isEmpty)
    }

    /// Each excerpt on its own, with its vocals and without.
    @Test func hearsShortFiles() async throws {
        for song in try await StemSongs.files().prefix(12) {
            let tracks = try await StemSongs.tracks(of: song)
            guard tracks.count == 5, let count = tracks.map({ $0[0].count }).min() else { continue }
            let rest = (0..<2).map { vDSP.add(vDSP.add(tracks[1][$0][0..<count], tracks[2][$0][0..<count]), tracks[3][$0][0..<count]) }
            var line = "Measured: \(song.lastPathComponent.prefix(24)) alone:"
            for (name, sound) in [("sung", (0..<2).map { vDSP.add(rest[$0], tracks[4][$0][0..<count]) }), ("without", rest)] {
                let url = try Self.write(sound)
                defer { try? FileManager.default.removeItem(at: url) }
                do {
                    line += " \(name) \(try await SungRanges.find(in: url).ranges.map { String(format: "%.1f–%.1f", $0.lowerBound, $0.upperBound) })"
                } catch {
                    line += " \(name) failed: \(error)"
                }
            }
            print(line)
        }
    }
}
#endif
