import AVFoundation
import Foundation
import MusicUnderstanding
@testable import AnimationMeetsVideo

/// A song's rhythm as Apple's Music Understanding framework finds it, for
/// `BeatCorpusTests` to score beside the app's detection
/// (docs/beat-detection.md, "Beside Music Understanding"). The app itself
/// doesn't use the framework. Times are in seconds, in order.
struct MusicUnderstandingRhythm: Sendable {
    var beats: [Double]
    /// Where each bar starts.
    var bars: [Double]
    /// The one tempo it gives for the whole song; nil when it found fewer
    /// than two beats.
    var beatsPerMinute: Double?

    /// Finds the rhythm of the song in a file.
    typealias Finder = @Sendable (URL) async throws -> MusicUnderstandingRhythm

    enum Failure: Error, CustomStringConvertible {
        case needsMacOS27, noRhythm

        var description: String {
            switch self {
            case .needsMacOS27: "Music Understanding needs macOS 27"
            case .noRhythm: "Music Understanding gave no rhythm"
            }
        }
    }

    /// Opens the file as detection does, with exact timing, so both give
    /// times on the same clock.
    @Sendable static func find(in url: URL) async throws -> MusicUnderstandingRhythm {
        guard #available(macOS 27, *) else { throw Failure.needsMacOS27 }
        // A session runs one analysis only.
        let session = try await MusicUnderstandingSession(asset: MediaFile.asset(at: url))
        guard let rhythm = try await session.analyze(for: [.rhythm]).rhythm else { throw Failure.noRhythm }
        func seconds(_ times: [CMTime]) -> [Double] { times.map(\.seconds).filter(\.isFinite).sorted() }
        return MusicUnderstandingRhythm(
            beats: seconds(rhythm.beats), bars: seconds(rhythm.bars), beatsPerMinute: rhythm.beatsPerMinute.map(Double.init)
        )
    }
}
