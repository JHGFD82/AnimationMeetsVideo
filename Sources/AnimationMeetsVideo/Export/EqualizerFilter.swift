import AudioToolbox
import CoreMedia
import Foundation

/// The EQ sound effect run on a tap's buffers (see docs/equalizer.md):
/// each band that is on as one or more biquad sections, from the same
/// coefficients the graph draws (`Equalizer`), so what is shown is what
/// is heard.
///
/// The settings are read at a buffer's start and end; when they differ
/// (a keyframed sweep, a drag) the coefficients glide between them every
/// `blockSize` frames instead of jumping once per buffer, which would
/// click.
///
/// Everything a buffer uses is made with the filter, at its largest, so
/// a buffer allocates nothing (F129, code-review-notes.md): the settings,
/// the sections and their state live in storage of its own, and the
/// controls are read through an `EqualizerPlan` made off the audio thread.
/// Its loops are `while` loops: unspecialized, as in a debug build, the
/// standard library's iterators allocate, and the test of it runs on one.
///
/// Only the tap's own thread touches it after it is made.
final class EqualizerFilter: SoundEffectProcessor {
    let effectID: UUID

    private let sampleRate: Double
    private let channelCount: Int
    private let interleaved: Bool
    private let maxFrames: Int

    /// Settings in storage of the filter's own, room for every band.
    private struct Held {
        let bands: UnsafeMutablePointer<Equalizer.BandSetting>
        var count = 0
        var output = 0.0

        init() {
            bands = .allocate(capacity: EqualizerPlan.maximumBands)
        }

        func free() { bands.deallocate() }

        /// Whether it passes sound unchanged, as `Equalizer.Settings.isFlat`.
        var isFlat: Bool {
            guard output == 0 else { return false }
            var index = 0
            while index < count {
                if !bands[index].band.hasGain || bands[index].gain != 0 { return false }
                index += 1
            }
            return true
        }

        func same(as other: Held) -> Bool {
            guard count == other.count, output == other.output else { return false }
            var index = 0
            while index < count {
                if bands[index] != other.bands[index] { return false }
                index += 1
            }
            return true
        }

        mutating func copy(_ other: Held) {
            bands.update(from: other.bands, count: other.count)
            count = other.count
            output = other.output
        }

        /// `from` glided toward `to` by `fraction`, as
        /// `Equalizer.Settings.interpolated(to:fraction:)`.
        mutating func glide(_ from: Held, _ to: Held, fraction: Double) {
            guard fraction > 0 else { return copy(from) }
            guard fraction < 1, from.count == to.count else { return copy(to) }
            var index = 0
            while index < from.count {
                if from.bands[index].band != to.bands[index].band || from.bands[index].slope != to.bands[index].slope { return copy(to) }
                index += 1
            }
            func geometric(_ a: Double, _ b: Double) -> Double { a * pow(b / a, fraction) }
            func linear(_ a: Double, _ b: Double) -> Double { a + (b - a) * fraction }
            index = 0
            while index < from.count {
                let a = from.bands[index], b = to.bands[index]
                bands[index] = Equalizer.BandSetting(
                    band: a.band, frequency: geometric(a.frequency, b.frequency),
                    gain: linear(a.gain, b.gain), q: geometric(a.q, b.q), slope: a.slope
                )
                index += 1
            }
            count = from.count
            output = linear(from.output, to.output)
        }
    }

    private var from = Held()
    private var to = Held()
    /// The settings of one block while gliding.
    private var gliding = Held()
    /// The settings `sections` were made from, if any.
    private var madeFrom = Held()
    private var made = false

    /// The most sections the bands can make.
    private static let maximumSections = EqualizerPlan.maximumBands * Equalizer.mostSectionsPerBand
    private let sections = UnsafeMutablePointer<Biquad>.allocate(capacity: maximumSections)
    private var sectionCount = 0
    private var outputGain = 1.0
    /// Each section's two state values, per channel: channel `c`'s start
    /// at `c * maximumSections * 2`, then `section * 2 + k`.
    private let state: UnsafeMutablePointer<Double>
    /// The channels of the buffer being filtered, as (samples, stride).
    private let channels: UnsafeMutablePointer<(UnsafeMutablePointer<Float>, Int)>
    /// The source time the current buffer plays from and to, in seconds,
    /// for the graph's spectrum.
    private var span = (start: 0.0, end: 0.0)
    /// The buffer summed to mono before and after the EQ, while a graph
    /// shows its spectrum.
    private let pre: UnsafeMutablePointer<Float>
    private let post: UnsafeMutablePointer<Float>

    /// How often the coefficients move while settings change, in frames.
    static let blockSize = 32

    /// A filter for buffers of up to `maxFrames` 32-bit float samples in
    /// `format`. Nil for any other format.
    init?(effectID: UUID, format: AudioStreamBasicDescription, maxFrames: Int) {
        guard format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32, format.mChannelsPerFrame > 0, format.mSampleRate > 0
        else { return nil }
        self.effectID = effectID
        sampleRate = format.mSampleRate
        channelCount = Int(format.mChannelsPerFrame)
        interleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        self.maxFrames = max(maxFrames, 0)
        let stateCount = channelCount * Self.maximumSections * 2
        state = .allocate(capacity: stateCount)
        state.initialize(repeating: 0, count: stateCount)
        channels = .allocate(capacity: channelCount)
        pre = .allocate(capacity: max(self.maxFrames, 1))
        post = .allocate(capacity: max(self.maxFrames, 1))
        // Made here, not on the audio thread the first time it is read.
        _ = EqualizerSpectrum.shared
    }

