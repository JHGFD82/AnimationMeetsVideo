import CoreMedia
import SwiftUI

/// A clip's sound, drawn faded behind its label once its layer is tall
/// enough to read one: below `minimumHeight` it isn't drawn at all, and it
/// fades in over the next `fadeRange` points of height, so vertical zoom
/// brings it up gradually rather than switching it on.
///
/// With `splitsChannels` (a layer showing its channels) each channel gets
/// a band of its own, left above right, at any height.
struct ClipWaveform: View {
    nonisolated static let minimumHeight: CGFloat = 64
    nonisolated static let fadeRange: CGFloat = 32

    let url: URL
    /// Which file time each point across is.
    let fileTimes: WaveformFileTimes
    let width: CGFloat
    let height: CGFloat
    var splitsChannels = false
    /// Off, a waveform not read yet isn't read, until it is on again: for
    /// a clip being dragged.
    var loads = true

    init(url: URL, fileTimes: WaveformFileTimes, width: CGFloat, height: CGFloat, splitsChannels: Bool = false, loads: Bool = true) {
        self.url = url
        self.fileTimes = fileTimes
        self.width = width
        self.height = height
        self.splitsChannels = splitsChannels
        self.loads = loads
    }

    /// Sound read at one speed: `fileStart` (in seconds of the file) at
    /// the left edge, and `secondsPerPoint` more for each point across.
    init(url: URL, fileStart: Double, secondsPerPoint: Double, width: CGFloat, height: CGFloat, splitsChannels: Bool = false) {
        self.init(
            url: url, fileTimes: .linear(start: fileStart, secondsPerPoint: secondsPerPoint),
            width: width, height: height, splitsChannels: splitsChannels
        )
    }

    /// How strongly a layer `height` tall shows its waveform, 0 to 1.
    nonisolated static func strength(atHeight height: CGFloat) -> Double {
        Double(((height - minimumHeight) / fadeRange).clamped(between: 0, and: 1))
    }

    nonisolated static func opacity(atHeight height: CGFloat, splitsChannels: Bool) -> Double {
        splitsChannels ? 0.45 : 0.32 * strength(atHeight: height)
    }

    /// Names for the bands of a split waveform.
    static func channelName(_ channel: Int, of count: Int) -> String {
        guard count == 2 else { return count == 1 ? "M" : "\(channel + 1)" }
        return channel == 0 ? "L" : "R"
    }

    var body: some View {
        let cache = WaveformCache.shared
        if let waveform = loads ? cache.waveform(for: url) : cache.loadedWaveform(for: url), !waveform.peaks.isEmpty {
            let bands: [Int?] = splitsChannels ? waveform.channels.indices.map { $0 } : [nil]
            Canvas(rendersAsynchronously: true) { context, size in
                let bandHeight = size.height / CGFloat(bands.count)
                for (index, channel) in bands.enumerated() {
                    let band = CGRect(x: 0, y: CGFloat(index) * bandHeight, width: size.width, height: bandHeight)
                    context.fill(Self.bars(of: waveform, at: fileTimes, channel: channel, in: band), with: .color(Design.textOnColor))
                    if index > 0 {
                        context.fill(Path(CGRect(x: 0, y: band.minY - 0.5, width: size.width, height: 1)), with: .color(.black.opacity(0.35)))
                    }
                }
            }
            .frame(width: width, height: height)
            .opacity(Self.opacity(atHeight: height, splitsChannels: splitsChannels))
            .overlay(alignment: .topLeading) {
                if splitsChannels, bands.count > 1 {
                    VStack(spacing: 0) {
                        ForEach(bands.indices, id: \.self) { index in
                            Text(Self.channelName(index, of: bands.count))
                                .font(Design.Typeface.micro)
                                .foregroundStyle(Design.textOnColor.opacity(0.8))
                                .padding(.leading, Design.Space.tight)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                        }
                    }
                    .frame(width: width, height: height)
                }
            }
            .allowsHitTesting(false)
        }
    }

