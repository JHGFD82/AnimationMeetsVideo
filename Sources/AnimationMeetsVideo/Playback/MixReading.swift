import AVFoundation
import CoreMedia
import Foundation
import os

/// Reads a stretch of a timeline's mix out through its audio mix, as
/// playback hears it, or of a file's own sound, for the scrubbers to play
/// from.
enum MixReading {
    /// The mix from `start` for `duration` seconds, stereo at
    /// `sampleRate`, with where its first sample falls in the timeline.
    /// Nil when there is no sound there. Blocks while it reads, so it is
    /// only called on a scrubber's own queue.
    ///
    /// Reads through AVFoundation's time-pitch stage, which plays retimed
    /// sound, can be handed all but their last frame and then never
    /// return, and can't be cancelled (F145, F166, code-review-notes.md).
    /// So retimed sound the read reaches is rendered for it
    /// (`RetimedScrubSound`) and the read has no time-pitch stage. Where
    /// that can't be done, which is logged, the read goes through the
    /// stage as playback does, kept from ending inside sped-up sound: from
    /// a copy of the composition whose sound stops where the read ends,
    /// sped-up sound followed there by its own source at its own speed,
    /// read on past the end of that (`cutTail`, `pastTail`) and dropped,
    /// or, failing that, read on past the sound and its drain
    /// (`Draining`). Either way a read that doesn't end is left behind by
    /// its deadline, and heard as silence.
    ///
    /// Nothing is returned from past the timeline's end: a read through a
    /// mix can go on there with sound from before it, whatever its
    /// `timeRange` (F204).
    static func read(
        _ composed: ComposedTimeline?, curves: MixCurves?, from start: Double, duration: Double, sampleRate: Double
    ) -> (start: Double, left: [Float], right: [Float])? {
        guard let composed, let curves, !composed.audioTracks.isEmpty else { return nil }
        let keeping = min(duration, composed.composition.duration.seconds - start)
        guard keeping > 0 else { return nil }
        if let rendered = RetimedScrubSound.rendered(composed, from: start, to: start + duration, in: scratch) {
            defer { rendered.discard() }
            var plain = composed
            plain.audioTracks = rendered.tracks
            return withExtendedLifetime(rendered.assets) {
                read(
                    rendered.composition, tracks: rendered.composition.tracks(withMediaType: .audio), audioMix: plain.audioMix(curves: curves),
                    from: start, duration: duration, sampleRate: sampleRate, keeping: keeping
                )
            }
        }
        let end = CMTime(seconds: start + duration, preferredTimescale: 48_000)
        let (composition, drain, _) = drained(composed, endingAt: end)
        return read(
            composition, tracks: composition.tracks(withMediaType: .audio), audioMix: composed.audioMix(curves: curves),
            from: start, duration: duration + drain, sampleRate: sampleRate, keeping: keeping
        )
    }

    /// How a read is kept from ending where its time-pitch stage isn't
    /// drained.
    enum Draining: Equatable, Sendable {
        /// It doesn't end in or just after sped-up sound: read as asked.
        case asAsked
        /// From a copy with the sound cut where the read ends, sped-up
        /// sound followed by its own source, read on past it.
        case cut
        /// A source to cut with wasn't found, or the cut failed: read on to
        /// the end of each such track, past its sound and the drain that
        /// follows it (`RetimedSoundFlush`), which costs the rest of the
        /// stretch.
        case readOn
        /// Neither could be done, a track having nothing after its sound:
        /// read as asked, which may stall.
        case undrained
    }

    /// A sped-up stretch a read ending at `end` ends inside, or less than
    /// its stage's drain after: where it can stall.
    private struct Ending {
        var entry: ComposedAudioTrack
        var track: AVCompositionTrack
        var segment: AVCompositionTrackSegment
        var drain: CMTime
    }

