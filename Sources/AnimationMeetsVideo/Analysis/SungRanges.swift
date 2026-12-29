import AVFoundation
import Foundation
import MusicUnderstanding

/// When a sound file is sung in, for marking on Music clips: the ranges
/// macOS's Music Understanding hears vocals in. See docs/project-music.md,
/// "Where the singing is".
struct SungRanges: Codable, Equatable, Sendable {
    /// Seconds of the file, in order and apart from each other.
    let ranges: [ClosedRange<Double>]

    /// Sorts `ranges` and joins those that touch.
    init(_ ranges: [ClosedRange<Double>]) {
        var joined: [ClosedRange<Double>] = []
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = joined.last, range.lowerBound <= last.upperBound {
                joined[joined.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
            } else {
                joined.append(range)
            }
        }
        self.ranges = joined
    }

    init(from decoder: any Decoder) throws {
        self.init(try decoder.singleValueContainer().decode([ClosedRange<Double>].self))
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(ranges)
    }

    var isEmpty: Bool { ranges.isEmpty }

    /// Whether any of the file between two times, in seconds, is sung.
    func isSung(from start: Double, to end: Double) -> Bool {
        // The first range ending past `start`.
        var low = 0, high = ranges.count
        while low < high {
            let middle = (low + high) / 2
            if ranges[middle].upperBound > start { high = middle } else { low = middle + 1 }
        }
        return low < ranges.count && ranges[low].lowerBound < max(end, start.nextUp)
    }
}

extension SungRanges {
    /// Listens to a file's sound for singing. Cancelling stops it.
    static func find(in url: URL) async throws -> SungRanges {
        let session = try await MusicUnderstandingSession(asset: MediaFile.asset(at: url))
        let result = try await withTaskCancellationHandler {
            try await session.analyze(for: [.instrumentActivity])
        } onCancel: {
            Task { await session.cancel() }
        }
        try Task.checkCancellation()
        let sung = result.instrumentActivity?.ranges[.vocal] ?? []
        return SungRanges(sung.compactMap { range in
            let start = range.start.seconds, end = range.end.seconds
            return start.isFinite && end.isFinite && end > start ? start...end : nil
        })
    }
}
