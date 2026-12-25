import AudioToolbox
import CoreMedia
import Foundation

/// Takes the vocals out of a song: what Apple's sound isolation unit takes
/// for the voice, subtracted from the sound it was given (docs/audio.md,
/// "Vocal Removal"). The unit only gives the voice, late by its look-ahead,
/// so the sound is held back by as much for the two to line up: a frame
/// apart, the highs of the vocals would stay.
///
/// Only the tap's own thread touches it after it is made.
final class VocalRemover: SoundEffectProcessor {
    let effectID: UUID

    /// Gives the voice alone.
    private let voice: AudioEffectUnit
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

    /// A remover taking `format`, which must be non-interleaved 32-bit
    /// float, in buffers of up to `maxFrames`. Nil when the unit can't be
    /// made.
    init?(effectID: UUID, format: AudioStreamBasicDescription, maxFrames: Int) {
        guard let voice = AudioEffectUnit(effectID: effectID, kind: .vocalRemoval, format: format, maxFrames: maxFrames) else { return nil }
        self.effectID = effectID
        self.voice = voice
        self.maxFrames = maxFrames
        channelCount = Int(format.mChannelsPerFrame)
        delay = Int((voice.latency * format.mSampleRate).rounded())
        held = .allocate(capacity: channelCount)
        for channel in 0..<channelCount {
            held[channel] = .allocate(capacity: delay + maxFrames)
            held[channel].initialize(repeating: 0, count: delay + maxFrames)
        }
    }

    deinit {
        for channel in 0..<channelCount { held[channel].deallocate() }
        held.deallocate()
    }

    /// Forgets the sound it has heard, after a jump in time.
    func reset() {
        voice.reset()
        var channel = 0
        while channel < channelCount {
            held[channel].update(repeating: 0, count: delay)
            channel += 1
        }
    }

    func apply(_ plan: SoundEffectPlan, from start: CMTime, to end: CMTime) {
        guard case .vocalRemoval(let removal) = plan else { return }
        amount = (removal.value(at: start), removal.value(at: end))
    }

    /// Takes the voice out of `frames` frames of `buffers`, in place,
    /// `delay` frames late. The amount runs from one end of the buffer to
    /// the other, so a keyframed one doesn't step. Allocates nothing; its
    /// loops are `while` loops for that (see `AudioLevelTap`).
    func process(_ buffers: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        let list = UnsafeMutableAudioBufferListPointer(buffers)
        guard frames > 0, frames <= maxFrames, list.count == channelCount else { return }
        var channel = 0
        while channel < channelCount {
            if let data = list[channel].mData?.assumingMemoryBound(to: Float.self) {
                (held[channel] + delay).update(from: data, count: frames)
            }
            channel += 1
        }
        // The unit runs whatever the amount, so it has heard what came
        // before when the amount rises.
        let isolated = voice.render(buffers, frames: frames)
        let step = frames > 1 ? (amount.last - amount.first) / Float(frames - 1) : 0
        channel = 0
        while channel < channelCount {
            defer { channel += 1 }
            let sound = held[channel]
            if let data = list[channel].mData?.assumingMemoryBound(to: Float.self) {
                // Failing, the unit leaves the buffer as it was, which
                // isn't the voice: the sound plays whole.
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