    deinit {
        for held in [from, to, gliding, madeFrom] { held.free() }
        sections.deallocate()
        state.deallocate()
        channels.deallocate()
        pre.deallocate()
        post.deallocate()
    }

    func apply(_ plan: SoundEffectPlan, from start: CMTime, to end: CMTime) {
        guard case .equalizer(let plan) = plan else { return }
        (from.count, from.output) = plan.settings(at: start, into: from.bands)
        if end == start {
            to.copy(from)
        } else {
            (to.count, to.output) = plan.settings(at: end, into: to.bands)
        }
        span = (start.seconds, end.seconds)
    }

    func reset() {
        state.update(repeating: 0, count: channelCount * Self.maximumSections * 2)
    }

    func process(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        guard frames > 0 else { return }
        let recording = frames <= maxFrames && EqualizerSpectrum.shared.isWatched(effectID)
        // Nothing to filter while flat throughout; the state is kept, so
        // turning a band back on picks up cleanly.
        let flat = from.isFlat && to.isFlat
        if flat, !recording { return }
        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        var count = 0
        if interleaved {
            if buffers.count > 0, let data = buffers[0].mData?.assumingMemoryBound(to: Float.self) {
                while count < channelCount {
                    channels[count] = (data + count, channelCount)
                    count += 1
                }
            }
        } else {
            var index = 0
            while index < min(buffers.count, channelCount) {
                if let data = buffers[index].mData?.assumingMemoryBound(to: Float.self) {
                    channels[count] = (data, 1)
                    count += 1
                }
                index += 1
            }
        }
        guard count > 0 else { return }
        if recording { mix(count, frames: frames, into: pre) }
        defer {
            if recording {
                if flat {
                    post.update(from: pre, count: frames)
                } else {
                    mix(count, frames: frames, into: post)
                }
                EqualizerSpectrum.shared.record(
                    effectID, pre: pre, post: post, frames: frames, start: span.start, end: span.end, sampleRate: sampleRate
                )
            }
        }
        if flat { return }

        let glides = !from.same(as: to)
        var start = 0
        while start < frames {
            let length = glides ? min(Self.blockSize, frames - start) : frames - start
            if glides {
                gliding.glide(from, to, fraction: Double(start) / Double(frames))
                if !made || !gliding.same(as: madeFrom) { make(gliding) }
            } else if !made || !to.same(as: madeFrom) {
                make(to)
            }
            var channel = 0
            while channel < count {
                run(channels[channel], from: start, count: length, state: state + channel * Self.maximumSections * 2)
                channel += 1
            }
            start += length
        }
        // Tiny leftovers in the state would slow the filters down once the
        // sound stops (denormals) and are inaudible.
        var index = 0
        while index < channelCount * Self.maximumSections * 2 {
            if abs(state[index]) < 1e-20 { state[index] = 0 }
            index += 1
        }
    }

    /// The first `count` channels' average, frame by frame, into `mono`.
    private func mix(_ count: Int, frames: Int, into mono: UnsafeMutablePointer<Float>) {
        let share = 1 / Float(count)
        var frame = 0
        while frame < frames {
            var sum: Float = 0
            var channel = 0
            while channel < count {
                let (data, stride) = channels[channel]
                sum += data[frame * stride]
                channel += 1
            }
            mono[frame] = sum * share
            frame += 1
        }
    }

    /// Rebuilds the sections for `settings`, keeping each one's state
    /// where the same sections stay.
    private func make(_ settings: Held) {
        var made = 0
        var index = 0
        while index < settings.count {
            Equalizer.forEachSection(for: settings.bands[index], sampleRate: sampleRate) { section in
                guard made < Self.maximumSections else { return }
                sections[made] = section
                made += 1
            }
            index += 1
        }
        outputGain = pow(10, settings.output / 20)
        if made != sectionCount {
            // Bands switched on or off: the sections no longer line up, so
            // they start from silence.
            reset()
            sectionCount = made
        }
        madeFrom.copy(settings)
        self.made = true
    }

    /// Filters `count` frames of one channel in place, through every
    /// section (transposed direct form II, in doubles), then the output
    /// gain. `z` is the channel's state.
    private func run(_ channel: (UnsafeMutablePointer<Float>, Int), from start: Int, count: Int, state z: UnsafeMutablePointer<Double>) {
        let (data, stride) = channel
        let gain = outputGain
        let sections = sections, sectionCount = sectionCount
        var frame = start
        while frame < start + count {
            var sample = Double(data[frame * stride])
            var index = 0
            while index < sectionCount {
                let s = sections[index]
                let k = index * 2
                let output = s.b0 * sample + z[k]
                z[k] = s.b1 * sample - s.a1 * output + z[k + 1]
                z[k + 1] = s.b2 * sample - s.a2 * output
                sample = output
                index += 1
            }
            data[frame * stride] = Float(sample * gain)
            frame += 1
        }
    }
}
