import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Buffers read through the system's async provider on the thread that asks
/// for them (F252 in docs/code-review-notes.md).
struct OutputBuffersTests {
    private struct Read: Sendable, Equatable {
        var frames = 0
        var status = AVAssetReader.Status.unknown
    }

    /// Six seconds of a tone at 48 kHz.
    private static func withTone(_ body: (URL) async throws -> Void) async throws {
        let url = try AudioMixSupport.tone(frequency: 440, seconds: 6)
        defer { try? FileManager.default.removeItem(at: url) }
        try await body(url)
    }

    private static func read(_ url: URL, stoppingAfter limit: Int = .max) async throws -> Read {
        let asset = AVURLAsset(url: url)
        let track = HandedOver(value: try #require(try await asset.loadTracks(withMediaType: .audio).first))
        return try await SampleReading.run { _ in
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track.value, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
            let buffers = OutputBuffers(of: output, from: reader)
            try reader.start()
            var read = Read(), count = 0
            while let buffer = buffers.next() {
                read.frames += CMSampleBufferGetNumSamples(buffer)
                count += 1
                if count == limit { reader.cancelReading() }
            }
            read.status = reader.status
            return read
        }
    }

    @Test func aFileIsReadWhole() async throws {
        try await Self.withTone { url in
            let read = try await Self.read(url)
            #expect(read.frames == 288_000)
            #expect(read.status == .completed)
        }
    }

    /// A reader cancelled partway ends the buffers, and says why.
    @Test func aCancelledReaderEnds() async throws {
        try await Self.withTone { url in
            let read = try await Self.read(url, stoppingAfter: 2)
            #expect(read.frames > 0)
            #expect(read.frames < 288_000)
            #expect(read.status == .cancelled)
        }
    }

    /// More reads at once than Swift's pool has threads: awaited there, they
    /// held every one and none ended.
    @Test(.timeLimit(.minutes(2))) func manyReadsAtOnceAllEnd() async throws {
        try await Self.withTone { url in
            let width = ProcessInfo.processInfo.activeProcessorCount + 4
            let frames = try await withThrowingTaskGroup(of: Int.self) { group in
                for _ in 0..<width { group.addTask { try await Self.read(url).frames } }
                return try await group.reduce(into: []) { $0.append($1) }
            }
            #expect(frames == Array(repeating: 288_000, count: width))
        }
    }
}
