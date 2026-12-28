import AVFoundation
import CoreMedia

/// Silence after each retimed clip's sound on its track, so the stage that
/// retimes it is heard to the end of the clip when the composition is read
/// (code-review-notes.md, F142).
///
/// Reading a composition (an export, or any `AVAssetReader`), the
/// time-pitch stage looks ahead in its source, and where a scaled stretch
/// is followed by nothing on its track it is never drained: the last 40 to
/// 60 ms of the clip's source are lost (`.spectral`, in most reads; a few
/// lose only 2 ms), which slowed down is a tenth of a second at half speed
/// and four tenths at a tenth. Sped up, `.varispeed` stalls the read for
/// good. Media after the stretch drains it, in step with the timeline; an
/// empty stretch doesn't, nor does media past the end of the range read,
/// since a read stops feeding the stage where its range ends. Playback
/// (`AVPlayer`) loses nothing either way.
///
/// The silence must be in the format of the clip's own source: a track
/// whose segments change format partway has its tap prepared again, and
/// its read stalls or goes silent from there. So it is written once for
/// each format. Where it can't be (a codec AVFoundation can't encode, as
/// AC-3), the clip's own file goes on instead, unscaled: what drains the
/// stage needn't be silent, since the tap silences everything after the
/// sound's end. Undrained, such a clip slowed lost far more than its tail:
/// its read could end anywhere in the clip's last stretch, nearly all of a
/// clip at 3.125% (F146).
///
/// Each retimed clip's sound has a track of its own, so the silence moves
/// nothing after it. It never runs past the composition's end, so the
/// composition is no longer for it; an export's own copy of it does
/// (`drainedPastEnd`). The stage rings on 0 to 26 ms into
/// the silence, the last of its window, by an amount that depends on how
/// the read slices the sound, so on how busy the Mac is; the track's tap
/// cuts it at the sound's end (`AudioLevelTap.drainedSoundEnd`).
///
/// Drained, `.spectral` needs 100 ms of silence and `.varispeed` 20 ms
/// (measured, 2026-11-30). Where a clip's sound ends closer than that to
/// the composition's end, its last stretch is cut to make room: always
/// for `.varispeed`, whose read would stall (F143), and for `.spectral`
/// only where the cut is shorter than what the stage would lose, which is
/// slowed to about half speed or less. Otherwise it is left as it was.
enum RetimedSoundFlush {
    /// How much silence follows retimed sound, at most.
    static let length = CMTime(value: 1, timescale: 4)

    /// Silence that drains `pitch`'s stage in every read measured, with
    /// twice what `.varispeed` was seen to need.
    static func drain(for pitch: AVAudioTimePitchAlgorithm) -> CMTime {
        pitch == .varispeed ? CMTime(value: 1, timescale: 25) : CMTime(value: 1, timescale: 10)
    }

    /// What `.spectral` loses at the end of sound nothing drains, in seconds
    /// of the composition, played at `rate` times: 40 to 60 ms of its
    /// source, slowed, and about 60 ms sped up.
    static func undrainedLoss(atRate rate: Double) -> Double {
        max(0.06, 0.05 / rate)
    }

    /// A retimed track, the source track its sound plays from and how it
    /// is retimed.
    struct Sound {
        var track: AVMutableCompositionTrack
        var source: AVAssetTrack
        var pitch: AVAudioTimePitchAlgorithm
    }

