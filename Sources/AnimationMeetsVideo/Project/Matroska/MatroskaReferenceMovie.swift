import AVFoundation
import CoreMedia
import Foundation

/// A QuickTime movie whose samples are the frames of a Matroska file,
/// referenced where they sit in it rather than copied: the movie holds
/// only the index, so AVFoundation can play, read and compose the file's
/// H.264, HEVC, AAC, FLAC, Opus and PCM tracks for a few megabytes of
/// disk (see docs/matroska.md).
///
/// Each frame becomes a sample buffer that carries no data, only the
/// file's URL and the frame's byte offset; a movie track appending one
/// adds a reference to those bytes instead of writing them.
enum MatroskaReferenceMovie {
    /// Writes the movie for the Matroska file at `source` to `destination`,
    /// with its first video track and first audio track that can be used.
    /// Throws when neither can. `progress` is told how many of the samples
    /// are in, 0...1; cancelling the calling task stops the writing.
    static func write(
        index: MatroskaIndex, source: URL, to destination: URL, progress: (Double) -> Void = { _ in }
    ) throws {
        guard index.tracks.contains(where: isUsable) else {
            throw MatroskaError.unsupported("it has no H.264, HEVC, AAC, FLAC, Opus or PCM track")
        }
        let bytes = try Data(contentsOf: source, options: .alwaysMapped)
        let plans = try usableTracks(in: index, bytes: bytes)
        let start = plans.map(\.start).min() ?? .zero

        let movie = AVMutableMovie()
        // Fine enough for the video's frames, and for where the sound starts
        // against them.
        movie.timescale = max(plans.first { $0.kind == .video }?.timescale ?? 600, 600)
        let total = Double(max(plans.reduce(0) { $0 + $1.samples.count }, 1))
        var done = 0
        for plan in plans {
            try append(plan, to: movie, source: source, start: start) { count in
                done += count
                progress(Double(done) / total)
            }
        }
        try? FileManager.default.removeItem(at: destination)
        try movie.writeHeader(to: destination, fileType: .mov, options: .truncateDestinationToMovieHeaderOnly)
    }

    // MARK: Planning

    /// One track as it goes into the movie: its samples in decode order,
    /// timed in the track's own timescale.
    struct TrackPlan {
        var kind: MatroskaIndex.TrackKind
        var format: CMFormatDescription
        var timescale: CMTimeScale
        var samples: [Sample]
        /// When its first sample is shown.
        var start: CMTime
        /// How much decoded sound at the start isn't part of it (the
        /// encoder's priming), in the track's timescale.
        var priming: Int64 = 0
        /// How much decoded sound at the end isn't part of it (the
        /// encoder's padding of its last packet), in the track's timescale.
        var padding: Int64 = 0

        struct Sample {
            var offset: Int
            var size: Int
            /// How many samples the bytes hold: 1 for a frame or packet,
            /// the frame count for PCM.
            var count = 1
            var decodeTime: Int64
            var presentationTime: Int64
            var duration: Int64
            var isKey: Bool
            /// A keyframe that frames shown before it follow in decode
            /// order: an open GOP's, whose leading frames need the
            /// pictures before it. See `openKeyframes(in:)`.
            var isOpenKey = false
        }
    }

    /// The tracks that can go into the movie. `bytes` is the file, for the
    /// codecs whose frame headers say how long a frame lasts.
    static func usableTracks(in index: MatroskaIndex, bytes: Data) throws -> [TrackPlan] {
        var plans: [TrackPlan] = []
        if let video = index.tracks.first(where: { $0.kind == .video && isUsable($0) }) {
            plans.append(try videoPlan(video, scale: index.timestampScale))
        }
        if let audio = index.tracks.first(where: { $0.kind == .audio && isUsable($0) }) {
            plans.append(try audioPlan(audio, scale: index.timestampScale, bytes: bytes))
        }
        return plans
    }

