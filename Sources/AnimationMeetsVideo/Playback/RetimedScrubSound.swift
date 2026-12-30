import AVFoundation
import CoreMedia
import Foundation

/// Retimed sound rendered for a scrub read, so that the read has no
/// time-pitch stage in it.
///
/// AVFoundation's reads of sound played faster than its source, through
/// the stage that retimes it, can block for good in
/// `copyNextSampleBuffer` (F145, code-review-notes.md). On 2026-12-01
/// only reads ending inside such sound did, and reading a copy cut where
/// the read ends kept them from it; a day later, with no code changed,
/// that copy stalled too, as did reads running on past the sound
/// whenever other reads or decoding ran beside them (F166). Reads of
/// sound at its own speed never stalled. So a scrub read renders each
/// retimed stretch it reaches itself, from the clip's source decoded at
/// its own speed: changing pitch by resampling (`AVAudioConverter`, as
/// tape), keeping it through `AVAudioUnitTimePitch` in an offline
/// `AVAudioEngine`, both on the calling thread. The result is put in
/// place of the stretch, unscaled, in a copy of the composition, which is
/// read through the same taps with no time-pitch algorithm.
///
/// Playback and exports still retime through AVFoundation; the scrubbers
/// hear the same speeds and pitches by another algorithm, alike to within
/// what scrubbing can tell.
enum RetimedScrubSound {
    /// The rate the rendered sound is written at.
    static let rate = 48_000.0

    /// How far past a read's end retimed sound is rendered, so that the
    /// sound kept is never where the renderer runs out of input.
    static let renderPast = 0.25

    /// How much of the stretch before a read's start, in timeline seconds,
    /// the renderer is given first and its output dropped, so that the
    /// time-pitch unit has settled by the read's start.
    static let lead = 0.1

    /// A copy of a composition with its retimed sound rendered.
    struct Rendered {
        var composition: AVMutableComposition
        /// The tracks to mix it with: the composed timeline's, with no
        /// time-pitch algorithm, and after them a track of rendered sound
        /// for each that has any, mixed as that one is.
        var tracks: [ComposedAudioTrack]
        /// The rendered sound's files, held while the copy is read and
        /// then deleted (`discard`).
        var assets: [AVURLAsset]

        func discard() {
            for asset in assets { try? FileManager.default.removeItem(at: asset.url) }
        }
    }

    /// Whether `segment` plays its source at another speed.
    static func isRetimed(_ segment: AVCompositionTrackSegment) -> Bool {
        let mapping = segment.timeMapping
        return !segment.isEmpty && abs(mapping.source.duration.seconds - mapping.target.duration.seconds) > 1e-6
    }

