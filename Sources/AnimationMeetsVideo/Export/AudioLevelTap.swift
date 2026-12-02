import AVFoundation
import CoreMedia
import Foundation
import MediaToolbox
import os
import Synchronization

/// One volume and pan a composition audio track plays through: a clip's
/// own (which count in the clip's source time) or a Sound or Music layer's
/// (which count in its timeline's time), then those of the clips and
/// layers of the timelines it is nested in.
struct MixStage: Equatable, Sendable {
    /// The ID of the clip or the layer.
    let id: UUID
    /// Root time minus the time the stage's keyframes count in, when they
    /// count at the root's pace.
    let shift: CMTime
    /// How much faster the keyframes' time passes than the root's: a retimed
    /// clip's volume counts in its source time, which plays at its speed.
    var rate: Double = 1
    /// Set for a stage that is a fade under a transition rather than the
    /// clip's or layer's own volume and pan.
    var fade: AudioFade?
    /// Set for a clip whose speed changes, in place of `shift` and `rate`:
    /// where in its source the clip is at each root time, as its sound is
    /// placed. One rate would hear its keyframes where the speed it starts
    /// at would put them.
    var timeMap: MixTimeMap?

    /// The stage's own time at root time `time`.
    func local(_ time: CMTime) -> CMTime {
        if let timeMap { return timeMap.local(time) }
        let local = CMTimeSubtract(time, shift)
        return rate == 1 ? local : CMTimeMultiplyByFloat64(local, multiplier: rate)
    }
}

/// Where a clip whose speed changes is in its source at root time, as its
/// sound plays: in pieces, each a straight line from source time to root
/// time (`CompositionExporter.retimedEdges`), so the volume is read at the
/// moment of the source being heard. Kept as the pieces' edges, so an audio
/// tap finds a time by binary search, with nothing allocated or locked on
/// the render thread. Before the first edge and past the last, the end
/// pieces carry on.
struct MixTimeMap: Equatable, Sendable {
    /// Root seconds at each edge, ascending; at least two.
    let root: [Double]
    /// Source seconds at each edge.
    let source: [Double]

    init?(root: [Double], source: [Double]) {
        guard root.count >= 2, root.count == source.count else { return nil }
        self.root = root
        self.source = source
    }

    func local(_ time: CMTime) -> CMTime {
        CMTime(seconds: local(seconds: time.seconds), preferredTimescale: 240_000)
    }

    func local(seconds time: Double) -> Double {
        // The last edge at or before `time`, held to a piece that exists.
        var low = 0, high = root.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if root[middle] <= time { low = middle } else { high = middle - 1 }
        }
        let index = min(low, root.count - 2)
        let span = root[index + 1] - root[index]
        guard span > 0 else { return source[index] }
        return source[index] + (time - root[index]) * (source[index + 1] - source[index]) / span
    }
}

/// Every clip's and layer's volume and pan curves, and every clip's sound
/// effects, shared between the editor and the audio taps playing it. The
/// editor swaps in new ones as they are edited; the taps read whichever set
/// is current as each buffer plays, so a change is heard at once without
/// rebuilding the player.
final class MixCurves: @unchecked Sendable {
    /// Curves by clip or layer ID. Only those that aren't at their default
    /// throughout (0 dB, centered) are kept.
    struct Curves: Equatable, Sendable {
        var volume: [UUID: AnimatedValue<Double>] = [:]
        var pan: [UUID: AnimatedValue<Double>] = [:]
        /// The enabled sound effects of each clip that has any, in order.
        var effects: [UUID: [Effect]] = [:]
    }

    /// The curves read as the audio thread reads them, made with each set
    /// of curves, off the audio thread: each volume and pan as a
    /// `ScalarCurve`, each sound effect as its plan (F129,
    /// code-review-notes.md). Read through one lock a buffer.
    final class Compiled: Sendable {
        let volume: [UUID: ScalarCurve]
        let pan: [UUID: ScalarCurve]
        /// By effect ID.
        let effects: [UUID: SoundEffectPlan]

        init(_ curves: Curves) {
            volume = curves.volume.mapValues(ScalarCurve.init)
            pan = curves.pan.mapValues(ScalarCurve.init)
            var effects: [UUID: SoundEffectPlan] = [:]
            for list in curves.effects.values {
                for effect in list { effects[effect.id] = SoundEffectPlan(effect) }
            }
            self.effects = effects
        }