    /// Whether the track's frames can be referenced as they are and decoded.
    static func isUsable(_ track: MatroskaIndex.Track) -> Bool {
        guard !track.isEncoded else { return false }
        switch track.kind {
        case .video: return videoCodec(track) != nil
        case .audio: return audioCodec(track) != nil
        case .other: return false
        }
    }

    private static func videoCodec(_ track: MatroskaIndex.Track) -> (CMVideoCodecType, String)? {
        switch track.codecID {
        case "V_MPEG4/ISO/AVC": (kCMVideoCodecType_H264, "avcC")
        case "V_MPEGH/ISO/HEVC": (kCMVideoCodecType_HEVC, "hvcC")
        default: nil
        }
    }

    private static func audioCodec(_ track: MatroskaIndex.Track) -> AudioFormatID? {
        switch track.codecID {
        case "A_AAC", "A_AAC/MPEG4/LC", "A_AAC/MPEG2/LC": kAudioFormatMPEG4AAC
        case "A_FLAC": kAudioFormatFLAC
        case "A_PCM/INT/LIT": kAudioFormatLinearPCM
        case "A_OPUS": kAudioFormatOpus
        default: nil
        }
    }

    // MARK: Video

    private static func videoPlan(_ track: MatroskaIndex.Track, scale: UInt64) throws -> TrackPlan {
        guard let (codec, atom) = videoCodec(track), let configuration = track.codecPrivate else {
            throw MatroskaError.unsupported("its video has no decoder configuration")
        }
        guard let width = Int32(exactly: track.pixelWidth), let height = Int32(exactly: track.pixelHeight) else {
            throw MatroskaError.unsupported("its video's size is out of range")
        }
        var format: CMVideoFormatDescription?
        let extensions = [
            kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms: [atom: configuration],
        ] as CFDictionary
        let status = CMVideoFormatDescriptionCreate(
            allocator: nil, codecType: codec, width: width, height: height,
            extensions: extensions, formatDescriptionOut: &format
        )
        guard status == noErr, let format else { throw MatroskaError.unsupported("its video's configuration can't be read") }

        let timing = VideoTiming(track: track, scale: scale, origin: track.frames.map(\.time).min() ?? 0)
        let times = try track.frames.map { try timing.value(for: $0.time) }
        // Matroska stores only when frames are shown. Frames are stored in
        // decode order, so the n-th decode time is the n-th earliest show
        // time, moved back by the most any frame was reordered so no frame
        // is decoded after it is shown.
        let sorted = times.sorted()
        let delay = zip(sorted, times).map { $0 - $1 }.max() ?? 0
        let decodeTimes = sorted.map { $0 - delay }
        let lastDuration = timing.frameDuration ?? (sorted.count > 1 ? sorted[sorted.count - 1] - sorted[sorted.count - 2] : 1)

        var samples: [TrackPlan.Sample] = []
        samples.reserveCapacity(track.frames.count)
        for (position, frame) in track.frames.enumerated() {
            let next = position + 1 < decodeTimes.count ? decodeTimes[position + 1] : decodeTimes[position] + lastDuration
            samples.append(.init(
                offset: frame.offset, size: frame.size,
                decodeTime: decodeTimes[position], presentationTime: times[position],
                duration: max(next - decodeTimes[position], 1), isKey: frame.isKey
            ))
        }
        for index in openKeyframes(in: samples) { samples[index].isOpenKey = true }
        let start = CMTime(value: sorted.first ?? 0, timescale: timing.timescale)
        return TrackPlan(kind: .video, format: format, timescale: timing.timescale, samples: samples, start: start)
    }

    /// The keyframes, by index in decode order, that a frame shown before
    /// them follows before the next keyframe: an open GOP's (x264's
    /// default in many encodes), whose leading frames refer to the
    /// pictures before it. Matroska marks them keyframes all the same.
    /// Made full sync samples, a read starting after one began decoding
    /// there, failed on its leading frames, and gave up with nothing
    /// decoded (-11821 under -12137): a render of that stretch always
    /// failed, and the viewer went black or stalled after a seek into it
    /// (code-review-notes.md, F162). They are partial sync samples, as
    /// MP4 marks an open GOP's: a read starts at a closed one before.
    static func openKeyframes(in samples: [TrackPlan.Sample]) -> [Int] {
        var open: [Int] = []
        var key: Int?
        for index in samples.indices {
            if samples[index].isKey {
                key = index
            } else if let current = key, samples[index].presentationTime < samples[current].presentationTime {
                open.append(current)
                key = nil
            }
        }
        return open
    }

