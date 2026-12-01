import AVFoundation
import Foundation

/// Decoded copies of compressed sound, which a clip played faster than its
/// source reads instead of the file. Sped up, sound that has to be decoded
/// as it is read (AAC, ALAC, Opus, AC-3...) stalls an offline read of the
/// composition for good, from a speed that falls with the file's sample
/// rate: an export of 8 kHz AAC from about 5.5 times, of 48 kHz AAC
/// keeping its pitch from about 25 times, changing it or not. Played, it
/// doesn't stall but goes silent after a buffer, from about 19 times at
/// any rate, with the clock running on. Linear PCM did neither, at any
/// speed or rate tried (F147 in code-review-notes.md,
/// `scripts/retimed-stall-repro.swift`). Since where it stalls moves with
/// the file and the time-pitch algorithm, any speed-up plays from a copy,
/// not only those above a measured speed.
///
/// A copy is the whole file's sound, decoded once and kept beside the
/// stereo copies (`StereoProxies.folder`), named for the file's path, size
/// and modification date, so a changed file gets a new one. It is 24-bit
/// linear PCM in CAF, at the file's own rate, with its channels and their
/// layout, timed like the source's sound: silence fills in before a sound
/// track that starts late, so file times mean the same in both.
enum DecodedSoundCopies {
    /// The copy's track info for `info`'s file, made first if need be. Nil
    /// when the file's sound is already linear PCM or the file can't be
    /// looked at.
    static func decoded(for info: MediaTrackInfo) async throws -> MediaTrackInfo? {
        guard !info.audioIsLinearPCM, let track = info.audio else { return nil }
        guard let name = cacheName(for: info.asset.url) else { return nil }
        let destination = StereoProxies.folder.appending(path: name)
        if !FileManager.default.fileExists(atPath: destination.path) {
            let source = HandedOver(value: (info.asset, track, info.audioRange))
            try await SampleReading.run { isCancelled in
                let (asset, track, range) = source.value
                try write(asset: asset, track: track, range: range, to: destination, isCancelled: isCancelled)
            }
        }
        return try await MediaTrackCache.shared.info(for: destination)
    }

    /// Whether a placement of `info`'s sound plays any of it faster than
    /// its source, so it plays from a decoded copy when compressed.
    static func playsFaster(_ placement: Placement, within range: CMTimeRange) -> Bool {
        placement.pieces.contains { piece in
            guard let (file, _, length) = piece.within(range) else { return false }
            return file.duration.seconds > length.seconds * (1 + 1e-6)
        }
    }

    /// The copy's file name: a hash of the path, size and modification
    /// date. Nil when the file can't be looked at.
    static func cacheName(for url: URL) -> String? {
        FileStamp.cacheDigest(for: url).map { "\($0)-decoded.caf" }
    }

    /// Reads the track decoded to interleaved float and writes it as 24-bit
    /// CAF, after silence for the track's late start, into a temporary file
    /// that is moved into place when done, so a copy half made is never
    /// used.
    private static func write(
        asset: AVURLAsset, track: AVAssetTrack, range: CMTimeRange, to destination: URL, isCancelled: @Sendable () -> Bool
    ) throws {
        func failed(_ why: String) -> Error { CompositionError.exportFailed("A compressed sound couldn\u{2019}t be decoded: \(why).") }
        let reader = try AVAssetReader(asset: asset)
        // At the track's own rate and channels.
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? failed("it can\u{2019}t be read") }

        try FileManager.default.createDirectory(at: StereoProxies.folder, withIntermediateDirectories: true)
        let temporary = StereoProxies.folder.appending(path: "\(UUID().uuidString).partial.caf")
        defer { try? FileManager.default.removeItem(at: temporary) }
        var file: AVAudioFile?

        while let sample = output.copyNextSampleBuffer() {
            if isCancelled() {
                reader.cancelReading()
                throw CancellationError()
            }
            let frames = CMSampleBufferGetNumSamples(sample)
            guard frames > 0, let description = CMSampleBufferGetFormatDescription(sample) else { continue }
            if file == nil {
                let format = AVAudioFormat(cmAudioFormatDescription: description)
                var settings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate,
                    AVNumberOfChannelsKey: format.channelCount, AVLinearPCMBitDepthKey: 24,
                    AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
                ]
                // Past stereo the layout says which channel is which, so the
                // mix places them as it did the file's.
                if format.channelCount > 2, let layout = format.channelLayout {
                    let descriptions = max(1, Int(layout.layout.pointee.mNumberChannelDescriptions))
                    let size = MemoryLayout<AudioChannelLayout>.size + (descriptions - 1) * MemoryLayout<AudioChannelDescription>.size
                    settings[AVChannelLayoutKey] = Data(bytes: layout.layout, count: size)
                }
                let opened = try AVAudioFile(forWriting: temporary, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: true)
                guard opened.processingFormat.streamDescription.pointee.mBytesPerFrame
                    == format.streamDescription.pointee.mBytesPerFrame else { throw failed("its decoded frames don\u{2019}t fit the copy") }
                file = opened
                // The track's late start, as silence.
                let lead = Int((range.start.seconds * format.sampleRate).rounded())
                if lead > 0 { try appendSilence(lead, to: opened) }
            }
            guard let file, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(frames)) else { continue }
            buffer.frameLength = AVAudioFrameCount(frames)
            let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList)
            guard status == noErr else { throw failed("error \(status)") }
            try file.write(from: buffer)
        }
        if reader.status == .failed { throw reader.error ?? failed("its read failed") }
        guard file != nil else { throw failed("it has no sound") }
        file = nil
        // Another build may have made the same copy meanwhile; either is
        // the same.
        if !FileManager.default.fileExists(atPath: destination.path) {
            try? FileManager.default.moveItem(at: temporary, to: destination)
        }
    }

    private static func appendSilence(_ count: Int, to file: AVAudioFile) throws {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 8192) else { return }
        var left = count
        while left > 0 {
            let frames = min(Int(buffer.frameCapacity), left)
            buffer.frameLength = AVAudioFrameCount(frames)
            let list = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
            for audio in list { memset(audio.mData, 0, Int(audio.mDataByteSize)) }
            try file.write(from: buffer)
            left -= frames
        }
    }
}
