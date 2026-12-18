import CoreMedia
import Testing
@testable import AnimationMeetsVideo

struct CoveringRangesTests {
    /// The same clips as looking at every one for every stretch.
    @Test func stretchesFindTheClipsCoveringThem() {
        var random = SeededGenerator(state: 125)
        for _ in 0..<50 {
            let ranges = (0..<40).map { _ in
                CMTimeRange(
                    start: CMTime(value: Int64.random(in: 0..<60, using: &random), timescale: 24),
                    duration: CMTime(value: Int64.random(in: 0..<30, using: &random), timescale: 24)
                )
            }
            let edges = Set(ranges.flatMap { [$0.start.value, $0.end.value] }).sorted()
            var covering = CoveringRanges(ranges)
            for (start, end) in zip(edges, edges.dropFirst()) {
                let stretch = CMTimeRange(start: CMTime(value: start, timescale: 24), end: CMTime(value: end, timescale: 24))
                let expected = ranges.indices.filter { ranges[$0].start <= stretch.start && ranges[$0].end >= stretch.end }
                #expect(covering.places(over: stretch) == expected)
            }
        }
    }
}