    /// `composed`'s composition with each retimed stretch from `start` to
    /// `renderPast` after `end` replaced by its sound rendered, written to
    /// files in `directory`. Nil when nothing there is retimed, or when a
    /// stretch's source can't be read or rendered: the caller reads as
    /// before.
    static func rendered(_ composed: ComposedTimeline, from start: Double, to end: Double, in directory: URL) -> Rendered? {
        let windowEnd = end + renderPast
        var work: [(entry: ComposedAudioTrack, segments: [AVCompositionTrackSegment])] = []
        for entry in composed.audioTracks {
            guard entry.pitch != nil, let track = entry.track as? AVCompositionTrack else { continue }
            let segments = track.segments.filter { segment in
                let target = segment.timeMapping.target
                return isRetimed(segment) && target.start.seconds < windowEnd && CMTimeRangeGetEnd(target).seconds > start
            }
            if !segments.isEmpty { work.append((entry, segments)) }
        }
        guard !work.isEmpty, let copy = composed.composition.mutableCopy() as? AVMutableComposition else { return nil }
        var assets: [AVURLAsset] = []
        func fail(_ why: String) -> Rendered? {
            NSLog("Reading the mix: couldn't render retimed sound from %.3f s (%@); reading it through its time-pitch stage", start, why)
            for asset in assets { try? FileManager.default.removeItem(at: asset.url) }
            return nil
        }
        var tracks = composed.audioTracks.map { entry in
            var plain = entry
            plain.pitch = nil
            return plain
        }
        for (entry, segments) in work {
            guard let track = copy.tracks.first(where: { $0.trackID == entry.track.trackID }),
                  let rendered = copy.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { return fail("no track in the copy") }
            // The rendered sound goes on a track of its own, mixed through
            // the same stages: put on the clip's track, a source of another
            // format partway along it stalled the tapped read for good, as
            // F145's cut found, for every source but 32-bit float.
            var filled = CMTime.zero
            for segment in segments {
                let target = segment.timeMapping.target
                let from = onGrid(max(target.start.seconds, start))
                let to = onGrid(min(CMTimeRangeGetEnd(target).seconds, windowEnd))
                guard to > from else { continue }
                guard let source = source(of: segment, in: entry) else { return fail("its source isn't found") }
                guard let sound = render(segment, of: source, pitch: entry.pitch ?? .spectral, from: from, to: to) else {
                    return fail("its source couldn't be decoded or rendered")
                }
                let url = directory.appending(path: "scrub-\(UUID().uuidString).caf")
                do {
                    let file = try AVAudioFile(forWriting: url, settings: sound.format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
                    try file.write(from: sound)
                } catch {
                    return fail("its file couldn't be written: \(error.localizedDescription)")
                }
                let asset = AVURLAsset(url: url)
                assets.append(asset)
                // The file's own track, waited for on this thread, which is
                // the scrubber's own queue.
                guard let fileTrack = SampleReading.waiting(for: { try await asset.loadTracks(withMediaType: .audio).first }) ?? nil
                else { return fail("its file has no sound") }
                let range = CMTimeRange(start: time(from), end: time(to))
                let frames = CMTime(value: CMTimeValue(sound.frameLength), timescale: CMTimeScale(rate))
                // Emptied where it is rendered, its times unchanged.
                track.removeTimeRange(range)
                track.insertEmptyTimeRange(range)
                do {
                    if range.start > filled { rendered.insertEmptyTimeRange(CMTimeRange(start: filled, end: range.start)) }
                    try rendered.insertTimeRange(CMTimeRange(start: .zero, duration: frames), of: fileTrack, at: range.start)
                } catch {
                    return fail("it couldn't be inserted: \(error.localizedDescription)")
                }
                filled = CMTimeAdd(range.start, frames)
            }
            var own = entry
            own.track = rendered
            own.pitch = nil
            own.sources = []
            tracks.append(own)
        }
        return Rendered(composition: copy, tracks: tracks, assets: assets)
    }

    /// `seconds` on the rendered sound's sample grid.
    private static func onGrid(_ seconds: Double) -> Double { (seconds * rate).rounded() / rate }

    private static func time(_ seconds: Double) -> CMTime {
        CMTime(value: CMTimeValue((seconds * rate).rounded()), timescale: CMTimeScale(rate))
    }

    /// The source `segment` plays: the one its track was built from, or
    /// else its file opened again.
    private static func source(of segment: AVCompositionTrackSegment, in entry: ComposedAudioTrack) -> (asset: AVAsset, track: AVAssetTrack)? {
        if let own = entry.sources.first(where: { $0.plays(segment) }) { return (own.asset, own.track) }
        guard let url = segment.sourceURL else { return nil }
        let asset = AVURLAsset(url: url)
        let trackID = segment.sourceTrackID
        guard let track = SampleReading.waiting(for: { try await asset.loadTrack(withTrackID: trackID) }) ?? nil else { return nil }
        return (asset, track)
    }


    /// `segment`'s sound in the timeline from `from` to `to`, stereo at
    /// `rate`, rendered at the segment's speed: by resampling for
    /// `.varispeed`, through a time-pitch unit otherwise.
    static func render(
        _ segment: AVCompositionTrackSegment, of source: (asset: AVAsset, track: AVAssetTrack), pitch: AVAudioTimePitchAlgorithm,
        from: Double, to: Double
    ) -> AVAudioPCMBuffer? {
        let mapping = segment.timeMapping
        let targetStart = mapping.target.start.seconds, sourceStart = mapping.source.start.seconds
        let speed = mapping.source.duration.seconds / mapping.target.duration.seconds
        func sourceTime(_ timeline: Double) -> Double { sourceStart + (timeline - targetStart) * speed }
        let lead = min(Self.lead, from - targetStart)
        let begin = from - lead
        // Input past `to`, where there is any, for the unit to look ahead
        // into; past the stretch's end it is given silence instead.
        let inputEnd = min(CMTimeRangeGetEnd(mapping.source).seconds, sourceTime(to) + 0.1 * speed)
        guard let decoded = decode(source, from: sourceTime(begin), to: inputEnd) else { return nil }
        // Where the decoded sound starts, in the timeline: the reader's
        // first sample can be a little before what was asked.
        let decodedStart = targetStart + (decoded.start - sourceStart) / speed
        let wanted = Int(((to - from) * rate).rounded())
        let output: (left: [Float], right: [Float])?
        if pitch == .varispeed {
            output = resample(decoded.left, decoded.right, sourceRate: decoded.rate, speed: speed)
        } else {
            output = stretch(decoded.left, decoded.right, sourceRate: decoded.rate, speed: speed, frames: Int(((to - decodedStart) * rate).rounded()) + 1)
        }
        guard let output else { return nil }
        let skip = Int(((from - decodedStart) * rate).rounded())
        guard skip >= 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(1, wanted)))
        else { return nil }
        buffer.frameLength = AVAudioFrameCount(wanted)
        let left = buffer.floatChannelData![0], right = buffer.floatChannelData![1]
        for frame in 0..<wanted {
            let index = skip + frame
            left[frame] = index < output.left.count ? output.left[index] : 0
            right[frame] = index < output.right.count ? output.right[index] : 0
        }
        return buffer
    }

    /// The source's sound from `start` to `end`, in seconds of the source,
    /// at its own rate, as two channels (a mono source in both), with
    /// where its first sample falls. A plain decode, with no mixer.
    private static func decode(
        _ source: (asset: AVAsset, track: AVAssetTrack), from start: Double, to end: Double
    ) -> (start: Double, rate: Double, left: [Float], right: [Float])? {
        guard end > start, let reader = try? AVAssetReader(asset: source.asset) else { return nil }
        let output = AVAssetReaderTrackOutput(track: source.track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: true,
        ])
        let buffers = OutputBuffers(of: output, from: reader)
        reader.timeRange = CMTimeRange(
            start: CMTime(seconds: max(0, start), preferredTimescale: 192_000),
            end: CMTime(seconds: end, preferredTimescale: 192_000)
        )
        do { try reader.start() } catch { return nil }
        var left: [Float] = [], right: [Float] = []
        var first: Double?
        var sourceRate = 0.0
        // off the pool: called on a scrubber's own queue, never Swift's
        while let sample = buffers.next() {
            guard let description = CMSampleBufferGetFormatDescription(sample),
                  let format = AVAudioFormat(formatDescription: description)
            else { continue }
            let frames = CMSampleBufferGetNumSamples(sample)
            guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { continue }
            buffer.frameLength = AVAudioFrameCount(frames)
            guard CMSampleBufferCopyPCMDataIntoAudioBufferList(
                sample, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList
            ) == noErr, let channels = buffer.floatChannelData else { continue }
            if first == nil {
                first = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                sourceRate = format.sampleRate
            }
            let count = Int(format.channelCount)
            left.append(contentsOf: UnsafeBufferPointer(start: channels[0], count: frames))
            right.append(contentsOf: UnsafeBufferPointer(start: channels[count > 1 ? 1 : 0], count: frames))
        }
        guard reader.status == .completed, let first, !left.isEmpty else { return nil }
        return (first, sourceRate, left, right)
    }

    /// Changing pitch: the samples played `speed` times as fast, as tape
    /// does, at `rate`. The converter is told they were made at
    /// `speed` times their rate.
    private static func resample(_ left: [Float], _ right: [Float], sourceRate: Double, speed: Double) -> (left: [Float], right: [Float])? {
        guard let input = AVAudioFormat(standardFormatWithSampleRate: sourceRate * speed, channels: 2),
              let output = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
              let converter = AVAudioConverter(from: input, to: output),
              let source = buffer(left, right, format: input)
        else { return nil }
        converter.sampleRateConverterQuality = AVAudioQuality.high.rawValue
        let capacity = AVAudioFrameCount(Double(left.count) * rate / (sourceRate * speed) + 4096)
        guard let result = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return nil }
        var given = false
        var error: NSError?
        let status = converter.convert(to: result, error: &error) { _, outStatus in
            if given {
                outStatus.pointee = .endOfStream
                return nil
            }
            given = true
            outStatus.pointee = .haveData
            return source
        }
        guard status != .error, error == nil else { return nil }
        return channels(of: result)
    }

    /// Keeping pitch: the samples played `speed` times as fast through a
    /// time-pitch unit in an offline engine, `frames` of them at `rate`,
    /// silence fed after them to drain it. The unit's latency is dropped
    /// from the start, so the first frame is the samples' first.
    private static func stretch(
        _ left: [Float], _ right: [Float], sourceRate: Double, speed: Double, frames: Int
    ) -> (left: [Float], right: [Float])? {
        guard let input = AVAudioFormat(standardFormatWithSampleRate: sourceRate, channels: 2),
              let output = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
              let source = buffer(left, right, format: input),
              let silence = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: AVAudioFrameCount(sourceRate * speed))
        else { return nil }
        silence.frameLength = silence.frameCapacity
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let unit = AVAudioUnitTimePitch()
        unit.rate = Float(speed)
        engine.attach(player)
        engine.attach(unit)
        let chunk: AVAudioFrameCount = 4096
        do {
            // The unit at the source's rate, which it can't change; the mixer
            // converts to `rate`. Joined at `rate`, a 44.1 kHz source came out
            // silent.
            try engine.connectNode(player, to: unit, format: input)
            try engine.connectNode(unit, to: engine.mainMixerNode, format: input)
            try engine.enableManualRenderingMode(.offline, format: output, maximumFrameCount: chunk)
            try engine.start()
        } catch {
            return nil
        }
        defer { engine.stop() }
        player.scheduleBuffer(source)
        player.scheduleBuffer(silence)
        do { try player.playAudio() } catch { return nil }
        let latency = Int((unit.withAUAudioUnit { $0.latency } * rate).rounded())
        let total = frames + latency
        guard let rendered = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: chunk) else { return nil }
        var outLeft: [Float] = [], outRight: [Float] = []
        outLeft.reserveCapacity(total)
        outRight.reserveCapacity(total)
        while outLeft.count < total {
            let ask = AVAudioFrameCount(min(Int(chunk), total - outLeft.count))
            guard let status = try? engine.renderOffline(ask, to: rendered), status == .success, rendered.frameLength > 0,
                  let data = rendered.floatChannelData
            else { return nil }
            let count = Int(rendered.frameLength)
            outLeft.append(contentsOf: UnsafeBufferPointer(start: data[0], count: count))
            outRight.append(contentsOf: UnsafeBufferPointer(start: data[1], count: count))
        }
        return (Array(outLeft.dropFirst(latency)), Array(outRight.dropFirst(latency)))
    }

    private static func buffer(_ left: [Float], _ right: [Float], format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(1, left.count))),
              let channels = buffer.floatChannelData
        else { return nil }
        buffer.frameLength = AVAudioFrameCount(left.count)
        left.withUnsafeBufferPointer { channels[0].update(from: $0.baseAddress!, count: left.count) }
        right.withUnsafeBufferPointer { channels[1].update(from: $0.baseAddress!, count: right.count) }
        return buffer
    }

    private static func channels(of buffer: AVAudioPCMBuffer) -> (left: [Float], right: [Float])? {
        guard let data = buffer.floatChannelData else { return nil }
        let count = Int(buffer.frameLength)
        return (Array(UnsafeBufferPointer(start: data[0], count: count)), Array(UnsafeBufferPointer(start: data[1], count: count)))
    }
}
