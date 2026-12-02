import AVFoundation
import CoreMedia
import Foundation

/// A prototype of reading a composition's mix without audio taps (F131,
/// code-review-notes.md): AudioToolbox crashes when an offline tap's
/// `process` is held long enough, with two or more tapped tracks, and the
/// app can't fix that. Here each audio track is read with an
/// `AVAssetReaderTrackOutput` of its own, at the track's time-pitch
/// algorithm, mixed by the same code its tap runs (`AudioLevelTap.Offline`:
/// volumes, pans, fades, sound effects), on the reading thread, and the
/// tracks summed here, a mono track on both sides.
///
/// Not used by export: what it gives against today's tapped mix, and what
/// it costs, is measured by `TapFreeMixProbe`, for the owner to decide
/// whether exports switch to it.
struct TapFreeMix: @unchecked Sendable {
    struct Track {
        let entry: ComposedAudioTrack
        /// How many channels it is read in: its own, one or two.
        let channels: Int
    }

    let composed: ComposedTimeline
    let curves: MixCurves
    let tracks: [Track]
    let sampleRate: Double

    /// How many frames the taps' code is handed at a time, as a tap is
    /// offline.
    static let slice = 512

    /// What a read did besides mixing, for the comparison.
    struct Report: Sendable {
        var frames = 0
        /// Buffers that started later than the last one ended, the gap
        /// filled with silence, and frames of those that started earlier,
        /// dropped.
        var gaps = 0
        var overlappingFrames = 0
    }

    static func prepare(_ composed: ComposedTimeline, curves: MixCurves, sampleRate: Double) async throws -> TapFreeMix {
        var tracks: [Track] = []
        for entry in composed.audioTracks {
            let formats = try await entry.track.load(.formatDescriptions)
            let channels = formats.compactMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mChannelsPerFrame }.max() ?? 2
            tracks.append(Track(entry: entry, channels: channels == 1 ? 1 : 2))
        }
        return TapFreeMix(composed: composed, curves: curves, tracks: tracks, sampleRate: sampleRate)
    }

    /// How many frames the mix runs: the composition's length. A track
    /// that ends sooner is silent after, and sound past it (a time-pitch
    /// stage drained past its clip, `RetimedSoundFlush`) isn't the mix's.
    var length: Int { Int((composed.composition.duration.seconds * sampleRate).rounded()) }

    /// Reads the whole mix, handing `deliver` each stretch of up to `chunk`
    /// frames as its left and right channels, its length and its first
    /// frame. Blocks while it reads: call it off Swift's cooperative pool
    /// (`SampleReading.run`).
    @discardableResult
    func read(
        chunk: Int = 8192, isCancelled: () -> Bool = { false },
        deliver: (UnsafePointer<Float>, UnsafePointer<Float>, Int, Int) throws -> Void
    ) throws -> Report {
        var report = Report()
        let readers = try tracks.map { try TrackReader($0, composition: composed.composition, curves: curves, sampleRate: sampleRate) }
        defer { for reader in readers { reader.cancel() } }
        let left = UnsafeMutablePointer<Float>.allocate(capacity: chunk)
        let right = UnsafeMutablePointer<Float>.allocate(capacity: chunk)
        defer {
            left.deallocate()
            right.deallocate()
        }
        var start = 0
        let total = self.length
        while start < total {
            if isCancelled() { throw CancellationError() }
            let length = min(chunk, total - start)
            for reader in readers { try reader.fill(through: start + length, report: &report) }
            left.update(repeating: 0, count: length)
            right.update(repeating: 0, count: length)
            for reader in readers { reader.add(from: start, count: length, left: left, right: right) }
            try deliver(left, right, length, start)
            report.frames += length
            start += length
        }
        for reader in readers where reader.failed { throw reader.error ?? CompositionError.exportFailed("A sound track couldn't be read.") }
        return report
    }
}

/// One track read and mixed, its mixed sound held until the mix takes it.
private final class TrackReader {
    let reader: AVAssetReader
    let output: AVAssetReaderTrackOutput
    let mix: AudioLevelTap.Offline
    let channels: Int
    let sampleRate: Double
    /// The mixed sound not yet taken, each channel from frame `first`.
    private var held: [[Float]]
    private var first = 0
    private var finished = false
    private(set) var failed = false
    var error: Error? { reader.error }

    /// Where the held sound ends.
    var end: Int { first + held[0].count }

    init(_ track: TapFreeMix.Track, composition: AVComposition, curves: MixCurves, sampleRate: Double) throws {
        reader = try AVAssetReader(asset: composition)
        output = AVAssetReaderTrackOutput(track: track.entry.track, outputSettings: [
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
        held = Array(repeating: [], count: track.channels)
        guard reader.startReading() else { throw reader.error ?? CompositionError.exportFailed("A sound track couldn't be read.") }
    }

    func cancel() {
        if reader.status == .reading { reader.cancelReading() }
    }

    /// Reads and mixes until its sound reaches `frame`, or it ends.
    func fill(through frame: Int, report: inout TapFreeMix.Report) throws {
        while !finished, end < frame {
            guard let buffer = output.copyNextSampleBuffer() else {
                finished = true
                failed = reader.status == .failed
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
        // Its samples, copied: the taps' code works in place.
        var samples = Array(repeating: [Float](repeating: 0, count: frames), count: channels)
        var size = 0
        CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            buffer, bufferListSizeNeededOut: &size, bufferListOut: nil, bufferListSize: 0,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: nil
        )
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
        defer { raw.deallocate() }
        let list = raw.assumingMemoryBound(to: AudioBufferList.self)
        var block: CMBlockBuffer?
        guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            buffer, bufferListSizeNeededOut: nil, bufferListOut: list, bufferListSize: size,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment, blockBufferOut: &block
        ) == noErr else { return }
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

    /// Adds its sound from `from` for `count` frames into `left` and
    /// `right`, a single channel into both, and lets go of what is before.
    func add(from start: Int, count: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
        let from = max(start, first), to = min(start + count, end)
        if from < to {
            let l = held[0], r = channels > 1 ? held[1] : held[0]
            for frame in from..<to {
                left[frame - start] += l[frame - first]
                right[frame - start] += r[frame - first]
            }
        }
        // Let go of what is taken.
        let taken = min(max(0, start + count - first), held[0].count)
        if taken > 0 {
            for channel in 0..<channels { held[channel].removeFirst(taken) }
            first += taken
        }
    }
}
