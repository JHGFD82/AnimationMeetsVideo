import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Opus sound in the containers it is mostly found in, made in the tests
/// without ffmpeg: Core Audio encodes it, into CAF, which is all it writes
/// Opus in besides MPEG-4, and its packets are put as they are into an Ogg
/// (`.opus`) or audio-only Matroska file.
enum OpusFixture {
    static let sampleRate = 48_000.0

    /// An encoded stream: its packets in order, the encoder's priming (the
    /// pre-skip) and how many samples of sound it holds after that.
    struct Stream {
        var packets: [Data]
        var channels: Int
        var preSkip: Int64
        var length: Int64

        /// How many samples the packets decode to, priming and padding too.
        var decodedLength: Int64 {
            packets.reduce(0) { $0 + (OpusPacket.samples(in: $1[...]) ?? 0) }
        }
    }

    /// Encodes `buffer` (48 kHz) as Opus and reads its packets back.
    static func encode(_ buffer: AVAudioPCMBuffer) async throws -> Stream {
        let channels = Int(buffer.format.channelCount)
        let url = FileManager.default.temporaryDirectory.appending(path: "amv-opus-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatOpus, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels]
        // Closed, and so finished, before it is read.
        try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false).write(from: buffer)

        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        try #require(reader.startReading())
        var packets: [Data] = []
        var preSkip: Int64 = 0
        try await OffPool.run {
            while let sampleBuffer = output.copyNextSampleBuffer() {
                if packets.isEmpty, let trim = CMGetAttachment(
                    sampleBuffer, key: kCMSampleBufferAttachmentKey_TrimDurationAtStart, attachmentModeOut: nil
                ) as? NSDictionary {
                    preSkip = Int64((CMTimeMakeFromDictionary(trim as CFDictionary).seconds * sampleRate).rounded())
                }
                packets += try MatroskaFixture.packets(of: sampleBuffer).map(\.data)
            }
        }
        try #require(reader.status == .completed, "\(String(describing: reader.error))")
        return Stream(packets: packets, channels: channels, preSkip: preSkip, length: Int64(buffer.frameLength))
    }

    /// An OpusHead (RFC 7845): version 1, the channel count, the pre-skip,
    /// the input rate, no gain and the default channel mapping. What Ogg
    /// starts with, and Matroska keeps as the track's private data.
    static func head(channels: Int, preSkip: Int64) -> Data {
        var head = Data("OpusHead".utf8)
        head.append(contentsOf: [1, UInt8(channels)])
        head.append(contentsOf: withUnsafeBytes(of: UInt16(preSkip).littleEndian) { Array($0) })
        head.append(contentsOf: withUnsafeBytes(of: UInt32(sampleRate).littleEndian) { Array($0) })
        head.append(contentsOf: [0, 0, 0])
        return head
    }

    // MARK: Ogg

    /// The stream as an Ogg Opus file (RFC 7845): the OpusHead and OpusTags
    /// on pages of their own, then a packet to a page, each page's granule
    /// position the samples decoded by its end, the last one's cut to the
    /// sound's end, which drops the encoder's padding.
    static func ogg(_ stream: Stream) -> Data {
        var tags = Data("OpusTags".utf8)
        let vendor = Data("AnimationMeetsVideo tests".utf8)
        tags.append(contentsOf: withUnsafeBytes(of: UInt32(vendor.count).littleEndian) { Array($0) })
        tags.append(vendor)
        tags.append(contentsOf: [0, 0, 0, 0])

        var file = Data()
        var sequence: UInt32 = 0
        func page(_ packet: Data, granule: Int64, flags: UInt8) {
            file.append(oggPage(packet, granule: granule, sequence: sequence, flags: flags))
            sequence += 1
        }
        page(head(channels: stream.channels, preSkip: stream.preSkip), granule: 0, flags: 0x02)
        page(tags, granule: 0, flags: 0)
        var decoded: Int64 = 0
        for (position, packet) in stream.packets.enumerated() {
            decoded += OpusPacket.samples(in: packet[...]) ?? 0
            let isLast = position == stream.packets.count - 1
            page(packet, granule: isLast ? stream.preSkip + stream.length : decoded, flags: isLast ? 0x04 : 0)
        }
        return file
    }