    /// Follows each of `sounds` with silence in its source's format, or
    /// with its source where silence can't be written in it, up to
    /// `length` and never past `composition`'s end, first cutting its end
    /// to make room for `drain` where that is short and the cut is worth
    /// it. Returns where each track so drained has its sound end, by track
    /// ID: what follows isn't its sound.
    @discardableResult
    static func flush(_ sounds: [Sound], in composition: AVMutableComposition) async throws -> [CMPersistentTrackID: CMTime] {
        let end = composition.duration
        var silences: [String: (asset: AVURLAsset, track: AVAssetTrack, range: CMTimeRange)?] = [:]
        var soundEnds: [CMPersistentTrackID: CMTime] = [:]
        for sound in sounds {
            let track = sound.track
            guard let first = track.segments.first(where: { !$0.isEmpty }),
                  let last = track.segments.last(where: { !$0.isEmpty }) else { continue }
            var at = CMTimeRangeGetEnd(last.timeMapping.target)
            guard at <= end, let format = try await format(of: sound.source) else { continue }
            if silences[format.key] == nil { silences[format.key] = .some(try await silence(like: format)) }
            let drain: Drain
            if let silence = silences[format.key] ?? nil {
                drain = Drain(track: silence.track, range: silence.range, asset: silence.asset)
            } else if let own = try await ownSound(after: last, from: sound.source) {
                drain = own
            } else {
                continue
            }
            // An empty stretch the track ends with comes after the sound;
            // the silence replaces it rather than pushing it on.
            let trackEnd = CMTimeRangeGetEnd(track.timeRange)
            if trackEnd > at { track.removeTimeRange(CMTimeRange(start: at, end: trackEnd)) }
            let cut = CMTimeSubtract(Self.drain(for: sound.pitch), CMTimeSubtract(end, at))
            if cut > .zero {
                let rate = last.timeMapping.source.duration.seconds / max(last.timeMapping.target.duration.seconds, 1e-9)
                let heard = CMTimeSubtract(at, first.timeMapping.target.start)
                // Never the most of a sound; for `.spectral`, only a cut
                // shorter than its loss undrained.
                guard CMTimeMultiply(cut, multiplier: 2) < heard,
                      sound.pitch == .varispeed || cut.seconds <= undrainedLoss(atRate: rate) + 1e-9
                else { continue }
                at = CMTimeSubtract(at, cut)
                track.removeTimeRange(CMTimeRange(start: at, duration: cut))
            }
            let length = CMTimeMinimum(CMTimeMinimum(Self.length, CMTimeSubtract(end, at)), drain.range.duration)
            guard length > .zero else { continue }
            // Kept while its track is inserted from: a track whose asset is
            // gone can't be.
            try withExtendedLifetime(drain.asset) {
                try track.insertTimeRange(CMTimeRange(start: drain.range.start, duration: length), of: drain.track, at: at)
            }
            soundEnds[track.trackID] = at
        }
        return soundEnds
    }

    /// A copy of `composed`'s composition whose drained tracks each go on
    /// for `length` after their sound, past the composition's end where it
    /// is nearer than that, or nil when none has to. For a read that stops
    /// at the timeline's end by itself (`TapFreeMix`).
    ///
    /// `drain` is as little as `flush` leaves where a sound ends with the
    /// timeline, since playing can't go past it. It no longer keeps every
    /// read from stalling: read by the scrubbers, 40, 60 and 80 ms stalled
    /// and `length` didn't (F166), and whole-suite runs hung on an export
    /// left with 40 (F249, code-review-notes.md).
    static func drainedPastEnd(_ composed: ComposedTimeline) async throws -> AVMutableComposition? {
        var copy: AVMutableComposition?
        for entry in composed.audioTracks where entry.isDrained {
            guard let track = entry.track as? AVCompositionTrack, let soundEnd = entry.soundEnd,
                  let last = track.segments.last(where: { !$0.isEmpty }), let url = last.sourceURL
            else { continue }
            // What drains it, and is read on from here.
            let drain = last.timeMapping
            guard drain.target.start.seconds > soundEnd.seconds - 0.001, CMTimeCompare(drain.target.duration, length) < 0 else { continue }
            let asset = AVURLAsset(url: url)
            guard let source = try await asset.loadTrack(withTrackID: last.sourceTrackID) else { continue }
            let left = CMTimeSubtract(CMTimeRangeGetEnd(try await source.load(.timeRange)), drain.source.start)
            let longer = CMTimeMinimum(length, left)
            guard CMTimeCompare(longer, drain.target.duration) > 0 else { continue }
            if copy == nil { copy = composed.composition.mutableCopy() as? AVMutableComposition }
            guard let copied = copy?.track(withTrackID: track.trackID) else { continue }
            copied.removeTimeRange(CMTimeRange(start: drain.target.start, end: CMTimeRangeGetEnd(copied.timeRange)))
            // Held until inserted: a track whose asset is gone can't be.
            try withExtendedLifetime(asset) {
                try copied.insertTimeRange(CMTimeRange(start: drain.source.start, duration: longer), of: source, at: drain.target.start)
            }
        }
        return copy
    }

    /// What a track goes on with to drain its stage: a stretch of `track`,
    /// within `range`, and the asset to hold while it is inserted, if the
    /// composition doesn't hold it already.
    private struct Drain {
        var track: AVAssetTrack
        var range: CMTimeRange
        var asset: AVAsset?
    }