        /// The left and right gains of `stage` at root time `seconds`: its
        /// volume, and its pan if `panned`.
        func gains(of stage: MixStage, at seconds: Double, panned: Bool = true) -> SIMD2<Float> {
            if let fade = stage.fade { return SIMD2(repeating: fade.gain(at: seconds)) }
            let volume = self.volume[stage.id], pan = panned ? self.pan[stage.id] : nil
            guard volume != nil || pan != nil else { return SIMD2(1, 1) }
            let local = stage.local(CMTime(seconds: seconds, preferredTimescale: 96_000))
            var gains = SIMD2<Float>(1, 1)
            if let volume { gains *= AudioLevel.gain(decibels: volume.value(at: local)) }
            if let pan { gains *= AudioPan.gains(pan.value(at: local)) }
            return gains
        }
    }

    private struct State: Sendable {
        var curves: Curves
        var compiled: Compiled
    }

    private let state: OSAllocatedUnfairLock<State>

    init(_ curves: Curves = Curves()) {
        state = OSAllocatedUnfairLock(initialState: State(curves: curves, compiled: Compiled(curves)))
    }

    convenience init(volume: [UUID: AnimatedValue<Double>], pan: [UUID: AnimatedValue<Double>] = [:]) {
        self.init(Curves(volume: volume, pan: pan))
    }

    var current: Curves { state.withLock { $0.curves } }

    /// The current curves as the audio thread reads them.
    var compiled: Compiled { state.withLock { $0.compiled } }

    /// The curves of every clip and Sound or Music layer of `project`.
    static func of(_ project: EditingProject) -> Curves {
        var curves = Curves()
        let flat = AnimatedValue(0.0)
        for timeline in project.timelines {
            for layer in timeline.layers {
                if layer.kind.isAudio {
                    if layer.volume != flat { curves.volume[layer.id] = layer.volume }
                    if layer.pan != flat { curves.pan[layer.id] = layer.pan }
                    let effects = layer.audioEffects.filter(\.enabled)
                    if !effects.isEmpty { curves.effects[layer.id] = effects }
                }
                for clip in layer.clips {
                    if clip.volume != flat { curves.volume[clip.id] = clip.volume }
                    if clip.pan != flat { curves.pan[clip.id] = clip.pan }
                    let effects = clip.audioEffects.filter(\.enabled)
                    if !effects.isEmpty { curves.effects[clip.id] = effects }
                }
            }
        }
        return curves
    }

    func replace(with new: Curves) {
        // Made before the lock, on the editor's thread.
        let compiled = Compiled(new)
        let old = state.withLock { state in
            let old = state
            state = State(curves: new, compiled: compiled)
            return old
        }
        // Let go of outside the lock.
        _ = old
    }

    /// The gain of a track playing through `stages` at root time `seconds`,
    /// from their volumes alone.
    func gain(through stages: [MixStage], at seconds: Double) -> Float {
        gains(through: stages, at: seconds, panned: false).x
    }

    /// The left and right gains of a track playing through `stages` at root
    /// time `seconds`: their volumes, and their pans one after another.
    func gains(through stages: [MixStage], at seconds: Double) -> SIMD2<Float> {
        gains(through: stages, at: seconds, panned: true)
    }

    private func gains(through stages: [MixStage], at seconds: Double, panned: Bool) -> SIMD2<Float> {
        guard !stages.isEmpty else { return SIMD2(1, 1) }
        let compiled = compiled
        var gains = SIMD2<Float>(1, 1)
        for stage in stages { gains *= compiled.gains(of: stage, at: seconds, panned: panned) }
        return gains
    }
}

