import CoreGraphics
import CoreMedia
import Foundation

/// Small pictures of each kind of Waveform graph (`WaveformGraph`), for
/// the Graph picker's buttons: each drawn by `WaveformDrawing` itself, as
/// a new Waveform set up as that graph draws it, from a made-up sound (a
/// low chord over partials spread across the spectrum, falling off
/// toward the highs, swelling twice a second, a little different on the
/// right), so the picture is what the graph will look like.
enum WaveformPreview {
    /// The frame the previews are drawn on.
    static let frame = CGSize(width: 160, height: 90)

    /// The shapes of `graph`'s picture on `frame`, each with how opaque it
    /// is. Worked out once a graph.
    static func shapes(of graph: WaveformGraph) -> [(path: CGPath, alpha: Double)] {
        lock.withLock {
            if let kept = drawn[graph] { return kept }
            let made = draw(graph)
            drawn[graph] = made
            return made
        }
    }

    nonisolated(unsafe) private static var drawn: [WaveformGraph: [(path: CGPath, alpha: Double)]] = [:]
    private static let lock = NSLock()

    private static let audio: WaveformAudio = {
        let audio = WaveformAudio()
        audio.store(samples, for: url)
        return audio
    }()

    /// The made-up sound, four seconds of it.
    static let samples: WaveformAudio.Samples = {
        let rate = WaveformAudio.Samples.rate
        let count = Int(rate * seconds)
        var left = [Int16](repeating: 0, count: count), right = left
        // Partials from 40 Hz to 16 kHz, a third of an octave apart, each
        // quieter than the last, with phases that don't line up.
        let partials = (0..<28).map { k in (frequency: 40 * pow(2, Double(k) / 3), level: 0.18 / pow(1.12, Double(k)), phase: Double(k * k) * 0.7) }
        for i in 0..<count {
            let t = Double(i) / rate
            let swell = 0.55 + 0.45 * sin(2 * .pi * 2 * t)
            let chord = sin(2 * .pi * 110 * t) * 0.35 + sin(2 * .pi * 165 * t) * 0.2
            let spread = partials.reduce(0) { $0 + sin(2 * .pi * $1.frequency * t + $1.phase) * $1.level }
            left[i] = Int16(((chord + spread) * swell * 26_000).clamped(between: -32_000, and: 32_000))
            let other = sin(2 * .pi * 110 * t + 1.2) * 0.35 + partials.reduce(0) { $0 + cos(2 * .pi * $1.frequency * t + $1.phase) * $1.level }
            right[i] = Int16((other * swell * 26_000).clamped(between: -32_000, and: 32_000))
        }
        return WaveformAudio.Samples(channels: [left, right])
    }()

    private static let seconds = 4.0
    private static let url = URL(fileURLWithPath: "/amv-waveform-preview.wav")

    /// A picture on `frame`, in colors.
    struct Picture: @unchecked Sendable {
        /// Never changed once made.
        let paints: [WaveformDrawing.Paint]
    }

    /// The picture of `graph` drawn from what is heard at `moment`, for the
    /// Waveform Designer, whose tiles are of the sound chosen.
    static func picture(of graph: WaveformGraph, at moment: WaveformListening.Moment, audio: WaveformAudio = .shared) -> Picture {
        picture(arranged(graph), at: moment, audio: audio)
    }

    /// The same of a style (`LookRecipes.waveformStyles`), as it is but for
    /// its place, and lines and dots a tile can show.
    static func picture(ofStyle style: Effect, at moment: WaveformListening.Moment, audio: WaveformAudio = .shared) -> Picture {
        var effect = style
        func set(_ kind: ControlKind, _ values: [Double]) { effect.changeControl(kind) { $0.number = AnimatedValue(ComponentValue(values: values)) } }
        func number(_ kind: ControlKind) -> Double { effect.control(kind)?.values(at: .zero).first ?? 0 }
        let mode = effect.choice(.waveMode, as: WaveformMode.self) ?? .wave
        let isRadial = effect.choice(.waveShape, as: WaveformShape.self) == .radial
        let isMirrored = effect.choice(.waveSide, as: WaveformSide.self) == .both || effect.choice(.waveStereo, as: WaveformStereo.self) == .split
        let standsUp = mode.isMeasured && !isMirrored && !isRadial
        set(.waveStart, [-66, standsUp ? 36 : 0])
        set(.waveEnd, [66, standsUp ? 36 : 0])
        set(.waveCenter, [0, 0])
        set(.waveRadius, [22])
        set(.waveHeight, [isRadial ? 18 : standsUp ? 72 : 38])
        if number(.strokeWidth) > 0 { set(.strokeWidth, [max(number(.strokeWidth) * 0.6, 1)]) }
        if number(.dotSize) > 0 { set(.dotSize, [max(number(.dotSize) * 0.6, 2)]) }
        set(.waveSamples, [min(number(.waveSamples), mode == .wave ? 160 : 32)])
        return picture(effect, at: moment, audio: audio)
    }

    private static func picture(_ effect: Effect, at moment: WaveformListening.Moment, audio: WaveformAudio) -> Picture {
        var effect = effect
        let mode = effect.choice(.waveMode, as: WaveformMode.self) ?? .wave
        if mode == .spectrogram, let window = effect.control(.waveWindow)?.values(at: .zero).first {
            // More columns than a tile has points take seconds to measure.
            effect.changeControl(.waveWindow) { $0.number = AnimatedValue(ComponentValue(values: [min(window, 1000)])) }
        }
        let drawn = paints(effect, hearing: moment.sound, at: moment.time, audio: audio)
        guard mode == .wave, let gain = filling(effect, drawn) else { return Picture(paints: drawn) }
        effect.changeControl(.waveGain) { $0.number = AnimatedValue(ComponentValue(values: [gain])) }
        return Picture(paints: paints(effect, hearing: moment.sound, at: moment.time, audio: audio))
    }