    /// Video times in a timescale fine enough for the frame rate. Matroska
    /// keeps times in milliseconds, which can't say 1/29.97 of a second;
    /// when the track's frame duration is a common rate's, times are
    /// snapped to that rate's frames, counted from the first frame so a
    /// track that starts between frames (to line up with its sound) keeps
    /// its start. The timescale is the rate's times 1000, which can say
    /// both the frames and that start to the millisecond.
    struct VideoTiming {
        var timescale: CMTimeScale
        /// One frame in `timescale`, when the rate is a common one.
        var frameDuration: Int64?
        private var nanosecondsPerUnit: Double
        private var frameNanoseconds: Double?
        private var originNanoseconds: Double

        static let commonRates: [(timescale: CMTimeScale, frame: Int64)] = [
            (24000, 1001), (24, 1), (25, 1), (30000, 1001), (30, 1), (50, 1), (60000, 1001), (60, 1),
            (48, 1), (100, 1), (120000, 1001), (120, 1),
        ]

        /// `origin` is the first frame's time, in the file's units.
        init(track: MatroskaIndex.Track, scale: UInt64, origin: Int64) {
            nanosecondsPerUnit = Double(scale)
            originNanoseconds = Double(origin) * Double(scale)
            // Files keep the frame duration in whole nanoseconds, so a
            // common rate's is off by under one; 30 and 29.97 are 0.1% apart.
            if let nanoseconds = track.defaultDuration.map({ Double($0) }),
               let rate = Self.commonRates.first(where: { rate in
                   abs(1e9 * Double(rate.frame) / Double(rate.timescale) - nanoseconds) < 2
               }) {
                timescale = rate.timescale * 1000
                frameDuration = rate.frame * 1000
                frameNanoseconds = 1e9 * Double(rate.frame) / Double(rate.timescale)
            } else {
                // The file's own times, in a timescale of 1000 for
                // milliseconds or finer when its timestamps are.
                timescale = CMTimeScale(max(1, min(1_000_000_000 / max(scale, 1), 1_000_000)))
                frameDuration = nil
                frameNanoseconds = nil
            }
        }

        /// `time` in `timescale`. Throws when it is out of
        /// `MatroskaReferenceMovie.timeLimit`, which a file can claim.
        func value(for time: Int64) throws -> Int64 {
            let nanoseconds = Double(time) * nanosecondsPerUnit
            guard let frameNanoseconds, let frameDuration else {
                return try MatroskaReferenceMovie.checkedTime(nanoseconds * Double(timescale) / 1e9)
            }
            let origin = try MatroskaReferenceMovie.checkedTime(originNanoseconds * Double(timescale) / 1e9)
            let frames = try MatroskaReferenceMovie.checkedTime((nanoseconds - originNanoseconds) / frameNanoseconds)
            let (offset, overflowed) = frames.multipliedReportingOverflow(by: frameDuration)
            let (value, sumOverflowed) = origin.addingReportingOverflow(offset)
            guard !overflowed, !sumOverflowed, value.magnitude <= MatroskaReferenceMovie.timeLimit.magnitude else {
                throw MatroskaError.malformed("a frame's time is out of range")
            }
            return value
        }
    }

    /// The largest time, either way, the movie takes in a track's
    /// timescale: millions of years at any of them, and far enough inside
    /// Int64 that the differences and sums made of times can't overflow.
    static let timeLimit: Int64 = 1 << 60

    /// `value` rounded, when it is a time within `timeLimit`; a file whose
    /// times make it anything else (too large, infinite or not a number)
    /// is malformed.
    static func checkedTime(_ value: Double) throws -> Int64 {
        let rounded = value.rounded()
        guard rounded.magnitude <= Double(timeLimit) else { throw MatroskaError.malformed("a time is out of range") }
        return Int64(rounded)
    }

