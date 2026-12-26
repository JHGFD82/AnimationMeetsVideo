import AudioToolbox
import CoreMedia
import Foundation

/// One number of a keyframed value, laid out to be read on the audio
/// thread: plain keys in one array, read by a search that allocates
/// nothing and takes no lock. `AnimatedValue.value(at:)` is generic, and
/// unspecialized it allocates; this gives the same number for the one
/// component it was made for (F129, code-review-notes.md).
///
/// Made off the audio thread, when the mix's curves are set
/// (`MixCurves.Compiled`), and only read after.
struct ScalarCurve: Sendable {
    struct Key: Sendable {
        var time: CMTime
        /// Nil where the keyframe has no such component: what it blends
        /// into is then `fallback`, as a component missing from a blend of
        /// `ComponentValue`s is.
        var value: Double?
        var easeIn: KeyframeEase?
        var easeOut: KeyframeEase?
        var hold: Bool
    }

    /// The value when there are no keys; nil when it has no such
    /// component.
    let constant: Double?
    /// Sorted by time, without duplicates, as `AnimatedValue`'s keyframes.
    let keys: [Key]
    /// What a missing component reads as.
    let fallback: Double

    /// Component `index` of `animated`, `fallback` where it has none.
    init(_ animated: AnimatedValue<ComponentValue>, component index: Int, fallback: Double) {
        func component(_ value: ComponentValue) -> Double? {
            value.values.indices.contains(index) ? value.values[index] : nil
        }
        constant = component(animated.value)
        keys = animated.keyframes.map {
            Key(time: $0.time, value: component($0.value), easeIn: $0.easeIn, easeOut: $0.easeOut, hold: $0.hold)
        }
        self.fallback = fallback
    }

    init(_ animated: AnimatedValue<Double>) {
        constant = animated.value
        keys = animated.keyframes.map { Key(time: $0.time, value: $0.value, easeIn: $0.easeIn, easeOut: $0.easeOut, hold: $0.hold) }
        fallback = 0
    }

    /// A value that never changes.
    init(constant: Double) {
        self.constant = constant
        keys = []
        fallback = constant
    }

    /// The value at `time`, as `AnimatedValue.value(at:)` reads it.
    func value(at time: CMTime) -> Double {
        // `first` and `last` aren't used: unspecialized, as in a debug
        // build, the standard library's allocate.
        keys.withUnsafeBufferPointer { keys in
            guard keys.count > 0 else { return constant ?? fallback }
            let first = keys[0], last = keys[keys.count - 1]
            if time <= first.time { return first.value ?? fallback }
            if time >= last.time { return last.value ?? fallback }
            // The first key at or after `time`: past the first, and the
            // last is.
            var low = 0, count = keys.count
            while count > 0 {
                let half = count / 2
                if keys[low + half].time < time {
                    low += half + 1
                    count -= half + 1
                } else {
                    count = half
                }
            }
            let before = keys[low - 1], after = keys[low]
            if before.hold, time < after.time { return before.value ?? fallback }
            let span = CMTimeSubtract(after.time, before.time).seconds
            guard span > 0 else { return after.value ?? fallback }
            guard let from = before.value, let to = after.value else { return fallback }
            let fraction = CMTimeSubtract(time, before.time).seconds / span
            let progress = KeyframeEase.progress(fraction, leaving: before.easeOut, arriving: after.easeIn)
            return Double.interpolate(from, to, fraction: progress)
        }
    }
}

/// What a sound effect's controls set as it plays, worked out from the
/// effect off the audio thread, so a buffer only reads curves (F129):
/// for the EQ its bands, for an Audio Unit its parameters, for Vocal
/// Removal how much of the voice it takes out.
enum SoundEffectPlan: Sendable {
    case equalizer(EqualizerPlan)
    case unit([UnitParameter])
    case vocalRemoval(VocalRemovalPlan)
    /// A picture effect, which sets nothing on sound.
    case none

    init(_ effect: Effect) {
        if effect.kind == .equalizer {
            self = .equalizer(EqualizerPlan(effect))
        } else if effect.kind == .vocalRemoval {
            self = .vocalRemoval(VocalRemovalPlan(effect))
        } else if let parameters = AudioEffectUnit.parameters(of: effect) {
            self = .unit(parameters)
        } else {
            self = .none
        }
    }
}

/// One Audio Unit parameter and the control that sets it.
struct UnitParameter: Sendable {
    let id: AudioUnitParameterID
    let curve: ScalarCurve
    let clamp: ControlClamp
    /// What the control's value is divided by for the unit (milliseconds
    /// to seconds).
    let divisor: Float