    /// The Gain with which a wave drawn as `paints` fills the frame, loud or
    /// quiet as the sound is: a tile is to tell the graphs apart by. Nil
    /// where it does already.
    private static func filling(_ effect: Effect, _ paints: [WaveformDrawing.Paint]) -> Double? {
        func number(_ kind: ControlKind) -> Double { effect.control(kind)?.values(at: .zero).first ?? 0 }
        let bounds = paints.reduce(CGRect.null) { $0.union($1.area.boundingBoxOfPath) }
        guard !bounds.isNull else { return nil }
        let middle = Double(frame.height) / 2, reach = max(middle - Double(bounds.minY), Double(bounds.maxY) - middle)
        let isRadial = effect.choice(.waveShape, as: WaveformShape.self) == .radial
        // What isn't the sound: the ring's radius, and half a line or dot.
        // An area has no line of its own.
        let mark: Double = switch effect.choice(.waveDraw, as: WaveformDraw.self) {
        case .dots: number(.dotSize)
        case .area: 0
        default: number(.strokeWidth)
        }
        let still = (isRadial ? number(.waveRadius) : 0) + mark / 2
        let share = (reach - still) / (middle - 4 - still)
        guard share > 0, !(0.7...1).contains(share) else { return nil }
        return (number(.waveGain) - 20 * log10(share)).clamped(between: -48, and: 30)
    }

    private static func paints(_ effect: Effect, hearing sound: WaveformSound, at time: Double, audio: WaveformAudio) -> [WaveformDrawing.Paint] {
        let center = CGPoint(x: frame.width / 2, y: frame.height / 2)
        guard let setup = WaveformSetup(effect, at: .zero, center: center) else { return [] }
        return WaveformDrawing.paints(WaveformStep(effectID: effect.id, setup: setup, time: time), sound: sound, frame: CGRect(origin: .zero, size: frame), audio: audio)
    }

    /// A new Waveform set up as `graph`, to fill a tile.
    private static func arranged(_ graph: WaveformGraph) -> Effect {
        var effect = Effect(kind: .waveform)
        effect.sizeShape(to: frame)
        graph.apply(to: &effect)
        // Every graph in one tone, its shading in how opaque it is.
        effect.changeControl(.fill) { $0.enabled = true; $0.number = AnimatedValue(ComponentValue(values: [1, 1, 1, 1])) }
        effect.changeControl(.stroke) { $0.number = AnimatedValue(ComponentValue(values: [1, 1, 1, 1])) }
        effect.changeControl(.strokeWidth) { $0.number = AnimatedValue(ComponentValue(values: [graph == .scope ? 2 : 4])) }
        effect.changeControl(.waveSamples) { $0.number = AnimatedValue(ComponentValue(values: [graph == .bars || graph == .rays ? 16 : 48])) }
        effect.changeControl(.waveWindow) { control in
            if graph != .spectrogram { control.number = AnimatedValue(ComponentValue(values: [graph == .scope ? 20 : 30])) }
        }
        effect.changeControl(.dotSize) { $0.number = AnimatedValue(ComponentValue(values: [8])) }
        let round: Set<WaveformGraph> = [.ring, .rays, .particles]
        effect.changeControl(.waveHeight) { control in
            let height = graph == .meter || graph == .spectrogram ? 70.0 : round.contains(graph) ? 14 : 70
            control.number = AnimatedValue(ComponentValue(values: [height]))
        }
        if graph == .meter { effect.changeControl(.waveGain) { $0.number = AnimatedValue(ComponentValue(values: [-4])) } }
        if graph == .spectrogram { effect.changeControl(.waveGain) { $0.number = AnimatedValue(ComponentValue(values: [12])) } }
        if graph == .spectrogram { effect.changeControl(.waveSamples) { $0.number = AnimatedValue(ComponentValue(values: [24])) } }
        if graph == .meter || graph == .spectrogram || graph == .bars {
            // Up from near the bottom.
            effect.changeControl(.waveStart) { $0.number = AnimatedValue(ComponentValue(values: [-60, 35])) }
            effect.changeControl(.waveEnd) { $0.number = AnimatedValue(ComponentValue(values: [60, 35])) }
        }
        if graph == .meter || graph == .spectrogram { effect.changeControl(.waveStereo) { $0.choice = WaveformStereo.split.rawValue } }
        if graph == .meter { effect.changeControl(.barWidth) { $0.number = AnimatedValue(ComponentValue(values: [30])) } }
        effect.changeControl(.waveRadius) { $0.number = AnimatedValue(ComponentValue(values: [24])) }
        return effect
    }

    private static func draw(_ graph: WaveformGraph) -> [(path: CGPath, alpha: Double)] {
        let asset = MediaClip(
            name: "Preview", kind: .audio, url: url, duration: CMTime(seconds: seconds, preferredTimescale: 600), frameRate: 0,
            colorSpace: .rec709, codecName: "PCM"
        )
        let clip = TimelineClip(
            source: .media(asset.id), startOffset: .zero, trimStart: .zero, trimEnd: CMTime(seconds: seconds, preferredTimescale: 600),
            streams: .audio
        )
        let sound = WaveformSound(sources: [WaveformSound.Source(url: url, clip: clip, asset: asset, layerVolume: nil)], fingerprint: 0x9e37_79b9)
        return paints(arranged(graph), hearing: sound, at: 3.1, audio: audio).map { paint in
            (paint.area, paint.color.count == 4 ? paint.color[3] : 1)
        }
    }
}
