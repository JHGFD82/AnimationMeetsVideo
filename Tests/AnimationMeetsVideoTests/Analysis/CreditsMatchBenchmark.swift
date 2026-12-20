import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Tries finding a marked opening or ending in a real season's other
/// episodes (`CreditsMatcher`), with what the app works out about each as
/// it is imported:
///
///     CREDITS_BENCH=<folder of episodes> CREDITS_MARKS=S02E01,12.2,45 \
///         swift test -c release -Xswiftc -enable-testing \
///         --filter CreditsMatchBenchmark
///
/// The folder is looked through with those in it; episodes are told by the
/// S01E02 in their names. Several marks are separated by semicolons. What
/// is worked out is kept in `build/credits-bench` by file name, since an
/// episode takes some seconds, and the episodes are only read. Nothing is
/// asserted: the rows are to be compared with the episodes.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["CREDITS_BENCH"] != nil))
struct CreditsMatchBenchmark {
    private static func say(_ row: String) {
        print("CreditsMatchBenchmark: \(row)")
        fflush(stdout)
    }

    private struct Episode: Sendable {
        var name: String
        var audio: AudioEnvelope?
        var scores: ChangeScoreTrack

        var trace: CreditsTrace { CreditsTrace(scores: scores, audio: audio) }
        var clip: MediaClip {
            let end = scores.times.last.map { CMTime(value: $0, timescale: scores.timescale) } ?? .zero
            return MediaClip(
                name: name, kind: .video, url: nil, duration: end, frameRate: Double(scores.times.count - 1) / max(end.seconds, 1),
                colorSpace: .rec709, codecName: ""
            )
        }
        var scenes: [SceneRange] {
            var project = EditingProject.empty
            let clip = clip
            project.addMedia(clip)
            return project.scenes(ofAsset: clip.id, track: scores)
        }

        func isOnCuts(_ range: CMTimeRange) -> Bool {
            let cuts = scenes.flatMap { [$0.start, $0.end] }
            return cuts.contains(range.start) && cuts.contains(range.end)
        }
    }

    private static func episode(_ url: URL, name: String, cache: URL) async throws -> Episode {
        let audioFile = cache.appending(path: "\(name).audio"), scoresFile = cache.appending(path: "\(name).scores")
        if let audio = try? Data(contentsOf: audioFile), let scores = try? Data(contentsOf: scoresFile) {
            return Episode(
                name: name, audio: audio.isEmpty ? nil : try AudioEnvelope(decoding: audio), scores: try ChangeScoreTrack(decoding: scores)
            )
        }
        let audio = try await ReferenceCapture.audioEnvelope(url: url)
        let scores = try await FrameScorer.score(url: url)
        try (audio?.encoded() ?? Data()).write(to: audioFile)
        try scores.encoded().write(to: scoresFile)
        return Episode(name: name, audio: audio, scores: scores)
    }

    private static func episodes(in folder: URL) async throws -> [Episode] {
        let cache = URL(filePath: FileManager.default.currentDirectoryPath).appending(path: "build/credits-bench")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        var named: [(String, URL)] = []
        for file in files where ["mp4", "mov", "mkv", "m4v"].contains(file.pathExtension.lowercased()) {
            guard let found = file.lastPathComponent.range(of: #"[Ss]\d+[Ee]\d+"#, options: .regularExpression) else { continue }
            named.append((String(file.lastPathComponent[found]).uppercased(), file))
        }
        named.sort { $0.0 < $1.0 }
        var episodes: [Episode] = []
        for (name, file) in named {
            let start = ContinuousClock.now
            episodes.append(try await episode(file, name: name, cache: cache))
            let took = (ContinuousClock.now - start) / .seconds(1)
            if took > 0.5 { say(String(format: "%@ read in %.1f s", name, took)) }
        }
        return episodes
    }

    @Test func run() async throws {
        let environment = ProcessInfo.processInfo.environment
        let episodes = try await Self.episodes(in: URL(filePath: try #require(environment["CREDITS_BENCH"])))
        #expect(!episodes.isEmpty)
        for mark in (environment["CREDITS_MARKS"] ?? "").split(separator: ";") {
            let parts = mark.split(separator: ",")
            guard parts.count == 3, let from = Double(parts[1]), let to = Double(parts[2]),
                  let source = episodes.first(where: { $0.name == parts[0] })
            else { continue }
            let range = CMTimeRange(
                start: CMTime(seconds: from, preferredTimescale: 90_000), end: CMTime(seconds: to, preferredTimescale: 90_000)
            )
            let start = ContinuousClock.now
            let matches = try CreditsMatcher.find(range, in: source.trace, among: episodes.map(\.trace))
            let (wider, found) = CreditsMatcher.widen(range, in: source.trace, matches: matches, among: episodes.map(\.trace))
            let took = (ContinuousClock.now - start) / .milliseconds(Double(episodes.count))
            Self.say(String(format: "%@ in %d episodes, %.0f ms each", String(mark), episodes.count, took))
            if wider != range { Self.say(String(format: "  wider: %.3f to %.3f", wider.start.seconds, wider.end.seconds)) }
            for (episode, match) in zip(episodes, found) {
                guard let match else { Self.say("  \(episode.name) -"); continue }
                let range = episode.clip.onCuts(match.range, of: episode.scenes)
                let frames = (CMTimeSubtract(range.start, match.range.start).seconds, CMTimeSubtract(range.end, match.range.end).seconds)
                Self.say(String(
                    format: "  %@ %8.3f to %8.3f %@, to cuts by %+.0f and %+.0f ms%@", episode.name, range.start.seconds, range.end.seconds,
                    "\(match.agreement)", frames.0 * 1000, frames.1 * 1000, episode.isOnCuts(range) ? "" : " (not at cuts)"
                ))
            }
        }
    }
}