    // MARK: Audio

    private static func audioPlan(_ track: MatroskaIndex.Track, scale: UInt64, bytes: Data) throws -> TrackPlan {
        guard let formatID = audioCodec(track), track.sampleRate > 0 else {
            throw MatroskaError.unsupported("its sound's format can't be read")
        }
        // Opus is always decoded at 48 kHz, and its packets' lengths are
        // counted at that rate, whatever rate the file says it was made
        // from.
        let rate = formatID == kAudioFormatOpus ? OpusPacket.sampleRate : track.sampleRate
        // The rate is the track's timescale, so it must be a whole number of
        // samples a second that one can hold (not infinite or enormous).
        guard rate.isFinite, let timescale = CMTimeScale(exactly: rate.rounded()), timescale > 0 else {
            throw MatroskaError.unsupported("its sound's sample rate is out of range")
        }
        guard track.channels > 0, let channels = UInt32(exactly: track.channels) else {
            throw MatroskaError.unsupported("its sound has no channels")
        }
        var description = AudioStreamBasicDescription()
        description.mSampleRate = rate
        description.mFormatID = formatID
        description.mChannelsPerFrame = channels
        var cookie: Data?
        let packetFrames: (Data.SubSequence) throws -> Int64

        switch formatID {
        case kAudioFormatMPEG4AAC:
            guard let config = track.codecPrivate else { throw MatroskaError.unsupported("its AAC sound has no configuration") }
            description.mFramesPerPacket = 1024
            cookie = esdsCookie(audioSpecificConfig: config)
            packetFrames = { _ in 1024 }
        case kAudioFormatFLAC:
            guard let header = track.codecPrivate, let flac = FLACConfiguration(codecPrivate: header) else {
                throw MatroskaError.unsupported("its FLAC sound has no configuration")
            }
            description.mFormatFlags = flac.formatFlags
            description.mFramesPerPacket = flac.minimumBlockSize == flac.maximumBlockSize ? UInt32(flac.maximumBlockSize) : 0
            cookie = flac.cookie
            packetFrames = { frame in Int64(FLACConfiguration.blockSize(of: frame) ?? Int(flac.maximumBlockSize)) }
        case kAudioFormatOpus:
            // Matroska keeps the stream's OpusHead as the private data,
            // which is the magic cookie Core Audio's Opus decoder takes.
            guard let head = track.codecPrivate, let channelCount = OpusPacket.channelCount(inHead: head) else {
                throw MatroskaError.unsupported("its Opus sound has no configuration")
            }
            description.mChannelsPerFrame = channelCount
            // Packets last 2.5 to 120 ms each, as each one's first byte says.
            description.mFramesPerPacket = 0
            cookie = head
            packetFrames = { frame in
                guard let samples = OpusPacket.samples(in: frame) else {
                    throw MatroskaError.malformed("an Opus packet's length can't be read")
                }
                return samples
            }
        default:
            // A frame of every channel's sample, which each packet's
            // length is divided by, so it can't be nothing or overflow.
            // Only sample sizes there are: one like 0x7FFFFFF8 bits made a
            // frame hundreds of megabytes long, read far past the file.
            guard let bits = UInt32(exactly: track.bitDepth), [8, 16, 24, 32].contains(bits) else {
                throw MatroskaError.unsupported("its sound's sample size is out of range")
            }
            let (bytesPerFrame, overflowed) = UInt32(max(bits, 8) / 8).multipliedReportingOverflow(by: channels)
            guard !overflowed, bytesPerFrame > 0 else {
                throw MatroskaError.unsupported("its sound's sample size is out of range")
            }
            description.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked
            description.mBitsPerChannel = bits
            description.mBytesPerFrame = bytesPerFrame
            description.mBytesPerPacket = bytesPerFrame
            description.mFramesPerPacket = 1
            packetFrames = { frame in Int64(frame.count) / Int64(bytesPerFrame) }
        }

        var format: CMAudioFormatDescription?
        let status = cookie.withUnsafeBytesIfPresent { pointer, count in
            CMAudioFormatDescriptionCreate(
                allocator: nil, asbd: &description, layoutSize: 0, layout: nil,
                magicCookieSize: count, magicCookie: pointer, extensions: nil, formatDescriptionOut: &format
            )
        }
        guard status == noErr, let format else { throw MatroskaError.unsupported("its sound's configuration can't be read") }

        // Sound plays straight through from its first block: each packet
        // starts where the one before ended, counted in samples, so the
        // millisecond times of the blocks don't round the sound's timing.
        let firstTime = track.frames.first.map { Double($0.time) * Double(scale) / 1e9 } ?? 0
        let start = try checkedTime(firstTime * rate)
        var time = start
        var samples: [TrackPlan.Sample] = []
        samples.reserveCapacity(track.frames.count)
        let isPCM = formatID == kAudioFormatLinearPCM
        for frame in track.frames {
            guard frame.offset + frame.size <= bytes.count else { throw MatroskaError.malformed("a frame runs past the end") }
            // A PCM sample is a whole frame of every channel's sample: a
            // block holding part of one was given a whole one, past its
            // bytes and, at the end, past the file's.
            if isPCM, frame.size % Int(description.mBytesPerFrame) != 0 {
                throw MatroskaError.malformed("a sound block holds part of a sample")
            }
            let frames = max(try packetFrames(bytes[frame.offset..<(frame.offset + frame.size)]), 1)
            samples.append(.init(
                offset: frame.offset, size: isPCM ? Int(description.mBytesPerFrame) : frame.size,
                count: isPCM ? Int(frames) : 1,
                decodeTime: time, presentationTime: time, duration: isPCM ? 1 : frames, isKey: true
            ))
            time += frames
            guard time <= timeLimit else { throw MatroskaError.malformed("its sound runs out of range") }
        }
        // The first block's time is when its first sound after the priming
        // is heard; the priming is what the file says its codec delays by.
        // Core Media takes AAC without a say to be primed by 2112 samples,
        // more than many encoders' 1024, so it is always said.
        let priming = try checkedTime(Double(track.codecDelay) * rate / 1e9)
        // Padding said on the last block, no more than its packet holds:
        // said anywhere else, or at the start (below zero), it is ignored.
        let lastPacket = samples.last.map { $0.duration * Int64($0.count) } ?? 0
        let said = try checkedTime(Double(max(track.frames.last?.discardPadding ?? 0, 0)) * rate / 1e9)
        return TrackPlan(
            kind: .audio, format: format, timescale: timescale, samples: samples,
            start: CMTime(value: start, timescale: timescale), priming: priming, padding: max(min(said, lastPacket - 1), 0)
        )
    }

