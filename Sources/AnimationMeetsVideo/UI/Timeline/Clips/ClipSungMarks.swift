import SwiftUI

/// Where a Music clip's song is sung: light bars along the clip's foot, on
/// a dark strip that shows once the song has been listened to, so a song
/// with no singing can be told from one not heard yet.
struct ClipSungMarks: View {
    nonisolated static let height: CGFloat = 5

    let url: URL
    /// Which file time each point across is.
    let fileTimes: WaveformFileTimes
    let width: CGFloat
    /// Off, a song not listened to yet isn't, until it is on again: for a
    /// clip being dragged.
    var loads = true
    @AppStorage(Preferences.marksSinging) private var isOn = true

    var body: some View {
        if isOn, let sung = SungRangesCache.shared.ranges(for: url, starts: loads) {
            let places = fileTimes.places(of: sung.ranges, width: width)
            ZStack {
                Rectangle().fill(.black.opacity(0.4))
                Path { path in
                    for place in places {
                        path.addRect(CGRect(x: place.lowerBound, y: 1, width: max(1, place.upperBound - place.lowerBound), height: Self.height - 2))
                    }
                }
                .fill(Design.textOnColor)
            }
            .frame(width: width, height: Self.height)
            .allowsHitTesting(false)
            // The clip's description says it (`ClipBlockView`).
            .accessibilityHidden(true)
        }
    }
}

extension WaveformFileTimes {
    /// Where across, from 0 to `width`, stretches of the file are shown,
    /// joined where they touch. `ranges` are in order and apart. A stretch
    /// shows more than once in a looped clip, and backwards in a reversed
    /// one.
    func places(of ranges: [ClosedRange<Double>], width: CGFloat) -> [ClosedRange<CGFloat>] {
        guard width > 0, !ranges.isEmpty else { return [] }
        var places: [ClosedRange<CGFloat>] = []
        for index in anchors.indices.dropLast() {
            let a = anchors[index], b = anchors[index + 1]
            guard b.x > a.x else { continue }
            // The end stretches go on past their anchors.
            let from = index == 0 ? 0 : max(0, a.x), to = index == anchors.count - 2 ? width : min(width, b.x)
            guard to > from else { continue }
            let slope = (b.seconds - a.seconds) / Double(b.x - a.x)
            func seconds(_ x: CGFloat) -> Double { a.seconds + slope * Double(x - a.x) }
            let low = min(seconds(from), seconds(to)), high = max(seconds(from), seconds(to))
            // The first range ending past what the stretch starts at.
            var first = 0, end = ranges.count
            while first < end {
                let middle = (first + end) / 2
                if ranges[middle].upperBound > low { end = middle } else { first = middle + 1 }
            }
            for range in ranges[first...] {
                guard range.lowerBound < high || (slope == 0 && range.contains(low)) else { break }
                guard slope != 0 else {
                    // Held on one moment, which is sung.
                    places.append(from...to)
                    break
                }
                let ends = [range.lowerBound, range.upperBound].map { (a.x + CGFloat(($0 - a.seconds) / slope)).clamped(between: from, and: to) }
                places.append(min(ends[0], ends[1])...max(ends[0], ends[1]))
            }
        }
        return places.sorted { $0.lowerBound < $1.lowerBound }.reduce(into: []) { joined, place in
            if let last = joined.last, place.lowerBound <= last.upperBound + 0.01 {
                joined[joined.count - 1] = last.lowerBound...max(last.upperBound, place.upperBound)
            } else {
                joined.append(place)
            }
        }
    }
}
