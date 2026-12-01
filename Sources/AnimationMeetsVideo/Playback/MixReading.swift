import AVFoundation
import CoreMedia
import Foundation

/// Reads a stretch of a timeline's mix out through its audio mix, as
/// playback hears it, or of a file's own sound, for the scrubbers to play
/// from.
enum MixReading {
    /// The mix from `start` for `duration` seconds, stereo at
    /// `sampleRate`, with where its first sample falls in the timeline.
    /// Nil when there is no sound there. Blocks while it reads, so it is
    /// only called on a scrubber's own queue.
    ///
    /// A read whose range ends inside sound played faster than its source,
    /// or just after it, before the time-pitch stage is drained, can be
    /// handed all but its last frame and then never return, and can't be
    /// cancelled (F145, code-review-notes.md): AVFoundation's, measured
    /// without the app. Such a read is made from a copy of the composition
    /// whose sped-up sound stops where the read ends and is followed there
    /// by its own source at its own speed, read for as long as drains the
    /// stage and then dropped. So the read is never longer than asked for
    /// however long the sped-up stretch runs on.
    static func read(
        _ composed: ComposedTimeline?, curves: MixCurves?, from start: Double, duration: Double, sampleRate: Double
    ) -> (start: Double, left: [Float], right: [Float])? {
        guard let composed, let curves, !composed.audioTracks.isEmpty else { return nil }
        let end = CMTime(seconds: start + duration, preferredTimescale: 48_000)
        let (composition, drain) = drained(composed, endingAt: end)
        return read(
            composition, tracks: composition.tracks(withMediaType: .audio), audioMix: composed.audioMix(curves: curves),
            from: start, duration: duration + drain, sampleRate: sampleRate, keeping: duration
        )
    }

    /// `composed`'s composition, or where a read ending at `end` would end
    /// inside sped-up sound or less than its stage's drain after it, a
    /// copy with that sound cut at `end` and followed by its own source,
    /// with how many seconds past `end` to read to drain it.
    static func drained(_ composed: ComposedTimeline, endingAt end: CMTime) -> (composition: AVComposition, drain: Double) {
        var cuts: [(trackID: CMPersistentTrackID, source: SoundSource, from: CMTime, length: CMTime)] = []
        for entry in composed.audioTracks {
            guard let pitch = entry.pitch, let track = entry.track as? AVCompositionTrack else { continue }
            let drain = RetimedSoundFlush.drain(for: pitch)
            for segment in track.segments where !segment.isEmpty {
                let target = segment.timeMapping.target, source = segment.timeMapping.source
                guard target.duration < source.duration, target.start < end,
                      end <= CMTimeAdd(CMTimeRangeGetEnd(target), drain),
                      let own = entry.sources.first(where: { $0.plays(segment) })
                else { continue }
                cuts.append((track.trackID, own, source.start, CMTimeMinimum(drain, source.duration)))
                break
            }
        }
        guard !cuts.isEmpty, let copy = composed.composition.mutableCopy() as? AVMutableComposition else {
            return (composed.composition, 0)
        }
        var drain = CMTime.zero
        for cut in cuts {
            guard let track = copy.tracks.first(where: { $0.trackID == cut.trackID }) else { continue }
            let trackEnd = CMTimeRangeGetEnd(track.timeRange)
            if trackEnd > end { track.removeTimeRange(CMTimeRange(start: end, end: trackEnd)) }
            do {
                try withExtendedLifetime(cut.source.asset) {
                    try track.insertTimeRange(CMTimeRange(start: cut.from, duration: cut.length), of: cut.source.track, at: end)
                }
                drain = CMTimeMaximum(drain, cut.length)
            } catch {
                // Not drained: read as asked, as before.
                return (composed.composition, 0)
            }
        }
        return (copy, drain.seconds)
    }

    /// `tracks` of `asset` mixed, through `audioMix` when there is one,
    /// from `start` for `duration` seconds as `read` reads a mix: a file's
    /// own sound, for skimming it in the browser. Times are the asset's.
    /// With `keeping`, only that many seconds from `start` are returned.
    static func read(
        _ asset: AVAsset, tracks: [AVAssetTrack], audioMix: AVAudioMix? = nil, from start: Double, duration: Double, sampleRate: Double,
        keeping: Double? = nil
    ) -> (start: Double, left: [Float], right: [Float])? {
        guard !tracks.isEmpty, let reader = try? AVAssetReader(asset: asset) else { return nil }
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
        ])
        output.audioMix = audioMix
        reader.add(output)
        reader.timeRange = CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 48_000),
            duration: CMTime(seconds: duration, preferredTimescale: 48_000)
        )
        guard reader.startReading() else { return nil }
        var left: [Float] = [], right: [Float] = []
        var first: Double?
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            if first == nil { first = CMSampleBufferGetPresentationTimeStamp(buffer).seconds }
            var samples = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            _ = samples.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
            }
            for frame in 0..<samples.count / 2 {
                left.append(samples[2 * frame])
                right.append(samples[2 * frame + 1])
            }
        }
        if reader.status == .failed {
            // What was read is kept; the rest plays as silence.
            NSLog("Reading the mix failed: %@", reader.error?.localizedDescription ?? "no reason given")
        }
        guard let first, !left.isEmpty else { return nil }
        if let keeping {
            let kept = max(0, Int(((start + keeping - first) * sampleRate).rounded()))
            if left.count > kept {
                left.removeLast(left.count - kept)
                right.removeLast(right.count - kept)
            }
        }
        guard !left.isEmpty else { return nil }
        return (first, left, right)
    }
}