    /// The parameter's value at `time`, in the clip's source time.
    func value(at time: CMTime) -> Float {
        Float(clamp(curve.value(at: time))) / divisor
    }
}

/// How much of the voice Vocal Removal takes out, as a curve.
struct VocalRemovalPlan: Sendable {
    private let curve: ScalarCurve
    private let clamp = ControlClamp(.vocalRemovalAmount)

    /// A control that is off or deleted counts as at its default. An
    /// effect switched off, which the viewer still runs, takes nothing out.
    init(_ effect: Effect) {
        guard effect.enabled else {
            curve = ScalarCurve(constant: 0)
            return
        }
        let fallback = ControlKind.vocalRemovalAmount.defaultValues[0]
        curve = effect.control(.vocalRemovalAmount).flatMap { $0.enabled ? $0 : nil }
            .map { ScalarCurve($0.number, component: 0, fallback: fallback) } ?? ScalarCurve(constant: fallback)
    }

    /// The share at `time`, 0...1.
    func value(at time: CMTime) -> Float {
        Float(clamp(curve.value(at: time)) / 100)
    }
}

/// The EQ's controls as curves, giving `Equalizer.Settings` at a time
/// without allocating.
struct EqualizerPlan: Sendable {
    struct Band: Sendable {
        let band: EqualizerBand
        let slope: EqualizerSlope
        let frequency: ScalarCurve
        let gain: ScalarCurve?
        let q: ScalarCurve
    }

    /// The bands switched on, in the order of `EqualizerBand`.
    let bands: [Band]
    /// The output gain's curve, nil when switched off.
    let output: ScalarCurve?
    /// Looked up here rather than in a static, which would be made on the
    /// audio thread the first time it is read.
    private let outputClamp = ControlClamp(.eqOutput)

    /// The most bands an EQ can have on.
    static let maximumBands = EqualizerBand.allCases.count

    init(_ effect: Effect) {
        var bands: [Band] = []
        var output: ScalarCurve?
        for control in effect.controls where control.enabled {
            if control.kind == .eqOutput {
                output = ScalarCurve(control.number, component: 0, fallback: 0)
                continue
            }
            guard let band = EqualizerBand(controlKind: control.kind) else { continue }
            func curve(_ index: Int) -> ScalarCurve {
                ScalarCurve(control.number, component: index, fallback: band.defaultValues[index])
            }
            var slope = EqualizerSlope.db12
            if let slopeKind = band.slopeKind, let control = effect.control(slopeKind), control.enabled {
                slope = control.choice.flatMap(EqualizerSlope.init(rawValue:)) ?? .db12
            }
            bands.append(Band(
                band: band, slope: slope, frequency: curve(EqualizerBand.frequencyIndex), gain: band.gainIndex.map(curve),
                q: curve(band.qIndex)
            ))
        }
        self.bands = bands.sorted { $0.band.rawValue < $1.band.rawValue }
        self.output = output
    }

    /// The settings at `time`, written into `into`, which has room for
    /// `maximumBands`: how many bands it holds, and the output gain.
    func settings(at time: CMTime, into: UnsafeMutablePointer<Equalizer.BandSetting>) -> (count: Int, output: Double) {
        var count = 0
        bands.withUnsafeBufferPointer { bands in
            // A `while`, not `for … in`, here and on the rest of the audio
            // thread: unspecialized, as in a debug build, the standard
            // library's iterators allocate, and the test runs on one.
            while count < bands.count {
                let plan = bands[count]
                let band = plan.band
                func value(_ curve: ScalarCurve, _ index: Int) -> Double {
                    let range = band.range(ofComponent: index)
                    return curve.value(at: time).clamped(between: range.lowerBound, and: range.upperBound)
                }
                into[count] = Equalizer.BandSetting(
                    band: band, frequency: value(plan.frequency, EqualizerBand.frequencyIndex),
                    gain: plan.gain.map { value($0, 1) } ?? 0, q: value(plan.q, band.qIndex), slope: plan.slope
                )
                count += 1
            }
        }
        return (count, output.map { outputClamp($0.value(at: time)) } ?? 0)
    }

    /// The settings at `time`, as the graph and the tests read them.
    func settings(at time: CMTime) -> Equalizer.Settings {
        let storage = UnsafeMutablePointer<Equalizer.BandSetting>.allocate(capacity: Self.maximumBands)
        defer { storage.deallocate() }
        let (count, output) = settings(at: time, into: storage)
        return Equalizer.Settings(bands: Array(UnsafeBufferPointer(start: storage, count: count)), output: output)
    }
}