    /// An MPEG-4 ES descriptor wrapping the AudioSpecificConfig, the magic
    /// cookie Core Audio's AAC decoder takes.
    static func esdsCookie(audioSpecificConfig config: Data) -> Data {
        func descriptor(_ tag: UInt8, _ body: Data) -> Data {
            var data = Data([tag])
            // Sizes are written in four 7-bit groups, as QuickTime does.
            let size = body.count
            data.append(contentsOf: [
                UInt8(0x80 | (size >> 21) & 0x7F), UInt8(0x80 | (size >> 14) & 0x7F),
                UInt8(0x80 | (size >> 7) & 0x7F), UInt8(size & 0x7F),
            ])
            data.append(body)
            return data
        }
        var decoderConfig = Data([0x40, 0x15, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        decoderConfig.append(descriptor(0x05, config))
        var es = Data([0, 0, 0])
        es.append(descriptor(0x04, decoderConfig))
        es.append(descriptor(0x06, Data([0x02])))
        return descriptor(0x03, es)
    }

    // MARK: Writing

    private static func append(
        _ plan: TrackPlan, to movie: AVMutableMovie, source: URL, start: CMTime, appended: (Int) -> Void
    ) throws {
        let trackStart = CMTimeSubtract(plan.start, start)
        // Core Media drops what it takes for a codec's priming from the start
        // of the media, AAC's 2112 samples, whatever the file says, and
        // shows the next sample where the media was placed. A trial track of
        // the first few samples shows how much, since making the whole track
        // only to make it again takes seconds for hours of sound. When that
        // is more than the file's own priming, the track is moved later by
        // the difference, so each sample is heard when the file has it.
        // When it is less (Opus, whose pre-skip Core Media doesn't drop),
        // the rest of the priming is left out of the track's media instead,
        // since moving the track earlier would start it before the file.
        var trial = plan
        trial.samples = Array(plan.samples.prefix(trialSampleCount))
        trial.padding = 0
        let (trialTrack, skipped) = try addTrack(trial, to: movie, source: source, at: trackStart)
        movie.removeTrack(trialTrack)
        let correction = CMTimeSubtract(skipped, CMTime(value: plan.priming, timescale: plan.timescale))
        if correction >= .zero {
            _ = try addTrack(plan, to: movie, source: source, at: CMTimeAdd(trackStart, correction), appended: appended)
        } else {
            _ = try addTrack(plan, to: movie, source: source, at: trackStart, dropping: CMTimeAbsoluteValue(correction), appended: appended)
        }
    }

    /// Enough samples to cover any priming Core Media skips (AAC's 2112
    /// samples are three packets) and a video's reordered first frames.
    private static let trialSampleCount = 64

    /// How many samples go in between progress reports.
    private static let reportInterval = 4096

    /// Adds the plan's track with its media placed from `trackStart`, less
    /// `dropping` of the media's start, and returns it with how much of the
    /// media's start Core Media skipped. `appended` is told how many
    /// samples went in, every few thousand.
    private static func addTrack(
        _ plan: TrackPlan, to movie: AVMutableMovie, source: URL, at trackStart: CMTime,
        dropping: CMTime = .zero, appended: (Int) -> Void = { _ in }
    ) throws -> (AVMutableMovieTrack, skipped: CMTime) {
        let mediaType: AVMediaType = plan.kind == .video ? .video : .audio
        guard let track = movie.addMutableTrack(withMediaType: mediaType, copySettingsFrom: nil) else {
            throw MatroskaError.unsupported("a movie track couldn't be made")
        }
        track.timescale = plan.timescale

        // Decode times start at zero or later in the media; the track's
        // edit then shows the media from its first shown frame, placed
        // where it starts relative to the file's earliest track.
        let shift = max(0, -(plan.samples.first?.decodeTime ?? 0))
        for (position, sample) in plan.samples.enumerated() {
            let buffer = try sampleBuffer(for: sample, plan: plan, shift: shift, source: source)
            try track.append(buffer, decodeTime: nil, presentationTime: nil)
            if (position + 1) % reportInterval == 0 {
                try Task.checkCancellation()
                appended(reportInterval)
            }
        }
        appended(plan.samples.count % reportInterval)

        guard let first = plan.samples.map(\.presentationTime).min(),
              let last = plan.samples.map({ $0.presentationTime + $0.duration * Int64($0.count) }).max()
        else { return (track, .zero) }
        let whole = CMTimeRange(
            start: CMTime(value: first + shift, timescale: plan.timescale),
            duration: CMTime(value: last - plan.padding - first, timescale: plan.timescale)
        )
        let mediaRange = CMTimeRange(start: CMTimeAdd(whole.start, dropping), end: CMTimeRangeGetEnd(whole))
        guard mediaRange.duration > .zero,
              track.insertMediaTimeRange(mediaRange, into: CMTimeRange(start: trackStart, duration: mediaRange.duration))
        else {
            throw MatroskaError.unsupported("a track's frames couldn't be placed")
        }
        let shown = track.segments.first { !$0.isEmpty }?.timeMapping.source.start
        return (track, shown.map { CMTimeSubtract($0, mediaRange.start) } ?? .zero)
    }

    private static func sampleBuffer(
        for sample: TrackPlan.Sample, plan: TrackPlan, shift: Int64, source: URL
    ) throws -> CMSampleBuffer {
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: sample.duration, timescale: plan.timescale),
            presentationTimeStamp: CMTime(value: sample.presentationTime + shift, timescale: plan.timescale),
            decodeTimeStamp: CMTime(value: sample.decodeTime + shift, timescale: plan.timescale)
        )
        var size = sample.size
        var buffer: CMSampleBuffer?
        let status = CMSampleBufferCreate(
            allocator: nil, dataBuffer: nil, dataReady: true, makeDataReadyCallback: nil, refcon: nil,
            formatDescription: plan.format, sampleCount: sample.count,
            sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &buffer
        )
        guard status == noErr, let buffer else { throw MatroskaError.unsupported("a frame couldn't be referenced (\(status))") }
        CMSetAttachment(buffer, key: kCMSampleBufferAttachmentKey_SampleReferenceURL, value: source as CFURL,
                        attachmentMode: kCMAttachmentMode_ShouldPropagate)
        CMSetAttachment(buffer, key: kCMSampleBufferAttachmentKey_SampleReferenceByteOffset,
                        value: NSNumber(value: sample.offset), attachmentMode: kCMAttachmentMode_ShouldPropagate)
        if !sample.isKey || sample.isOpenKey,
           let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: true) as? [NSMutableDictionary] {
            attachments.first?[kCMSampleAttachmentKey_NotSync] = true
            if sample.isOpenKey { attachments.first?[kCMSampleAttachmentKey_PartialSync] = true }
        }
        return buffer
    }
}

