import AVFoundation
import CoreMedia
import Foundation

/// The mix as exports read it, without audio taps (F131,
/// code-review-notes.md): AudioToolbox crashes when an offline tap's
/// `process` is held long enough with two or more tapped tracks, and with
/// one ends the read early, silent, saying it completed; the app can't fix
/// either. Here each composition audio track is read by an
/// `AVAssetReaderTrackOutput` of its own, at the track's time-pitch
/// algorithm, all from one reader, mixed by the same code its tap runs in
/// playback (`AudioLevelTap.Offline`: volumes, pans, fades, sound
/// effects) on the reading thread, and the tracks summed here, a mono track
/// on both sides, to the composition's length. Nothing here has a
/// deadline, so a slow effect makes the read slower, never wrong.
///
/// A track whose output stops short of its sound's end fails the read,
/// rather than leave the rest of it silent in a file.
///
/// AVFoundation now and then never hands over the next buffer (F249). Such
/// a read is left behind (`ReaderPull`) and started over with a new reader,
/// and fails if that stalls too.
///
/// `TapFreeMixProbe` compares it with the taps' mix.
struct TapFreeMix: @unchecked Sendable {
    struct Track {
        let entry: ComposedAudioTrack
        /// What is read for it: the entry's own track, or the one in its
        /// place in `asset`.
        let reading: AVAssetTrack
        /// How many channels it is read in: one for a mono source, else two.
        let channels: Int
        /// Where its sound ends, in the composition's seconds.
        let soundEnd: Double
    }

    let composed: ComposedTimeline
    /// What is read: the timeline's composition, or a copy whose retimed
    /// sound is drained past its end (`RetimedSoundFlush.drainedPastEnd`).
    let asset: AVComposition
    let curves: MixCurves
    let tracks: [Track]
    let sampleRate: Double

    /// How long a buffer may take before the read counts as stalled: far
    /// longer than one takes, a sleeping disk's waking included.
    var patience = Duration.seconds(30)
    /// Reads a buffer; tests stand in for a stalled one with it.
    var copy: ReaderPull.Copy = { $0.copyNextSampleBuffer() }

    /// How many times a read that stalls is begun in all.
    static let tries = 3

    /// How many frames the taps' code is handed at a time, as a tap is
    /// offline.
    static let slice = 512

    /// How far short of its sound's end a track may stop, in seconds: less
    /// than a buffer.
    static let tolerance = 0.05

    /// What a read did besides mixing.
    struct Report: Sendable {
        var frames = 0
        /// Buffers that started later than the last one ended, the gap
        /// filled with silence, and frames of those that started earlier,
        /// dropped.
        var gaps = 0
        var overlappingFrames = 0
        /// How many times it stalled and was started over.
        var retries = 0
    }