    /// Where `source` goes on after `last`, the stretch of it the track
    /// ends with, at its own speed: from the end of what `last` plays, or
    /// from its start where too little of it is left. The composition
    /// already holds its asset.
    private static func ownSound(after last: AVCompositionTrackSegment, from source: AVAssetTrack) async throws -> Drain? {
        let file = try await source.load(.timeRange)
        guard file.duration > .zero else { return nil }
        let after = CMTimeRangeGetEnd(last.timeMapping.source)
        let start = CMTimeAdd(after, length) <= CMTimeRangeGetEnd(file) ? after : file.start
        return Drain(track: source, range: CMTimeRange(start: start, end: CMTimeRangeGetEnd(file)))
    }

    /// An audio track's format, and a name for it to file its silence by.
    struct Format {
        var description: AudioStreamBasicDescription
        var layout: AVAudioChannelLayout?

        var key: String {
            [
                description.mFormatID, UInt32(description.mSampleRate.rounded()), description.mChannelsPerFrame,
                description.mBitsPerChannel, description.mFormatFlags, description.mFramesPerPacket, layout?.layoutTag ?? 0,
            ].map(String.init).joined(separator: "-")
        }

        /// Whether a track in `other` plays on from one in this without
        /// its tap being prepared again: the same codec, rate, channels and
        /// sample layout.
        func matches(_ other: Format) -> Bool {
            let a = description, b = other.description
            return a.mFormatID == b.mFormatID && a.mSampleRate == b.mSampleRate && a.mChannelsPerFrame == b.mChannelsPerFrame
                && a.mBitsPerChannel == b.mBitsPerChannel && a.mFormatFlags == b.mFormatFlags && a.mFramesPerPacket == b.mFramesPerPacket
        }
    }

    static func format(of track: AVAssetTrack) async throws -> Format? {
        guard let description = try await track.load(.formatDescriptions).first,
              let stream = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee
        else { return nil }
        var size = 0
        let layout = CMAudioFormatDescriptionGetChannelLayout(description, sizeOut: &size).map { AVAudioChannelLayout(layout: $0) }
        return Format(description: stream, layout: layout)
    }

    /// A second of silence in `format`, written once, its asset, track and
    /// the track's range; nil when it can't be written in that format.
    ///
    /// It is written as CAF, or where that doesn't read back in `format`,
    /// as MPEG-4. CAF says each Opus packet holds 960 samples, as Core
    /// Audio's encoder makes them, where an Ogg, MPEG-4 or Matroska source
    /// says its packets vary; that silence doesn't match, and a slowed
    /// clip left undrained lost its last tenths of a second and, at an
    /// eighth of its speed, stalled its export. MPEG-4 says they vary.
    static func silence(like format: Format) async throws -> (asset: AVURLAsset, track: AVAssetTrack, range: CMTimeRange)? {
        for pathExtension in ["caf", "mp4"] {
            if let silence = try await silence(like: format, as: pathExtension) { return silence }
        }
        return nil
    }

    private static func silence(
        like format: Format, as pathExtension: String
    ) async throws -> (asset: AVURLAsset, track: AVAssetTrack, range: CMTimeRange)? {
        let url = StereoProxies.folder.appending(path: "silence-\(format.key).\(pathExtension)")
        if !FileManager.default.fileExists(atPath: url.path) {
            var stream = format.description
            let fileFormat = format.layout.map { AVAudioFormat(streamDescription: &stream, channelLayout: $0) } ?? AVAudioFormat(streamDescription: &stream)
            guard let fileFormat, fileFormat.sampleRate > 0 else { return nil }
            try FileManager.default.createDirectory(at: StereoProxies.folder, withIntermediateDirectories: true)
            let partial = StereoProxies.folder.appending(path: "silence-\(UUID().uuidString).\(pathExtension)")
            defer { try? FileManager.default.removeItem(at: partial) }
            do {
                let file = try AVAudioFile(forWriting: partial, settings: fileFormat.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
                let frames = AVAudioFrameCount(fileFormat.sampleRate.rounded())
                guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames) else { return nil }
                buffer.frameLength = frames
                for channel in 0..<Int(file.processingFormat.channelCount) {
                    buffer.floatChannelData![channel].update(repeating: 0, count: Int(frames))
                }
                try file.write(from: buffer)
            } catch {
                // A codec it can't be encoded in.
                return nil
            }
            try? FileManager.default.moveItem(at: partial, to: url)
        }
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first,
              let written = try await self.format(of: track), written.matches(format)
        else { return nil }
        return (asset, track, try await track.load(.timeRange))
    }
}