/// A FLAC stream's configuration, from the Matroska track's private data:
/// "fLaC" followed by the stream's metadata blocks.
struct FLACConfiguration {
    var minimumBlockSize: UInt16
    var maximumBlockSize: UInt16
    var bitsPerSample: Int
    /// The metadata blocks, the last one marked last, as an MP4 'dfLa' box
    /// carries them.
    var blocks: Data

    init?(codecPrivate data: Data) {
        let bytes = [UInt8](data)
        // The cookie's box gives its size in 32 bits.
        guard bytes.count >= 4 + 4 + 34, bytes.count < Int(UInt32.max / 2), bytes[0...3] == [0x66, 0x4C, 0x61, 0x43] else { return nil }
        var position = 4
        var blocks = Data()
        var streamInfo: [UInt8]?
        while position + 4 <= bytes.count {
            let type = bytes[position] & 0x7F
            let length = Int(bytes[position + 1]) << 16 | Int(bytes[position + 2]) << 8 | Int(bytes[position + 3])
            guard position + 4 + length <= bytes.count else { break }
            let body = Array(bytes[(position + 4)..<(position + 4 + length)])
            if type == 0 { streamInfo = body }
            let isLast = position + 4 + length >= bytes.count
            blocks.append((isLast ? 0x80 : 0) | type)
            blocks.append(contentsOf: bytes[(position + 1)...(position + 3)])
            blocks.append(contentsOf: body)
            position += 4 + length
        }
        guard let info = streamInfo, info.count >= 18 else { return nil }
        minimumBlockSize = UInt16(info[0]) << 8 | UInt16(info[1])
        maximumBlockSize = UInt16(info[2]) << 8 | UInt16(info[3])
        bitsPerSample = Int((info[12] & 0x01) << 4 | info[13] >> 4) + 1
        self.blocks = blocks
    }

