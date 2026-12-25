import Foundation

/// How much of a picture there is of each tone, from black to reference
/// white, in red, green and blue: what is behind a tone graph and over the
/// Levels sliders.
struct ToneHistogram: Equatable, Sendable {
    /// Steps from black to white.
    static let count = 128

    /// Red, green and blue, each the share of the picture at each step.
    /// Tones past either end are in the last step on that side.
    private(set) var channels: [[Double]]

    init(channels: [[Double]]) {
        precondition(channels.count == 3 && channels.allSatisfy { $0.count == Self.count })
        self.channels = channels
    }

    /// The tones of a picture in a timeline's values. One of its 256 values
    /// is several steps wide where the tones are stretched and less than
    /// one where they aren't, so each is spread over the tones it covers
    /// rather than leaving gaps and spikes like a comb.
    init(_ sample: ColorSample, in space: ProjectColorSpace) {
        let codes = 256
        var counts = [[Double]](repeating: [Double](repeating: 0, count: codes), count: 3), total = 0.0
        for color in sample.colors where color.w > 0.5 {
            total += 1
            for channel in 0..<3 { counts[channel][Int((color[channel].clamped(between: 0, and: 1) * Float(codes - 1)).rounded())] += 1 }
        }
        let edges = (0...codes).map { ColorMath.tone(((Double($0) - 0.5) / Double(codes - 1)).clamped(between: 0, and: 1), in: space) }
        channels = counts.map { channel in
            var steps = [Double](repeating: 0, count: Self.count)
            for (code, count) in channel.enumerated() where count > 0 { Self.spread(count / total, from: edges[code], to: edges[code + 1], in: &steps) }
            return steps
        }
    }

    /// The same picture's with each tone made another by `change`: what
    /// reaches a channel's own levels or curve after those of all three.
    func mapped(by change: (Double) -> Double) -> ToneHistogram {
        let edges = (0...Self.count).map { change(Double($0) / Double(Self.count)) }
        return ToneHistogram(channels: channels.map { channel in
            var steps = [Double](repeating: 0, count: Self.count)
            for (step, share) in channel.enumerated() where share > 0 { Self.spread(share, from: edges[step], to: edges[step + 1], in: &steps) }
            return steps
        })
    }

    private static func spread(_ share: Double, from: Double, to: Double, in steps: inout [Double]) {
        let last = Double(steps.count)
        let low = (min(from, to) * last).clamped(between: 0, and: last), high = (max(from, to) * last).clamped(between: 0, and: last)
        guard high - low > 1e-6 else {
            steps[min(Int(low), steps.count - 1)] += share
            return
        }
        for step in Int(low)..<min(Int(high.rounded(.up)), steps.count) {
            let covered = min(high, Double(step + 1)) - max(low, Double(step))
            if covered > 0 { steps[step] += share * covered / (high - low) }
        }
    }

    /// One channel's shares, or for white all three's together.
    func shares(of tint: CurveTint) -> [Double] {
        switch tint {
        case .red: channels[0]
        case .green: channels[1]
        case .blue: channels[2]
        case .white: (0..<Self.count).map { (channels[0][$0] + channels[1][$0] + channels[2][$0]) / 3 }
        }
    }

    /// How tall each step is drawn, 1 for the tallest but the ends, where
    /// what is clipped piles up and would flatten the rest. By the square
    /// root, so a cartoon's flat colors don't leave the rest out of sight.
    func heights(of tint: CurveTint) -> [Double] {
        let shares = shares(of: tint)
        let tallest = max(shares[1..<(Self.count - 1)].max() ?? 0, 1e-9)
        return shares.map { min(($0 / tallest).squareRoot(), 1) }
    }

    /// The darkest and brightest tones of a channel, leaving out the
    /// thousandth of the picture past each: what Auto takes as black and
    /// white. White is the darkest and brightest of all three, so that the
    /// colors stay as they are. Nil for a picture of about one tone.
    func ends(of tint: CurveTint, leavingOut share: Double = 0.001) -> ClosedRange<Double>? {
        func range(_ steps: [Double]) -> ClosedRange<Double>? {
            let total = steps.reduce(0, +)
            guard total > 0 else { return nil }
            var below = 0.0, above = 0.0, first = 0, last = steps.count - 1
            while first < last, below + steps[first] <= share * total {
                below += steps[first]
                first += 1
            }
            while last > first, above + steps[last] <= share * total {
                above += steps[last]
                last -= 1
            }
            return Double(first) / Double(steps.count)...Double(last + 1) / Double(steps.count)
        }
        let ranges = (tint == .white ? channels : [shares(of: tint)]).compactMap(range)
        guard let low = ranges.map(\.lowerBound).min(), let high = ranges.map(\.upperBound).max(), high - low >= 0.05 else { return nil }
        return low...high
    }
}
