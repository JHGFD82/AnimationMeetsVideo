import AVFoundation
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Sound read to be measured has to keep time to the end of a long file:
/// the asset reader's own conversion to a low rate doesn't
/// (code-review-notes.md, F200).
struct DecimatorTests {
    private func run(_ samples: [Float], factor: Int, channels: Int = 1, reach: Int = 16, pieces: Int) -> [Float] {
        let decimator = Decimator(factor: factor, channelCount: channels, reach: reach)
        var out: [Float] = []
        var index = 0
        while index < samples.count {
            let end = min(samples.count, index + pieces * channels)
            samples[index..<end].withUnsafeBufferPointer { decimator.append($0) { out += $0 } }
            index = end
        }
        decimator.finish { out += $0 }
        return out
    }

    @Test(arguments: [(2, 48), (6, 16)], [1, 7, 941, 1_000_000])
    func keepsTimeWhateverThePieces(_ filter: (factor: Int, reach: Int), pieces: Int) throws {
        let factor = filter.factor
        var samples = [Float](repeating: 0, count: 30_001)
        let hits = [0, 2_400, 16_200, 29_994]
        for hit in hits { samples[hit] = 1 }
        let out = run(samples, factor: factor, reach: filter.reach, pieces: pieces)
        #expect(out.count == (samples.count + factor - 1) / factor)
        for hit in hits {
            let around = max(0, hit / factor - 20)..<min(out.count, hit / factor + 21)
            #expect(around.max { out[$0] < out[$1] } == hit / factor)
        }
        #expect(out == run(samples, factor: factor, reach: filter.reach, pieces: 500))
    }

    @Test func keepsLevelsAndDropsWhatFoldsBack() {
        func tone(_ frequency: Double) -> Float {
            let samples = (0..<48_000).map { Float(sin(2 * .pi * frequency * Double($0) / 48_000)) }
            return run(samples, factor: 6, pieces: 1_024)[1_000..<7_000].map(abs).max() ?? 0
        }
        #expect(abs(tone(1_000) - 1) < 0.01)
        #expect(tone(5_000) < 0.001)
    }

    @Test func keepsChannelsApart() {
        let left = (0..<6_000).map { Float($0 % 97) / 97 }, right = (0..<6_000).map { Float($0 % 31) / -31 }
        let both = run(zip(left, right).flatMap { [$0, $1] }, factor: 6, channels: 2, pieces: 333)
        #expect(both.indices.filter { $0 % 2 == 0 }.map { both[$0] } == run(left, factor: 6, pieces: 333))
        #expect(both.indices.filter { $0 % 2 == 1 }.map { both[$0] } == run(right, factor: 6, pieces: 333))
    }

    @Test func oneIsUntouched() {
        #expect(run([0.5, -0.25, 1], factor: 1, pieces: 2) == [0.5, -0.25, 1])
    }

    // MARK: In a video

    private static let seconds = 150, every = 10

    /// A small video, 24 frames a second, with a click every 10 s of its sound.
    private static func writeMovie(to url: URL) async throws {
        let rate = 48_000
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let picture = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: picture, sourcePixelBufferAttributes: nil)
        let sound = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96_000,
        ])
        writer.add(picture)
        writer.add(sound)
        // Little of each at a time, as episodes are muxed.
        writer.movieFragmentInterval = .invalid
        for input in [picture, sound] { input.preferredMediaChunkDuration = CMTime(value: 1, timescale: 25) }
        try #require(writer.startWriting(), "\(String(describing: writer.error))")
        writer.startSession(atSourceTime: .zero)
        var description: CMFormatDescription?
        var format = AudioStreamBasicDescription(
            mSampleRate: Double(rate), mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0
        )
        CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &format, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil,
            formatDescriptionOut: &description
        )
        var pixels: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &pixels)
        let blank = try #require(pixels)
        let length = rate / 24
        func soundBuffer(_ frame: Int) throws -> CMSampleBuffer {
            var samples = [Float](repeating: 0, count: length)
            if frame % (every * 24) == 0, frame > 0 { for index in 0..<96 { samples[index] = 0.9 * Float(cos(Double(index) * 0.2)) } }
            var block: CMBlockBuffer?
            CMBlockBufferCreateWithMemoryBlock(
                allocator: nil, memoryBlock: nil, blockLength: length * 4, blockAllocator: nil, customBlockSource: nil,
                offsetToData: 0, dataLength: length * 4, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
            )
            let data = try #require(block)
            CMBlockBufferReplaceDataBytes(with: samples, blockBuffer: data, offsetIntoDestination: 0, dataLength: length * 4)
            var buffer: CMSampleBuffer?
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(
                allocator: nil, dataBuffer: data, formatDescription: try #require(description), sampleCount: length,
                presentationTimeStamp: CMTime(value: CMTimeValue(frame), timescale: 24), packetDescriptions: nil, sampleBufferOut: &buffer
            )
            return try #require(buffer)
        }
        // Whichever it asks for next: it holds one back until it has enough
        // of the other.
        let count = seconds * 24
        var pictures = 0, sounds = 0
        while pictures < count || sounds < count {
            try await waitUntil("the writer takes more") {
                (pictures < count && picture.isReadyForMoreMediaData) || (sounds < count && sound.isReadyForMoreMediaData)
            }
            if pictures < count, picture.isReadyForMoreMediaData {
                adaptor.append(blank, withPresentationTime: CMTime(value: CMTimeValue(pictures), timescale: 24))
                pictures += 1
                if pictures == count { picture.markAsFinished() }
            }
            if sounds < count, sound.isReadyForMoreMediaData {
                sound.append(try soundBuffer(sounds))
                sounds += 1
                if sounds == count { sound.markAsFinished() }
            }
        }
        await writer.finishWriting()
        try #require(writer.status == .completed, "\(String(describing: writer.error))")
    }

    /// The loudest window within half a second of `second`, as a time.
    private func loudest(_ levels: [Float], near second: Int, perSecond: Double) -> Double {
        let middle = Int(Double(second) * perSecond), reach = Int(perSecond / 2)
        let window = (middle - reach..<min(levels.count, middle + reach)).max { levels[$0] < levels[$1] } ?? 0
        return Double(window) / perSecond
    }

    @Test func aVideosSoundKeepsTime() async throws {
        let url = SceneFixture.tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        try await Self.writeMovie(to: url)
        let last = Self.seconds - Self.every

        let waveform = try await Waveform.read(url: url)
        #expect(abs(loudest(waveform.peaks, near: last, perSecond: Waveform.peaksPerSecond) - Double(last)) <= 0.0051)

        let envelope = try #require(try await ReferenceCapture.audioEnvelope(url: url))
        #expect(envelope.keepsTime)
        #expect(abs(loudest(envelope.levels.map(Float.init), near: last, perSecond: 100) - Double(last)) < 0.001)

        // One saved before compares with one measured as it was.
        let before = try #require(try await ReferenceCapture.audioEnvelope(url: url, keepsTime: false))
        #expect(!before.keepsTime)
        #expect(try AudioEnvelope(decoding: before.encoded()) == before)
        #expect(try AudioEnvelope(decoding: envelope.encoded()) == envelope)
    }
}