    private static func oggPage(_ packet: Data, granule: Int64, sequence: UInt32, flags: UInt8) -> Data {
        // The packet in 255-byte segments, ended by one shorter.
        var segments = [UInt8](repeating: 255, count: packet.count / 255)
        segments.append(UInt8(packet.count % 255))
        var page = Data("OggS".utf8)
        page.append(contentsOf: [0, flags])
        page.append(contentsOf: withUnsafeBytes(of: granule.littleEndian) { Array($0) })
        page.append(contentsOf: withUnsafeBytes(of: UInt32(1).littleEndian) { Array($0) }) // Serial number.
        page.append(contentsOf: withUnsafeBytes(of: sequence.littleEndian) { Array($0) })
        let checksumAt = page.count
        page.append(contentsOf: [0, 0, 0, 0])
        page.append(UInt8(segments.count))
        page.append(contentsOf: segments)
        page.append(packet)
        let checksum = oggCRC(page)
        page.replaceSubrange(checksumAt..<(checksumAt + 4), with: withUnsafeBytes(of: checksum.littleEndian) { Array($0) })
        return page
    }

    /// Ogg's CRC-32: polynomial 0x04C11DB7, not reflected, starting at 0.
    private static func oggCRC(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0
        for byte in data {
            crc ^= UInt32(byte) << 24
            for _ in 0..<8 { crc = crc & 0x8000_0000 != 0 ? crc << 1 ^ 0x04C1_1DB7 : crc << 1 }
        }
        return crc
    }

    // MARK: Matroska

    /// The stream as an audio-only Matroska file, as ffmpeg and mkvmerge
    /// write one: the pre-skip as CodecDelay, the first block at 0, a
    /// cluster a second, and the last packet in a BlockGroup whose
    /// DiscardPadding drops the encoder's padding.
    static func matroska(_ stream: Stream) -> Data {
        let nanoseconds = { (samples: Int64) in UInt64((Double(samples) / sampleRate * 1e9).rounded()) }
        let track = EBMLWriter.element(0xAE, [
            EBMLWriter.unsigned(0xD7, 1), EBMLWriter.unsigned(0x83, 2),
            EBMLWriter.string(0x86, "A_OPUS"),
            EBMLWriter.element(0x63A2, head(channels: stream.channels, preSkip: stream.preSkip)),
            EBMLWriter.unsigned(0x56AA, nanoseconds(stream.preSkip)),
            EBMLWriter.element(0xE1, [EBMLWriter.float(0xB5, sampleRate), EBMLWriter.unsigned(0x9F, UInt64(stream.channels))]),
        ])
        let padding = stream.decodedLength - stream.preSkip - stream.length

        var clusters = Data()
        var body = Data()
        var clusterStart: Int64 = 0
        var decoded: Int64 = 0
        for (position, packet) in stream.packets.enumerated() {
            let milliseconds = Int64((Double(decoded) / sampleRate * 1_000).rounded())
            if body.isEmpty || milliseconds - clusterStart >= 1_000 {
                if !body.isEmpty { clusters.append(EBMLWriter.element(0x1F43B675, body)) }
                clusterStart = milliseconds
                body = EBMLWriter.unsigned(0xE7, UInt64(clusterStart))
            }
            let relative = UInt16(milliseconds - clusterStart)
            var block = Data([0x81, UInt8(relative >> 8), UInt8(relative & 0xFF)])
            if position == stream.packets.count - 1, padding > 0 {
                block.append(0)
                block.append(packet)
                body.append(EBMLWriter.element(0xA0, [
                    EBMLWriter.element(0xA1, block), EBMLWriter.signed(0x75A2, Int64(nanoseconds(padding))),
                ]))
            } else {
                block.append(0x80) // A keyframe.
                block.append(packet)
                body.append(EBMLWriter.element(0xA3, block))
            }
            decoded += OpusPacket.samples(in: packet[...]) ?? 0
        }
        clusters.append(EBMLWriter.element(0x1F43B675, body))

        var segment = EBMLWriter.element(0x1549A966, [
            EBMLWriter.unsigned(0x2AD7B1, 1_000_000),
            EBMLWriter.float(0x4489, Double(stream.length) / sampleRate * 1_000),
        ])
        segment.append(EBMLWriter.element(0x1654AE6B, track))
        segment.append(clusters)
        var file = EBMLWriter.element(0x1A45DFA3, [EBMLWriter.string(0x4282, "webm"), EBMLWriter.unsigned(0x4287, 4)])
        file.append(EBMLWriter.element(0x18538067, segment))
        return file
    }
}