    /// How far apart the bars are.
    nonisolated static let barStep: CGFloat = 2

    /// A bar every `barStep` points, mirrored about the middle of `band`.
    nonisolated static func bars(of waveform: Waveform, at fileTimes: WaveformFileTimes, channel: Int?, in band: CGRect) -> Path {
        let step = barStep
        let middle = band.midY
        let reach = max(1, band.height / 2 - 3)
        var path = Path()
        var x: CGFloat = 0
        while x < band.width {
            let peak = CGFloat(fileTimes.ranges(fromX: x, to: x + step).map {
                waveform.peak(from: $0.lowerBound, to: $0.upperBound, channel: channel)
            }.max() ?? 0)
            let half = max(0.5, peak * reach)
            path.addRect(CGRect(x: band.minX + x, y: middle - half, width: step - 0.6, height: half * 2))
            x += step
        }
        return path
    }
}

/// Which time of a file each point across a waveform shows: straight
/// between anchors, and on along the last stretch past the ends. Two
/// anchors draw sound read at one speed; a clip whose speed changes along
/// it is anchored every few points, and where each speed is set. Two
/// anchors at one place are a jump there, where a looped clip starts over.
struct WaveformFileTimes: Equatable, Sendable {
    struct Anchor: Equatable, Sendable {
        /// Points from the left edge.
        var x: CGFloat
        /// Seconds of the file.
        var seconds: Double
    }

    /// Sorted by `x`, at least two; those of a jump in the order given.
    let anchors: [Anchor]
    /// The first anchor of each jump.
    private let jumps: [Int]

    init(anchors: [Anchor]) {
        var sorted = anchors.enumerated().sorted { ($0.element.x, $0.offset) < ($1.element.x, $1.offset) }.map(\.element)
        if sorted.count == 1 { sorted.append(Anchor(x: sorted[0].x + 1, seconds: sorted[0].seconds)) }
        self.anchors = sorted
        jumps = sorted.indices.dropLast().filter { sorted[$0].x == sorted[$0 + 1].x }
    }

    static func linear(start: Double, secondsPerPoint: Double) -> WaveformFileTimes {
        WaveformFileTimes(anchors: [Anchor(x: 0, seconds: start), Anchor(x: 1, seconds: start + secondsPerPoint)])
    }

    /// The stretches of the file shown from `x` to `end`: one, but for each
    /// jump between them. Backwards the file is read toward its start, and
    /// a range is the same either way.
    func ranges(fromX x: CGFloat, to end: CGFloat) -> [ClosedRange<Double>] {
        func range(_ a: Double, _ b: Double) -> ClosedRange<Double> { min(a, b)...max(a, b) }
        var from = seconds(atX: x)
        var ranges: [ClosedRange<Double>] = []
        // The first jump past `x`.
        var low = 0, high = jumps.count
        while low < high {
            let middle = (low + high) / 2
            if anchors[jumps[middle]].x > x { high = middle } else { low = middle + 1 }
        }
        for jump in jumps[low...] {
            guard anchors[jump].x <= end else { break }
            ranges.append(range(from, anchors[jump].seconds))
            if anchors[jump].x == end { return ranges }
            from = anchors[jump + 1].seconds
        }
        ranges.append(range(from, seconds(atX: end)))
        return ranges
    }

    /// The file time at `x`; at a jump, what comes after it.
    func seconds(atX x: CGFloat) -> Double {
        guard anchors.count >= 2 else { return anchors.first?.seconds ?? 0 }
        // The stretch holding `x`, or the nearest end one.
        var low = 0, high = anchors.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if anchors[middle].x <= x { low = middle } else { high = middle }
        }
        let a = anchors[low], b = anchors[high]
        guard b.x > a.x else { return a.seconds }
        return a.seconds + (b.seconds - a.seconds) * Double((x - a.x) / (b.x - a.x))
    }
}