    private static func endings(of composed: ComposedTimeline, at end: CMTime) -> [Ending] {
        composed.audioTracks.compactMap { entry in
            guard let pitch = entry.pitch, let track = entry.track as? AVCompositionTrack else { return nil }
            let drain = RetimedSoundFlush.drain(for: pitch)
            let segment = track.segments.first { segment in
                let target = segment.timeMapping.target
                return !segment.isEmpty && target.duration < segment.timeMapping.source.duration
                    && target.start < end && end <= CMTimeAdd(CMTimeRangeGetEnd(target), drain)
            }
            return segment.map { Ending(entry: entry, track: track, segment: $0, drain: drain) }
        }
    }

    /// `composed`'s composition as a read ending at `end` should read it,
    /// with how many seconds past `end` to read and how it is drained.
    static func drained(_ composed: ComposedTimeline, endingAt end: CMTime) -> (composition: AVComposition, drain: Double, how: Draining) {
        let ends = endings(of: composed, at: end)
        guard !ends.isEmpty else { return (composed.composition, 0, .asAsked) }
        if let (copy, drain) = cut(composed, at: end, ends) { return (copy, drain, .cut) }        // Read on to where each such track ends, past its sound and its
        // drain, and again from there should that end in another's.
        var readTo = end
        var pending = ends
        for _ in 0..<composed.audioTracks.count + 1 {
            guard !pending.isEmpty else {
                NSLog("Reading the mix: no source to drain sped-up sound with at %.3f s; read on to %.3f s", end.seconds, readTo.seconds)
                return (composed.composition, CMTimeSubtract(readTo, end).seconds, .readOn)
            }
            for ending in pending {
                guard ending.entry.isDrained else {
                    NSLog("Reading the mix: sped-up sound at %.3f s has nothing after it to drain it; reading as asked", end.seconds)
                    return (composed.composition, 0, .undrained)
                }
                readTo = CMTimeMaximum(readTo, CMTimeRangeGetEnd(ending.track.timeRange))
            }
            readTo = CMTimeMinimum(readTo, composed.composition.duration)
            pending = readTo < composed.composition.duration ? endings(of: composed, at: readTo) : []
        }
        NSLog("Reading the mix: couldn't read past sped-up sound from %.3f s; reading as asked", end.seconds)
        return (composed.composition, 0, .undrained)
    }

    /// How long a cut copy's sped-up sound is followed by its own source:
    /// as long as the silence an export puts after it
    /// (`RetimedSoundFlush.length`). The stage's drain alone (40 ms changing pitch) was enough on
    /// 2026-12-01; a day later, with no code changed, a read ending there
    /// stalled 2 ms short of the track's end, as did one ending inside a
    /// longer tail, and seven of `MixReadingTests`' eighteen ranges hung
    /// (F166, code-review-notes.md).
    static let cutTail = RetimedSoundFlush.length

    /// How far past a drained track's end the read goes, so it ends with
    /// nothing left on that track to hand it, as a read to the
    /// composition's end does. 50 ms still stalled one read in a hundred;
    /// with this, none of 108.
    static let pastTail = RetimedSoundFlush.length