    /// `drainsPastEnd` is only turned off by `ExportSoundStallProbe`, to
    /// see what it is for.
    static func prepare(
        _ composed: ComposedTimeline, curves: MixCurves, sampleRate: Double, drainsPastEnd: Bool = true
    ) async throws -> TapFreeMix {
        var tracks: [Track] = []
        let copy = drainsPastEnd ? try await RetimedSoundFlush.drainedPastEnd(composed) : nil
        for entry in composed.audioTracks {
            let formats = try await entry.track.load(.formatDescriptions)
            let channels = formats.compactMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mChannelsPerFrame }.max() ?? 2
            tracks.append(Track(
                entry: entry, reading: copy?.track(withTrackID: entry.track.trackID) ?? entry.track,
                channels: channels == 1 ? 1 : 2, soundEnd: soundEnd(of: entry.track, endingAt: entry.soundEnd)
            ))
        }
        return TapFreeMix(composed: composed, asset: copy ?? composed.composition, curves: curves, tracks: tracks, sampleRate: sampleRate)
    }

    /// Where `track`'s sound ends, in the composition's seconds: the end of
    /// its last segment that isn't empty, up to `soundEnd` where what
    /// follows drains its time-pitch stage (`RetimedSoundFlush`) and isn't
    /// its sound. 0 if it has none.
    private static func soundEnd(of track: AVAssetTrack, endingAt soundEnd: CMTime?) -> Double {
        let segments = (track as? AVCompositionTrack)?.segments ?? []
        let last = segments.last { segment in
            guard !segment.isEmpty else { return false }
            guard let soundEnd else { return true }
            return CMTimeCompare(segment.timeMapping.target.start, soundEnd) < 0
        }
        return last.map { CMTimeRangeGetEnd($0.timeMapping.target).seconds } ?? 0
    }

    /// How many frames the mix runs: the composition's length. A track
    /// that ends sooner is silent after, and sound past it (a time-pitch
    /// stage drained past its clip, `RetimedSoundFlush`) isn't the mix's.
    var length: Int { Int((composed.composition.duration.seconds * sampleRate).rounded()) }

    /// Reads the whole mix, handing `deliver` each stretch of up to `chunk`
    /// frames as its left and right channels, its length and its first
    /// frame. Blocks while it reads: call it off Swift's cooperative pool
    /// (`SampleReading.run`). Throws `CancellationError` once `isCancelled`
    /// says so, stalled or not.
    ///
    /// A read that stalls is started over from the beginning, since a
    /// retimed track read from partway isn't the same sound; what was
    /// delivered already isn't again.
    @discardableResult
    func read(
        chunk: Int = 8192, isCancelled: () -> Bool = { false },
        deliver: (UnsafePointer<Float>, UnsafePointer<Float>, Int, Int) throws -> Void
    ) throws -> Report {
        var delivered = 0
        for retries in 0..<Self.tries {
            do {
                var report = try readOnce(chunk: chunk, isCancelled: isCancelled) { left, right, count, start in
                    guard start >= delivered else { return }
                    try deliver(left, right, count, start)
                    delivered = start + count
                }
                report.retries = retries
                return report
            } catch is ReaderPull.Stalled {
                exportLog.error("Reading the mix stalled with \(delivered) of \(length) frames read, try \(retries + 1) of \(Self.tries)")
            }
        }
        throw CompositionError.exportFailed(
            "The sound stopped partway through being read, so the export was given up. Try exporting again."
        )
    }

    /// Reads the whole mix with one reader. Throws `ReaderPull.Stalled`
    /// when a buffer doesn't come within `patience`.
    private func readOnce(
        chunk: Int, isCancelled: () -> Bool, deliver: (UnsafePointer<Float>, UnsafePointer<Float>, Int, Int) throws -> Void
    ) throws -> Report {
        var report = Report()
        let reader = try AVAssetReader(asset: asset)
        let tracks = tracks.map { TrackReader($0, reader: reader, curves: curves, sampleRate: sampleRate) }
        guard reader.startReading() else { throw Self.failure(reader.error) }
        let pull = ReaderPull(reader, patience: patience, copy: copy)
        defer { pull.finish() }
        let left = UnsafeMutablePointer<Float>.allocate(capacity: chunk)
        let right = UnsafeMutablePointer<Float>.allocate(capacity: chunk)
        defer {
            left.deallocate()
            right.deallocate()
        }
        var start = 0
        let total = length
        while start < total {
            if isCancelled() { throw CancellationError() }
            let count = min(chunk, total - start)
            // Each output read up to the same frame in turn, so the reader
            // never holds much of one while another is waited on.
            for track in tracks { try track.fill(through: start + count, by: pull, isCancelled: isCancelled, report: &report) }
            if reader.status == .failed { throw Self.failure(reader.error) }
            if let missing = tracks.lazy.compactMap(\.mix.missingEffect).first {
                throw CompositionError.exportFailed(
                    "\(missing.name) couldn\u{2019}t be started, so the export stopped rather than save the sound without it. Try exporting again."
                )
            }
            left.update(repeating: 0, count: count)
            right.update(repeating: 0, count: count)
            for track in tracks { track.add(from: start, count: count, left: left, right: right) }
            try deliver(left, right, count, start)
            report.frames += count
            start += count
        }
        if reader.status == .failed { throw Self.failure(reader.error) }
        // Each track that ran out must have reached its sound's end, or the
        // mix's if that is sooner.
        let end = Double(total) / sampleRate
        for track in tracks where track.finished {
            let reached = Double(track.reached) / sampleRate
            if reached < min(track.soundEnd, end) - Self.tolerance {
                exportLog.error("A track of the mix stopped at \(reached) s of its sound's \(track.soundEnd) s")
                throw CompositionError.exportFailed(
                    "Some of the sound couldn't be read, so the export stopped rather than save it with silence in it. Try exporting again."
                )
            }
        }
        return report
    }

    static func failure(_ error: Error?) -> Error {
        error ?? CompositionError.exportFailed("The sound couldn't be read.")
    }
}

/// One track read and mixed, its mixed sound held until the mix takes it.
private final class TrackReader {
    let output: AVAssetReaderTrackOutput
    let mix: AudioLevelTap.Offline
    let channels: Int
    let sampleRate: Double
    let soundEnd: Double
    /// The mixed sound not yet taken, each channel's frame `first` at index
    /// `taken`, those before it already gone.
    private var held: [[Float]]
    private var taken = 0
    private var first = 0
    /// The output has nothing more.
    private(set) var finished = false

    /// The furthest frame read: where the held sound ends.
    var reached: Int { first + held[0].count - taken }