    /// Core Audio's FLAC decoder takes a 'dfLa' box as its magic cookie.
    var cookie: Data {
        var body = Data([0, 0, 0, 0])
        body.append(blocks)
        var box = withUnsafeBytes(of: UInt32(8 + body.count).bigEndian) { Data($0) }
        box.append(contentsOf: Array("dfLa".utf8))
        box.append(body)
        return box
    }

    var formatFlags: AudioFormatFlags {
        switch bitsPerSample {
        case 16: kAppleLosslessFormatFlag_16BitSourceData
        case 20: kAppleLosslessFormatFlag_20BitSourceData
        case 24: kAppleLosslessFormatFlag_24BitSourceData
        case 32: kAppleLosslessFormatFlag_32BitSourceData
        default: 0
        }
    }

    /// How many samples a FLAC frame holds, from its header; nil when the
    /// header can't be read.
    static func blockSize(of frame: Data.SubSequence) -> Int? {
        let bytes = Array(frame.prefix(16))
        guard bytes.count >= 5, bytes[0] == 0xFF, bytes[1] & 0xFE == 0xF8 else { return nil }
        let code = Int(bytes[2] >> 4)
        switch code {
        case 1: return 192
        case 2...5: return 576 << (code - 2)
        case 8...15: return 256 << (code - 8)
        case 6, 7:
            // The frame or sample number, UTF-8 coded, comes first: one
            // byte below 0x80, otherwise as many bytes as the lead byte has
            // leading one bits (2 to 7). A continuation byte (10xxxxxx) or
            // 0xFF can't lead, so the header can't be read.
            let lead = bytes[4]
            let numberLength = lead < 0x80 ? 1 : (~lead).leadingZeroBitCount
            guard lead < 0x80 || (2...7).contains(numberLength) else { return nil }
            let at = 4 + numberLength
            guard at + (code == 6 ? 1 : 2) <= bytes.count else { return nil }
            return code == 6 ? Int(bytes[at]) + 1 : (Int(bytes[at]) << 8 | Int(bytes[at + 1])) + 1
        default: return nil
        }
    }
}