    /// A copy of `composed`'s composition with every audio track ended at
    /// `end`, and each of `ends`' sped-up sound followed there by
    /// `cutTail` of its own source at its own speed, with how many seconds
    /// past `end` to read; nil when a source isn't found or can't be
    /// inserted. Every track is ended, so a read on past `end` can't end
    /// inside another track's sped-up sound.
    private static func cut(_ composed: ComposedTimeline, at end: CMTime, _ ends: [Ending]) -> (AVComposition, Double)? {
        guard let copy = composed.composition.mutableCopy() as? AVMutableComposition else { return nil }
        for track in copy.tracks(withMediaType: .audio) {
            let trackEnd = CMTimeRangeGetEnd(track.timeRange)
            if trackEnd > end { track.removeTimeRange(CMTimeRange(start: end, end: trackEnd)) }
        }
        let tailEnd = CMTimeAdd(end, cutTail)
        for ending in ends {
            guard let own = ending.entry.sources.first(where: { $0.plays(ending.segment) }),
                  let track = copy.tracks.first(where: { $0.trackID == ending.track.trackID })
            else { return nil }
            let source = ending.segment.timeMapping.source
            guard source.duration > .zero else { return nil }
            // A source shorter than the tail is inserted again until it
            // fills it.
            var at = end
            while at < tailEnd {
                let piece = CMTimeMinimum(CMTimeSubtract(tailEnd, at), source.duration)
                do {
                    try withExtendedLifetime(own.asset) {
                        try track.insertTimeRange(CMTimeRange(start: source.start, duration: piece), of: own.track, at: at)
                    }
                } catch {
                    return nil
                }
                at = CMTimeAdd(at, piece)
            }
        }
        return (copy, CMTimeAdd(cutTail, pastTail).seconds)
    }

    /// `tracks` of `asset` mixed, through `audioMix` when there is one,
    /// from `start` for `duration` seconds as `read` reads a mix: a file's
    /// own sound, for skimming it in the browser. Times are the asset's.
    /// With `keeping`, only that many seconds from `start` are returned.
    ///
    /// Nil, with the read left behind, when it hasn't ended by `deadline`
    /// seconds (by default, `deadline(forSeconds:)`): AVFoundation's
    /// offline mixing can block for good reading a buffer, and
    /// cancelling it crashes (F145, F166,
    /// code-review-notes.md), so the read runs on a thread of its own,
    /// which a stall holds, rather than on its caller's queue, which it
    /// would hold with every scrub after it. The caller hears silence.
    static func read(
        _ asset: AVAsset, tracks: [AVAssetTrack], audioMix: AVAudioMix? = nil, from start: Double, duration: Double, sampleRate: Double,
        keeping: Double? = nil, deadline: Double? = nil
    ) -> (start: Double, left: [Float], right: [Float])? {
        let deadline = deadline ?? Self.deadline(forSeconds: duration)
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
        let buffers = OutputBuffers(of: output, from: reader)
        reader.timeRange = CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 48_000),
            duration: CMTime(seconds: duration, preferredTimescale: 48_000)
        )
        do { try reader.start() } catch { return nil }
        let done = DispatchSemaphore(value: 0)
        let pulled = HandedOver(value: Pulled())
        let job = HandedOver(value: (reader, buffers))
        Thread.detachNewThread {
            let (reader, buffers) = job.value
            var left: [Float] = [], right: [Float] = []
            var first: Double?
            while let buffer = buffers.next() {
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
            pulled.value.first = first
            pulled.value.left = left
            pulled.value.right = right
            done.signal()
        }
        guard done.wait(timeout: .now() + deadline) == .success else {
            abandoned.withLock { $0 += 1 }
            NSLog("Reading the mix: no end after %.1f s reading %.3f s from %.3f s; left behind, silent", deadline, duration, start)
            return nil
        }
        // The semaphore orders the thread's writes before these reads.
        var left = pulled.value.left, right = pulled.value.right
        guard let first = pulled.value.first, !left.isEmpty else { return nil }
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

    /// What a read's thread hands back.
    private final class Pulled {
        var first: Double?
        var left: [Float] = []
        var right: [Float] = []
    }

    /// How long a read of `duration` seconds may take before it is left
    /// behind: a read of a few seconds takes about a tenth of one, so this
    /// is only met by one that has stalled.
    static func deadline(forSeconds duration: Double) -> Double { 5 + duration }

    /// Where rendered retimed sound is written while it is read.
    private static let scratch: URL = {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-scrub-sound")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }()

    /// How many reads have been left behind, stalled, since launch.
    static var abandonedReads: Int { abandoned.withLock { $0 } }
    private static let abandoned = OSAllocatedUnfairLock(initialState: 0)
}