    init(_ track: TapFreeMix.Track, reader: AVAssetReader, curves: MixCurves, sampleRate: Double) {
        output = AVAssetReaderTrackOutput(track: track.reading, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: true,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: track.channels,
        ])
        if let pitch = track.entry.pitch { output.audioTimePitchAlgorithm = pitch }
        output.alwaysCopiesSampleData = false
        reader.add(output)
        mix = AudioLevelTap.Offline(track.entry, curves: curves, maxFrames: TapFreeMix.slice)
        channels = track.channels
        self.sampleRate = sampleRate
        soundEnd = track.soundEnd
        held = Array(repeating: [], count: track.channels)
    }

    /// Reads and mixes until its sound reaches `frame`, or it ends.
    func fill(through frame: Int, by pull: ReaderPull, isCancelled: () -> Bool, report: inout TapFreeMix.Report) throws {
        while !finished, reached < frame {
            guard let buffer = try pull.next(from: output, isCancelled: isCancelled) else {
                finished = true
                return
            }
            append(buffer, report: &report)
        }
    }

    private func append(_ buffer: CMSampleBuffer, report: inout TapFreeMix.Report) {
        let frames = CMSampleBufferGetNumSamples(buffer)
        guard frames > 0, let description = CMSampleBufferGetFormatDescription(buffer),
              let format = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee
        else { return }
        let start = CMSampleBufferGetPresentationTimeStamp(buffer)
        var size = 0
        CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            buffer, bufferListSizeNeededOut: &size, bufferListOut: nil, bufferListSize: 0,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: nil
        )
        let raw = UnsafeMutableRawPointer.allocate(byteCount: max(size, MemoryLayout<AudioBufferList>.size), alignment: 16)
        defer { raw.deallocate() }
        let list = raw.assumingMemoryBound(to: AudioBufferList.self)
        var block: CMBlockBuffer?
        guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            buffer, bufferListSizeNeededOut: nil, bufferListOut: list, bufferListSize: size,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment, blockBufferOut: &block
        ) == noErr else { return }
        // Its samples, copied: the taps' code works in place.
        var samples = Array(repeating: [Float](repeating: 0, count: frames), count: channels)
        let source = UnsafeMutableAudioBufferListPointer(list)
        for channel in 0..<min(channels, source.count) {
            guard let data = source[channel].mData?.assumingMemoryBound(to: Float.self) else { continue }
            samples[channel].withUnsafeMutableBufferPointer { $0.baseAddress!.update(from: data, count: frames) }
        }
        // Mixed a slice at a time, each timed from its own first frame.
        let slices = AudioBufferList.allocate(maximumBuffers: channels)
        defer { free(slices.unsafeMutablePointer) }
        var offset = 0
        while offset < frames {
            let count = min(TapFreeMix.slice, frames - offset)
            for channel in 0..<channels {
                samples[channel].withUnsafeMutableBufferPointer { pointer in
                    slices[channel] = AudioBuffer(
                        mNumberChannels: 1, mDataByteSize: UInt32(count * 4), mData: UnsafeMutableRawPointer(pointer.baseAddress! + offset)
                    )
                }
            }
            let at = CMTimeAdd(start, CMTime(value: CMTimeValue(offset), timescale: CMTimeScale(format.mSampleRate)))
            mix.process(slices.unsafeMutablePointer, frames: count, format: format, start: at)
            offset += count
        }
        // Where it goes: a buffer after a gap is put after silence; one
        // that overlaps what is held loses what overlaps.
        let placed = Int((start.seconds * sampleRate).rounded())
        let end = reached
        var skip = 0
        if placed > end {
            report.gaps += 1
            for channel in 0..<channels { held[channel].append(contentsOf: repeatElement(0, count: placed - end)) }
        } else if placed < end {
            skip = min(frames, end - placed)
            report.overlappingFrames += skip
        }
        for channel in 0..<channels { held[channel].append(contentsOf: samples[channel][skip...]) }
    }

    /// Adds its sound from `start` for `count` frames into `left` and
    /// `right`, a single channel into both, and lets go of what is before.
    func add(from start: Int, count: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
        let from = max(start, first), to = min(start + count, reached)
        if from < to {
            let base = taken - first
            held[0].withUnsafeBufferPointer { l in
                held[channels > 1 ? 1 : 0].withUnsafeBufferPointer { r in
                    for frame in from..<to {
                        left[frame - start] += l[base + frame]
                        right[frame - start] += r[base + frame]
                    }
                }
            }
        }
        // Let go of what is taken, moving what is left down once that is
        // more than what is still held.
        let gone = min(max(0, start + count - first), held[0].count - taken)
        guard gone > 0 else { return }
        taken += gone
        first += gone
        if taken > 65536, taken * 2 > held[0].count {
            for channel in 0..<channels { held[channel].removeFirst(taken) }
            taken = 0
        }
    }
}
