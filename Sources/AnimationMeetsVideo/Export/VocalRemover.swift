import AudioToolbox
import CoreMedia
import Foundation

/// Takes the vocals out of a song: what Apple's sound isolation unit takes
/// for the voice, subtracted from the sound it was given (docs/audio.md,
/// "Vocal Removal"). The unit only gives the voice, late by its look-ahead,
/// so the sound is held back by as much for the two to line up: a frame
/// apart, the highs of the vocals would stay.
///
/// Each channel has a unit of its own: the better of the unit's two kinds
/// of voice, which hears singing where the other mostly doesn't, is
/// refused for stereo until some unit in the app has played
/// (`VocalRemovalBenchmark`).
///
/// Only the tap's own thread touches it after it is made.
final class VocalRemover: SoundEffectProcessor {
    let effectID: UUID

    /// For each channel, what gives its voice alone.
    private let voices: [AudioEffectUnit]
    /// Hands one channel at a time to its unit.
    private let single: UnsafeMutablePointer<AudioBufferList>
    private let channelCount: Int
    private let maxFrames: Int
    /// How many frames the voice comes out behind the sound.
    let delay: Int
    /// For each channel, the last `delay` frames it was given, then room
    /// for the buffer under way.
    private let held: UnsafeMutablePointer<UnsafeMutablePointer<Float>>
    /// How much of the voice is taken out, 0...1, at the buffer's start and
    /// its end.
    private var amount: (first: Float, last: Float) = (1, 1)
    /// Whether it has played a buffer since it was made or reset, which the
    /// next one's amount carries on from.
    private var carriesOn = false

    /// A remover taking `format`, which must be non-interleaved 32-bit
    /// float, in buffers of up to `maxFrames`. Nil when the unit can't be
    /// made.
    init?(effectID: UUID, format: AudioStreamBasicDescription, maxFrames: Int) {
        // Non-interleaved, so a frame's bytes are one channel's already.
        var mono = format
        mono.mChannelsPerFrame = 1
        // A unit for one channel was refused once and never again since, so
        // each is asked for up to three times.
        let voices = (0..<Int(format.mChannelsPerFrame)).compactMap { _ in
            (0..<3).lazy.compactMap { _ in
                AudioEffectUnit(effectID: effectID, kind: .vocalRemoval, format: mono, maxFrames: maxFrames)
            }.first
        }
        guard let first = voices.first, voices.count == Int(format.mChannelsPerFrame) else { return nil }
        self.effectID = effectID
        self.voices = voices
        self.maxFrames = maxFrames
        channelCount = voices.count
        delay = Int((first.latency * format.mSampleRate).rounded())
        single = .allocate(capacity: 1)
        single.initialize(to: AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer()))
        held = .allocate(capacity: channelCount)
        for channel in 0..<channelCount {
            held[channel] = .allocate(capacity: delay + maxFrames)
            held[channel].initialize(repeating: 0, count: delay + maxFrames)
        }
    }

    deinit {
        for channel in 0..<channelCount { held[channel].deallocate() }
        held.deallocate()
        single.deallocate()
    }

    /// Forgets the sound it has heard, after a jump in time.
    func reset() {
        carriesOn = false
        var channel = 0
        while channel < channelCount {
            voices[channel].reset()
            held[channel].update(repeating: 0, count: delay)
            channel += 1
        }
    }

    func apply(_ plan: SoundEffectPlan, from start: CMTime, to end: CMTime) {
        guard case .vocalRemoval(let removal) = plan else { return }
        // From where the last buffer left it: switched on or off as it
        // plays, the voice fades over a buffer rather than clicks.
        amount = (carriesOn ? amount.last : removal.value(at: start), removal.value(at: end))
    }

    /// Takes the voice out of `frames` frames of `buffers`, in place,
    /// `delay` frames late. The amount runs from one end of the buffer to
    /// the other, so a keyframed one doesn't step. Allocates nothing; its
    /// loops are `while` loops for that (see `AudioLevelTap`).
    func process(_ buffers: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        let list = UnsafeMutableAudioBufferListPointer(buffers)
        guard frames > 0, frames <= maxFrames, list.count == channelCount else { return }
        carriesOn = true
        let step = frames > 1 ? (amount.last - amount.first) / Float(frames - 1) : 0
        var channel = 0
        while channel < channelCount {
            defer { channel += 1 }
            let sound = held[channel]
            if let data = list[channel].mData?.assumingMemoryBound(to: Float.self) {
                (sound + delay).update(from: data, count: frames)
                // The unit runs whatever the amount, so it has heard what
                // came before when the amount rises. Failing, it leaves the
                // buffer as it was, which isn't the voice: the sound plays
                // whole.
                single.pointee.mBuffers = list[channel]
                let isolated = voices[channel].render(single, frames: frames)
                var share = isolated ? amount.first : 0
                let step = isolated ? step : 0
                var frame = 0
                while frame < frames {
                    data[frame] = sound[frame] - share * data[frame]
                    share += step
                    frame += 1
                }
            }
            // The last `delay` frames come first for the next buffer.
            memmove(sound, sound + frames, delay * MemoryLayout<Float>.stride)
        }
    }
}