/// What an Opus stream's packets and header say (RFC 6716 and RFC 7845).
enum OpusPacket {
    /// The rate Opus is decoded at, and its lengths counted in.
    static let sampleRate = 48_000.0

    /// How many samples at 48 kHz a packet holds, from its first byte (the
    /// TOC: its configuration gives each frame's length, its last two bits
    /// how many frames there are, and for an arbitrary number, the second
    /// byte); nil when the packet can't hold what it says, or says more
    /// than the 120 ms a packet may.
    static func samples(in packet: Data.SubSequence) -> Int64? {
        guard let toc = packet.first else { return nil }
        let configuration = Int(toc >> 3)
        let frameLength: Int64 = switch configuration {
        // SILK: 10, 20, 40 or 60 ms.
        case 0...11: [480, 960, 1_920, 2_880][configuration % 4]
        // Hybrid: 10 or 20 ms.
        case 12...15: [480, 960][configuration % 2]
        // CELT: 2.5, 5, 10 or 20 ms.
        default: [120, 240, 480, 960][configuration % 4]
        }
        let frames: Int64
        switch toc & 0x03 {
        case 0: frames = 1
        case 1, 2: frames = 2
        default:
            guard packet.count >= 2 else { return nil }
            frames = Int64(packet[packet.startIndex + 1] & 0x3F)
        }
        let samples = frames * frameLength
        guard frames > 0, samples <= 5_760 else { return nil }
        return samples
    }

    /// The channel count of an OpusHead ("OpusHead", then its version,
    /// channel count, pre-skip, input rate, gain and channel mapping); nil
    /// when it isn't one a decoder takes: a version past 0.x (1.0 would be
    /// another format), no channels, or a mapping other than the default
    /// without its table of every channel.
    static func channelCount(inHead head: Data) -> UInt32? {
        let bytes = [UInt8](head.prefix(21 + 255))
        guard bytes.count >= 19, bytes[0..<8].elementsEqual("OpusHead".utf8), bytes[8] >> 4 == 0, bytes[9] > 0 else {
            return nil
        }
        let channels = Int(bytes[9])
        guard bytes[18] == 0 || bytes.count >= 21 + channels else { return nil }
        return UInt32(channels)
    }
}

private extension Optional where Wrapped == Data {
    func withUnsafeBytesIfPresent<Result>(_ body: (UnsafeRawPointer?, Int) -> Result) -> Result {
        guard let data = self else { return body(nil, 0) }
        return data.withUnsafeBytes { body($0.baseAddress, $0.count) }
    }
}