/// Applies sound effects, volumes and pans to one composition audio track
/// as it plays or exports, and reports what it lets through to a
/// `MixLevelMeter`.
enum AudioLevelTap {
    /// An audio mix with a tap on each of `tracks`, each telling `faults`,
    /// when given, of a buffer it couldn't mix.
    static func audioMix(
        for tracks: [ComposedAudioTrack],
        curves: MixCurves,
        meter: MixLevelMeter?,
        faults: AudioMixFaults? = nil
    ) -> AVAudioMix {
        let mix = AVMutableAudioMix()
        mix.inputParameters = tracks.enumerated().compactMap { index, entry in
            let parameters = AVMutableAudioMixInputParameters(track: entry.track)
            // How retimed sound is played: at the new speed at its own pitch
            // (spectral), or like tape (varispeed).
            if let pitch = entry.pitch { parameters.audioTimePitchAlgorithm = pitch }
            // Which effects the track plays through is fixed when the mix
            // is made (a change to it changes `CompositionKey`, which makes
            // a new one); their settings are read as it plays.
            let context = TapContext(
                stages: entry.stages, effects: effects(of: entry, in: curves), latency: entry.latency, curves: curves, meter: meter, meterIndex: index,
                soundEnd: entry.soundEnd,
                faults: faults, reach: faults.map { faults in
                    let sound = soundRange(of: entry.track, endingAt: entry.soundEnd)
                    return faults.reach(start: sound.start, end: sound.end, retimed: entry.pitch != nil, stretches: sound.stretches)
                }
            )
            guard let tap = makeTap(context) else { return nil }
            parameters.audioTapProcessor = tap
            return parameters
        }
        return mix
    }

    /// The sound effects `entry` plays through, innermost stage first, each
    /// with the index of the stage it belongs to.
    private static func effects(of entry: ComposedAudioTrack, in curves: MixCurves) -> [(stage: Int, id: UUID, kind: EffectKind)] {
        let current = curves.current
        return entry.stages.enumerated().flatMap { stage, entry in
            entry.fade != nil ? [] : (current.effects[entry.id] ?? []).map { (stage: stage, id: $0.id, kind: $0.kind) }
        }
    }

    /// One composition audio track mixed by the same code its tap runs,
    /// handed its sound by the caller rather than by MediaToolbox: for a
    /// mix read without taps (`TapFreeMix`, F131's prototype). Not for the
    /// audio thread: its first buffer makes the effects.
    final class Offline {
        private let context: TapContext
        private var epoch: Epoch?
        /// The most frames one call may hand it.
        let maxFrames: Int

        init(_ entry: ComposedAudioTrack, curves: MixCurves, maxFrames: Int) {
            context = TapContext(
                stages: entry.stages, effects: AudioLevelTap.effects(of: entry, in: curves), latency: entry.latency,
                curves: curves, meter: nil, meterIndex: 0, soundEnd: entry.soundEnd, faults: nil, reach: nil
            )
            self.maxFrames = maxFrames
        }

        /// Mixes `frames` frames of `bufferList`, in `format`, in place,
        /// as its tap would a buffer starting at `start` in the composition.
        func process(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frames: Int, format: AudioStreamBasicDescription, start: CMTime) {
            precondition(frames <= maxFrames, "\(frames) frames, past \(maxFrames)")
            if epoch == nil { epoch = context.epoch(format: format, maxFrames: maxFrames) }
            guard let epoch else { return }
            context.process(bufferList, frames: frames, start: start, in: epoch)
        }
    }

    /// Where `track`'s sound starts and ends, in the composition's
    /// seconds: from its first segment that isn't empty to the end of its
    /// last, up to `soundEnd` where what follows drains its time-pitch
    /// stage (`RetimedSoundFlush`) and isn't its sound, and those of them
    /// that play at another speed. Nothing if it has none.
    private static func soundRange(
        of track: AVAssetTrack, endingAt soundEnd: CMTime?
    ) -> (start: Double, end: Double, stretches: [AudioMixFaults.Reach.Stretch]) {
        let all = (track as? AVCompositionTrack)?.segments ?? []
        let segments = all.filter { segment in
            guard !segment.isEmpty else { return false }
            guard let soundEnd else { return true }
            return CMTimeCompare(segment.timeMapping.target.start, soundEnd) < 0
        }
        guard let first = segments.first, let last = segments.last else { return (0, 0, []) }
        let stretches = segments.compactMap { segment -> AudioMixFaults.Reach.Stretch? in
            let mapping = segment.timeMapping
            guard CMTimeCompare(mapping.source.duration, mapping.target.duration) != 0, mapping.target.duration > .zero else { return nil }
            return .init(
                start: mapping.target.start.seconds, end: CMTimeRangeGetEnd(mapping.target).seconds,
                rate: mapping.source.duration.seconds / mapping.target.duration.seconds
            )
        }
        return (first.timeMapping.target.start.seconds, CMTimeRangeGetEnd(last.timeMapping.target).seconds, stretches)
    }

