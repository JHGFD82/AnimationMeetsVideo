import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Importing Opus sound: from Ogg (`.opus`) and MPEG-4, which AVFoundation
/// reads, and from Matroska and WebM, read through a reference movie (see
/// docs/matroska.md). Each is heard from its first sample to its last,
/// the encoder's priming and padding dropped.
@Suite(.serialized) struct OpusImportTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "amv-opus-import-\(UUID().uuidString)")

    /// A second of a 440 Hz tone at 0.25, from its first sample, in stereo.
    private static let length: Int64 = 48_000

    private func toneStream() async throws -> OpusFixture.Stream {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: OpusFixture.sampleRate, channels: 2))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Self.length)))
        buffer.frameLength = AVAudioFrameCount(Self.length)
        for channel in 0..<2 {
            for frame in 0..<Int(Self.length) {
                buffer.floatChannelData![channel][frame] = Float(0.25 * sin(2 * .pi * 440 * Double(frame) / OpusFixture.sampleRate))
            }
        }
        return try await OpusFixture.encode(buffer)
    }

    private func write(_ data: Data, as name: String) throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appending(path: name)
        try data.write(to: url)
        return url
    }

    /// How many samples the file decodes to as the app reads it, and the
    /// first that is heard.
    private func decoded(_ url: URL) async throws -> (count: Int, firstHeard: Int?) {
        let asset = AVURLAsset(url: MediaFile.readableURL(for: url))
        let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1,
        ])
        reader.add(output)
        try #require(reader.startReading())
        var samples: [Float] = []
        try await OffPool.run {
            while let buffer = output.copyNextSampleBuffer() {
                guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
                var chunk = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
                _ = chunk.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
                samples += chunk
            }
        }
        try #require(reader.status == .completed, "\(String(describing: reader.error))")
        return (samples.count, samples.firstIndex { abs($0) > 0.005 })
    }

    @Test func anOggOpusFileImportsAsSoundOfItsLength() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try write(OpusFixture.ogg(try await toneStream()), as: "Tone.opus")

        let clip = try await MediaImporter.importClip(at: url, packageURL: nil)

        #expect(clip.kind == .audio)
        #expect(clip.codecName == "Opus")
        #expect(clip.hasAudio)
        #expect(abs(clip.duration.seconds - 1) < 0.001)
        let (count, firstHeard) = try await decoded(url)
        #expect(count == Int(Self.length))
        // The tone's second sample is the first above the threshold.
        #expect(try #require(firstHeard) <= 2)
    }

    @Test(arguments: ["Tone.webm", "Tone.mka"])
    func aMatroskaOpusFileImportsThroughItsMovie(_ name: String) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let stream = try await toneStream()
        // Core Audio's encoder primes by 312 samples and pads the last
        // packet, which the movie drops at either end.
        #expect(stream.preSkip > 0)
        #expect(stream.decodedLength > stream.preSkip + Self.length)
        let url = try write(OpusFixture.matroska(stream), as: name)
        let package = root.appending(path: "Project.amv")
        try ProjectStore.preparePackage(at: package)

        let clip = try await MediaImporter.importClip(at: url, packageURL: package)

        #expect(clip.url == url)
        #expect(clip.kind == .audio)
        #expect(clip.codecName == "Opus")
        #expect(abs(clip.duration.seconds - 1) < 0.000_1)
        #expect(MediaFile.readableURL(for: url) != url)
        let (count, firstHeard) = try await decoded(url)
        #expect(count == Int(Self.length))
        #expect(try #require(firstHeard) <= 2)
    }
}

@Suite struct OpusPacketTests {
    @Test func readsHowLongAPacketIsFromItsFirstByte() {
        // CELT 20 ms, one frame and two.
        #expect(OpusPacket.samples(in: Data([0xF8])[...]) == 960)
        #expect(OpusPacket.samples(in: Data([0xF9, 0])[...]) == 1_920)
        #expect(OpusPacket.samples(in: Data([0xFA, 0])[...]) == 1_920)
        // CELT 2.5 ms; hybrid 20 ms; SILK 60 ms.
        #expect(OpusPacket.samples(in: Data([0x80])[...]) == 120)
        #expect(OpusPacket.samples(in: Data([0x68])[...]) == 960)
        #expect(OpusPacket.samples(in: Data([0x18])[...]) == 2_880)
        // SILK 10 ms, six frames counted in the second byte.
        #expect(OpusPacket.samples(in: Data([0x03, 0x06])[...]) == 2_880)
        #expect(OpusPacket.samples(in: Data([0x03, 0x86])[...]) == 2_880)
    }

    @Test func refusesPacketsThatCantHoldWhatTheySay() {
        #expect(OpusPacket.samples(in: Data()[...]) == nil)
        // A count of frames with no byte to say it, or none.
        #expect(OpusPacket.samples(in: Data([0x03])[...]) == nil)
        #expect(OpusPacket.samples(in: Data([0x03, 0x00])[...]) == nil)
        // Three 60 ms frames: more than the 120 ms a packet may hold.
        #expect(OpusPacket.samples(in: Data([0x1B, 0x03])[...]) == nil)
    }

    @Test func readsTheChannelCountOfAHeadItCanDecode() {
        let head = OpusFixture.head(channels: 2, preSkip: 312)
        #expect(OpusPacket.channelCount(inHead: head) == 2)
        #expect(OpusPacket.channelCount(inHead: head.prefix(18)) == nil)
        var other = head
        other[0] = UInt8(ascii: "o")
        #expect(OpusPacket.channelCount(inHead: other) == nil)
        // Version 1.0 and on are another format.
        var later = head
        later[8] = 0x10
        #expect(OpusPacket.channelCount(inHead: later) == nil)
        // A mapping other than the default needs its table.
        var mapped = head
        mapped[18] = 1
        #expect(OpusPacket.channelCount(inHead: mapped) == nil)
        mapped.append(contentsOf: [1, 1, 0, 1])
        #expect(OpusPacket.channelCount(inHead: mapped) == 2)
    }
}
