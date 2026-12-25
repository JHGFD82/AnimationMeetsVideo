import SwiftUI

/// The other way of looking at the sound than `WaveformSoundChart` above
/// or below it, small and with nothing to set: how loud it was over the
/// last seconds, up to now, while that chart is of its frequencies; and its
/// frequencies now, bass to treble, while that one is of its loudness.
struct WaveformOverviewChart: View {
    let kind: Kind
    /// Nil until the sound has been heard.
    let heard: WaveformListening?

    enum Kind: Equatable {
        case overTime, bassToTreble

        /// Beside the chart of `mode`.
        init(beside mode: WaveformMode) { self = mode == .level ? .bassToTreble : .overTime }

        var name: String { self == .overTime ? "Over Time" : "Bass to Treble" }
        var ends: (String, String) { self == .overTime ? ("\(Int(Double(WaveformListening.levelCount) * WaveformListening.levelStep)) s ago", "Now") : ("20 Hz", "20k Hz") }
        /// The chart it is beside.
        var other: Kind { self == .overTime ? .bassToTreble : .overTime }
    }

    static let height: CGFloat = 56

    var body: some View {
        Canvas { context, size in
            let plot = CGRect(origin: .zero, size: size).insetBy(dx: 12, dy: 4)
            context.stroke(
                Path { $0.move(to: CGPoint(x: plot.minX, y: kind == .overTime ? plot.midY : plot.maxY)); $0.addLine(to: CGPoint(x: plot.maxX, y: kind == .overTime ? plot.midY : plot.maxY)) },
                with: .color(.white.opacity(0.1)), lineWidth: 1
            )
            let shares = Self.shares(kind, heard)
            guard shares.count > 1 else { return }
            context.fill(Self.shape(shares, isMirrored: kind == .overTime, in: plot), with: .color(Design.ToolTone.waveformDesigner.color.opacity(0.75)))
        }
        .frame(height: Self.height)
        .accessibilityElement()
        .accessibilityLabel(kind == .overTime ? "Loudness Over Time" : "Frequencies, Bass to Treble")
        .accessibilityValue(value)
        .help(kind == .overTime
            ? "How loud the sound was over the last seconds, up to the playhead"
            : "How loud each frequency is at the playhead, from bass to treble")
    }

    private var value: String {
        guard let heard else { return "Reading the sound" }
        if kind == .overTime { return "\(NumericExpression.format(heard.levels.last ?? WaveformListening.lowest, maxFractionDigits: 0)) decibels now" }
        guard let loudest = heard.bands.indices.max(by: { heard.bands[$0] < heard.bands[$1] }) else { return "" }
        return "Loudest at \(NumericExpression.format(WaveformListening.frequencies[loudest], maxFractionDigits: 0)) hertz"
    }

    /// How tall each point is: amplitude over time, as a clip's waveform
    /// is drawn, and decibels over the frequencies, as the large chart.
    nonisolated static func shares(_ kind: Kind, _ heard: WaveformListening?) -> [Double] {
        guard let heard else { return [] }
        return kind == .overTime ? heard.levels.map { $0 <= WaveformListening.lowest ? 0 : min(pow(10, $0 / 20), 1) } : heard.bands.map(WaveformSoundChart.up)
    }

    nonisolated static func shape(_ shares: [Double], isMirrored: Bool, in plot: CGRect) -> Path {
        func point(_ index: Int, _ side: CGFloat) -> CGPoint {
            let x = plot.minX + plot.width * CGFloat(index) / CGFloat(max(shares.count - 1, 1))
            return isMirrored
                ? CGPoint(x: x, y: plot.midY - side * plot.height / 2 * shares[index])
                : CGPoint(x: x, y: side > 0 ? plot.maxY - plot.height * shares[index] : plot.maxY)
        }
        return Path { path in
            path.addLines(shares.indices.map { point($0, 1) } + shares.indices.reversed().map { point($0, -1) })
            path.closeSubpath()
        }
    }
}