    private static func makeTap(_ context: TapContext) -> MTAudioProcessingTap? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: UnsafeMutableRawPointer(Unmanaged.passRetained(context).toOpaque()),
            init: { _, clientInfo, storage in storage.pointee = clientInfo },
            // The context is retained once above for the tap's life,
            // borrowed by each callback, and released here alone, unless
            // a callback is still under way, when it is leaked. That covers
            // a callback that has registered with the lifecycle, not one
            // between reading the tap's storage and registering: the
            // context's own count can't guard its own entry. What does is
            // MediaToolbox's: every callback reaches the context through
            // the tap object it is passed (`MTAudioProcessingTapGetStorage`),
            // so a `finalize` racing a callback's start would be the
            // framework destroying a tap it is still calling. Assumed, not
            // proven; every `finalize` seen has come with no callback under
            // way, held runs included (F131, code-review-notes.md).
            finalize: { tap in
                let context = Unmanaged<TapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap))
                if context._withUnsafeGuaranteedRef({ $0.lifecycle.finalize() }) { context.release() }
            },
            prepare: { tap, maxFrames, format in
                Unmanaged<TapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap))._withUnsafeGuaranteedRef { context in
                    context.sampleRate.store(format.pointee.mSampleRate.bitPattern, ordering: .relaxed)
                    context.lifecycle.prepare { context.epoch(format: format.pointee, maxFrames: Int(maxFrames)) }
                }
            },
            unprepare: { tap in
                Unmanaged<TapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap))._withUnsafeGuaranteedRef { $0.lifecycle.unprepare() }
            },
            // Borrowed, not retained, so no release of the context runs on
            // the audio thread.
            process: { tap, frameCount, _, bufferList, frameCountOut, flagsOut in
                Unmanaged<TapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap))._withUnsafeGuaranteedRef { context in
                    context.lifecycle.process { epoch in
                        AudioTapFaults.mixing(true)
                        defer { AudioTapFaults.mixing(false) }
                        let entered = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
                        // Every call, those that fail or are silenced too:
                        // a held one is what AudioToolbox gives up on (F131).
                        defer {
                            let rate = epoch?.format.mSampleRate ?? Double(bitPattern: context.sampleRate.load(ordering: .relaxed))
                            context.lifecycle.budgeted(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &- entered, frames: Int(frameCount), sampleRate: rate)
                        }
                        AudioTapFaults.hold(at: .beforeSourceAudio)
                        var timeRange = CMTimeRange()
                        let asked = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
                        AudioTapFaults.mixing(false)
                        let status = MTAudioProcessingTapGetSourceAudio(tap, frameCount, bufferList, flagsOut, &timeRange, frameCountOut)
                        AudioTapFaults.mixing(true)
                        context.lifecycle.timedSourceAudio(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &- asked)
                        // Without the source audio, or an epoch to mix it
                        // with, the buffer is silenced: passed through, a
                        // muted clip would be heard at full level.
                        guard status == noErr else {
                            context.lifecycle.sourceAudioFailed()
                            AudioLevelTap.silence(bufferList)
                            return
                        }
                        context.reach?.reach(CMTimeRangeGetEnd(timeRange).seconds)
                        if let epoch { context.reach?.handed(Int(frameCountOut.pointee), at: epoch.format.mSampleRate) }
                        AudioTapFaults.hold(at: .afterSourceAudio)
                        guard let epoch = AudioTapFaults.dropsEpoch() ? nil : epoch else {
                            context.lifecycle.silenced()
                            AudioLevelTap.silence(bufferList)
                            return
                        }
                        context.process(bufferList, frames: Int(frameCountOut.pointee), start: timeRange.start, in: epoch)
                    }
                }
            }
        )
        var tap: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap)
        guard status == noErr, let tap else {
            Unmanaged<TapContext>.fromOpaque(callbacks.clientInfo!).release()
            return nil
        }
        context.lifecycle.didCreate()
        return tap
    }

    /// Zeroes every buffer of `bufferList`, as far as each says it holds.
    private static func silence(_ bufferList: UnsafeMutablePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        var index = 0
        while index < buffers.count {
            if let data = buffers[index].mData { memset(data, 0, Int(buffers[index].mDataByteSize)) }
            index += 1
        }
    }

    /// What one prepared stretch of a tap made, from its `prepare` to its
    /// `unprepare`, once the format is known. Only `process` changes it,
    /// one buffer at a time; `AudioTapLifecycle` frees it only once no
    /// `process` can still be using it.
    private final class Epoch {
        let format: AudioStreamBasicDescription
        /// The effects as filters or Audio Units.
        let units: [(stage: Int, unit: SoundEffectProcessor)]
        /// Where the next buffer starts if playing carries straight on, in
        /// seconds; anything further off is a jump, which resets the units.
        var expectedStart: Double?
        /// The left and right K-weighting filters for the meter's loudness,
        /// and room for each frame's weighted squares, when metered.
        var leftWeighting: KWeighting
        var rightWeighting: KWeighting
        let weighted: UnsafeMutablePointer<Float>?
        let weightedCapacity: Int
        /// Room for a buffer's channels, as (samples, stride): as many as
        /// the format has, so a buffer needn't allocate any (F129).
        let channels: UnsafeMutablePointer<(UnsafeMutablePointer<Float>, Int)>
        let channelCapacity: Int

        init(format: AudioStreamBasicDescription, units: [(stage: Int, unit: SoundEffectProcessor)], meteredFrames: Int) {
            self.format = format
            self.units = units
            leftWeighting = KWeighting(sampleRate: format.mSampleRate)
            rightWeighting = leftWeighting
            if meteredFrames > 0 {
                weighted = .allocate(capacity: meteredFrames)
                weightedCapacity = meteredFrames
            } else {
                weighted = nil
                weightedCapacity = 0
            }
            channelCapacity = Int(max(1, format.mChannelsPerFrame))
            channels = .allocate(capacity: channelCapacity)
        }

        deinit {
            weighted?.deallocate()
            channels.deallocate()
        }
    }

    /// What one tap knows: what it was made with, set before the tap
    /// exists and only read after, and its prepared epoch, which
    /// `lifecycle` hands from `prepare` to `process`.
    private final class TapContext: @unchecked Sendable {
        let lifecycle: AudioTapLifecycle<Epoch>
        /// How far the track was read, for an export to check.
        let reach: AudioMixFaults.Reach?
        let stages: [MixStage]
        /// The sound effects the track plays through, innermost stage
        /// first, each with the index of the stage it belongs to.
        let effects: [(stage: Int, id: UUID, kind: EffectKind)]
        /// How far ahead of when it is heard the track's sound reaches the
        /// tap, in seconds; its curves and the meter go by when it is heard.
        let latency: Double
        let curves: MixCurves
        let meter: MixLevelMeter?
        let meterIndex: Int
        /// Where the track's sound ends, when what follows is only there to
        /// drain its time-pitch stage (`ComposedAudioTrack.soundEnd`):
        /// nothing from there is let through to the track's effects. The
        /// stage rings on into the drain by an amount that depends on how
        /// the read slices the sound, so on how busy the Mac is (18 or
        /// 32 ms at twice the speed, F142), and where the drain is the
        /// clip's own file, it is heard; ended here, the export says the
        /// same thing every time.
        let soundEnd: CMTime?
        /// The sample rate `prepare` was last given, as the bits of a
        /// Double: what a `process` with no epoch is timed against.
        let sampleRate = Atomic<UInt64>(0)
        /// How far off a buffer's start may be and still carry straight on.
        /// A player stamps its buffers loosely, a few milliseconds either way
        /// of where the last one ended, though the sound runs on unbroken;
        /// resetting on that silenced voice isolation, which needs 76 ms of
        /// sound before it says anything. A seek, even by one frame, is
        /// further.
        static let jumpTolerance = 0.02

        init(
            stages: [MixStage], effects: [(stage: Int, id: UUID, kind: EffectKind)], latency: Double,
            curves: MixCurves, meter: MixLevelMeter?, meterIndex: Int, soundEnd: CMTime?,
            faults: AudioMixFaults?, reach: AudioMixFaults.Reach?
        ) {
            lifecycle = AudioTapLifecycle(faults: faults)
            self.soundEnd = soundEnd
            self.reach = reach
            self.stages = stages
            self.effects = effects
            self.latency = latency
            self.curves = curves
            self.meter = meter
            self.meterIndex = meterIndex
        }

        /// What `prepare` makes for `format`.
        func epoch(format: AudioStreamBasicDescription, maxFrames: Int) -> Epoch {
            // An effect whose unit can't be made, or a format the units
            // can't take, plays the sound without it.
            let units = effects.compactMap { effect in
                SoundEffects.processor(effectID: effect.id, kind: effect.kind, format: format, maxFrames: maxFrames).map { (effect.stage, $0) }
            }
            return Epoch(format: format, units: units, meteredFrames: meter != nil ? max(0, maxFrames) : 0)
        }

        /// Each frame's K-weighted squares summed over left and right, for
        /// the meter's loudness. A single channel plays on both sides, so
        /// it counts twice.
        private func weigh(_ channels: UnsafeBufferPointer<(UnsafeMutablePointer<Float>, Int)>, frames: Int, in epoch: Epoch) -> UnsafePointer<Float>? {
            guard let weighted = epoch.weighted, frames <= epoch.weightedCapacity else { return nil }
            let stereo = channels.count > 1
            var frame = 0
            while frame < frames {
                defer { frame += 1 }
                let left = epoch.leftWeighting(channels[0].0[frame * channels[0].1])
                if stereo {
                    let right = epoch.rightWeighting(channels[1].0[frame * channels[1].1])
                    weighted[frame] = left * left + right * right
                } else {
                    weighted[frame] = 2 * left * left
                }
            }
            return UnsafePointer(weighted)
        }

        /// Runs the buffer through the sound effects of stage `stage`, each
        /// set as its controls are over the buffer.
        private func applyEffects(
            ofStage stage: Int, _ bufferList: UnsafeMutablePointer<AudioBufferList>, frames: Int,
            heard: CMTime, compiled: MixCurves.Compiled, in epoch: Epoch
        ) {
            let owner = stages[stage]
            let end = CMTimeAdd(heard, CMTime(seconds: Double(frames) / epoch.format.mSampleRate, preferredTimescale: 96_000))
            epoch.units.withUnsafeBufferPointer { units in
                var index = 0
                while index < units.count {
                    defer { index += 1 }
                    let (unitStage, unit) = units[index]
                    // An effect switched off or deleted since the mix was
                    // made is left out until the player is rebuilt.
                    guard unitStage == stage, let plan = compiled.effects[unit.effectID] else { continue }
                    unit.apply(plan, from: owner.local(heard), to: owner.local(end))
                    unit.process(bufferList, frames: frames)
                }
            }
        }

        /// Multiplies the channels by gains ramping from `first` to `last`
        /// over the buffer. The first channel is left and the second right.
        /// A pan keeps the nearer side as it is, so the louder of the two
        /// gains is the volume (less any pans that pull opposite ways): what
        /// a single channel, which can't be panned, and any channels past
        /// the second get.
        private func applyGains(
            _ first: SIMD2<Float>, _ last: SIMD2<Float>, to channels: UnsafeBufferPointer<(UnsafeMutablePointer<Float>, Int)>, frames: Int
        ) {
            guard first != SIMD2(1, 1) || last != SIMD2(1, 1) else { return }
            let stereo = channels.count > 1
            var index = 0
            while index < channels.count {
                defer { index += 1 }
                let (data, stride) = channels[index]
                let (from, to): (Float, Float) = switch index {
                case 0 where stereo: (first.x, last.x)
                case 1: (first.y, last.y)
                default: (first.max(), last.max())
                }
                var gain = from
                let step = frames > 1 ? (to - from) / Float(frames - 1) : 0
                var frame = 0
                while frame < frames {
                    data[frame * stride] *= gain
                    gain += step
                    frame += 1
                }
            }
        }

        private func hasUnits(ofStage stage: Int, _ units: [(stage: Int, unit: SoundEffectProcessor)]) -> Bool {
            units.withUnsafeBufferPointer { units in
                var index = 0
                while index < units.count {
                    if units[index].stage == stage { return true }
                    index += 1
                }
                return false
            }
        }

        /// Mixes one buffer. Allocates nothing (F129, code-review-notes.md):
        /// what it needs is in `epoch`, made at `prepare`, and in the
        /// curves' compiled form, made off the audio thread. Its loops are
        /// `while` loops: unspecialized, as in a debug build, the standard
        /// library's iterators allocate, and the test of it
        /// (`AudioThreadAllocationTests`) runs on one.
        func process(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frames: Int, start: CMTime, in epoch: Epoch) {
            let format = epoch.format, units = epoch.units
            // Only float samples, which is what players and export sessions
            // hand taps; anything else passes through untouched.
            guard frames > 0, start.isNumeric, format.mFormatID == kAudioFormatLinearPCM,
                  format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32,
                  format.mSampleRate > 0
            else { return }
            // A jump in time (a seek, a loop) starts the effects and the
            // loudness filters afresh.
            if let expected = epoch.expectedStart, abs(start.seconds - expected) > Self.jumpTolerance {
                epoch.leftWeighting.reset()
                epoch.rightWeighting.reset()
                units.withUnsafeBufferPointer { units in
                    var index = 0
                    while index < units.count {
                        units[index].unit.reset()
                        index += 1
                    }
                }
            }
            // When the sound is heard, once its effects' delay puts it back.
            let heard = CMTimeAdd(start, CMTime(seconds: latency, preferredTimescale: 96_000))
            epoch.expectedStart = start.seconds + Double(frames) / format.mSampleRate
            let rate = format.mSampleRate
            let startSeconds = heard.seconds
            let endSeconds = startSeconds + Double(frames) / rate

            let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
            let interleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
            // The channels, as (samples, stride), in the epoch's room.
            var count = 0
            if interleaved {
                let stride = Int(max(1, format.mChannelsPerFrame))
                if buffers.count > 0, let data = buffers[0].mData?.assumingMemoryBound(to: Float.self) {
                    while count < min(stride, epoch.channelCapacity) {
                        epoch.channels[count] = (data + count, stride)
                        count += 1
                    }
                }
            } else {
                var index = 0
                while index < buffers.count, count < epoch.channelCapacity {
                    if let data = buffers[index].mData?.assumingMemoryBound(to: Float.self) {
                        epoch.channels[count] = (data, 1)
                        count += 1
                    }
                    index += 1
                }
            }
            guard count > 0 else { return }
            let channels = UnsafeBufferPointer(start: epoch.channels, count: count)
            // Past the end of the sound, only the time-pitch stage ringing
            // into its drain, or the drain itself: silenced from the first
            // frame at or after it.
            if let soundEnd {
                let into = CMTimeSubtract(soundEnd, start).seconds * rate
                let from = max(0, Int((into - 1e-6).rounded(.up)))
                var channel = 0
                while from < frames, channel < channels.count {
                    let (data, stride) = channels[channel]
                    var frame = from
                    while frame < frames {
                        data[frame * stride] = 0
                        frame += 1
                    }
                    channel += 1
                }
            }

            // One read of the curves, and one lock, for the whole buffer.
            let compiled = curves.compiled
            if units.isEmpty {
                var first = SIMD2<Float>(1, 1), last = SIMD2<Float>(1, 1)
                var index = 0
                while index < stages.count {
                    first *= compiled.gains(of: stages[index], at: startSeconds)
                    last *= compiled.gains(of: stages[index], at: endSeconds)
                    index += 1
                }
                applyGains(first, last, to: channels, frames: frames)
            } else {
                // Stage by stage, as a channel strip: a clip's effects, then
                // its volume and pan, then its layer's effects, then the
                // layer's volume and pan, and so on outward. Gains between
                // effects are gathered and applied together.
                var effectsTook: UInt64 = 0
                defer { lifecycle.timedEffects(effectsTook) }
                var first = SIMD2<Float>(1, 1), last = SIMD2<Float>(1, 1)
                var index = 0
                while index < stages.count {
                    defer { index += 1 }
                    if hasUnits(ofStage: index, units) {
                        applyGains(first, last, to: channels, frames: frames)
                        first = SIMD2(1, 1)
                        last = SIMD2(1, 1)
                        let began = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
                        applyEffects(ofStage: index, bufferList, frames: frames, heard: heard, compiled: compiled, in: epoch)
                        effectsTook &+= clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &- began
                    }
                    first *= compiled.gains(of: stages[index], at: startSeconds)
                    last *= compiled.gains(of: stages[index], at: endSeconds)
                }
                applyGains(first, last, to: channels, frames: frames)
            }
            meter?.record(
                left: channels[0], right: channels.count > 1 ? channels[1] : channels[0],
                weighted: weigh(channels, frames: frames, in: epoch),
                frames: frames, sampleRate: rate, start: startSeconds, track: meterIndex
            )
        }
    }
}
