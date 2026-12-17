import AVFoundation
import CoreVideo
import Foundation
import Testing
import VideoToolbox
@testable import AnimationMeetsVideo

/// `FrameScorer` shrinks whole frames itself where that is quicker than
/// having the asset reader do it (code-review-notes.md, F199). The scores
/// must be the reader's, which cuts in saved projects were found from.
@Suite(.serialized)
struct FrameShrinkingTests {
    private static let width = 1280, height = 720

    /// A gradient that drifts, with a new one every 10 frames.
    private static func write(to url: URL, tenBit: Bool, frames: Int) async throws {
        let format = tenBit ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        var settings: [String: Any] = [
            AVVideoCodecKey: tenBit ? AVVideoCodecType.hevc : .h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ]
        if tenBit { settings[AVVideoCompressionPropertiesKey] = [AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String] }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        try #require(writer.startWriting(), "\(String(describing: writer.error))")
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<frames {
            try await waitUntil("the writer takes a frame") { input.isReadyForMoreMediaData }
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, format, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
            let buffer = try #require(made)
            CVPixelBufferLockBaseAddress(buffer, [])
            let shot = frame / 10
            for plane in 0..<2 {
                let base = try #require(CVPixelBufferGetBaseAddressOfPlane(buffer, plane))
                let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)
                for y in 0..<CVPixelBufferGetHeightOfPlane(buffer, plane) {
                    for x in 0..<width {
                        // 10-bit values of 64 to 900 or so.
                        let value = plane == 1 ? 512 : 64 + (x * (shot + 2) + y * 3 + frame * 7 + shot * 331) % 840
                        if tenBit {
                            base.storeBytes(of: UInt16(value << 6), toByteOffset: y * stride + x * 2, as: UInt16.self)
                        } else {
                            base.storeBytes(of: UInt8(value >> 2), toByteOffset: y * stride + x, as: UInt8.self)
                        }
                    }
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 24))
        }
        input.markAsFinished()
        await writer.finishWriting()
        try #require(writer.status == .completed, "\(String(describing: writer.error))")
    }

    /// 45 frames: not a whole number of the eights they are shrunk in.
    @Test(arguments: [false, true])
    func scoresAreTheReaders(tenBit: Bool) async throws {
        let url = SceneFixture.tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        try await Self.write(to: url, tenBit: tenBit, frames: 45)

        let track = try #require(try await AVURLAsset(url: url).loadTracks(withMediaType: .video).first)
        let description = try #require(try await track.load(.formatDescriptions).first)
        let expected = tenBit ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        #expect(FrameScorer.wholeFrameFormat(of: description) == expected)

        let here = try await FrameScorer.score(url: url)
        let byReader = try await FrameScorer.score(url: url, readerShrinks: true)
        #expect(here.frameCount == 45)
        #expect(here.scores.contains { $0 > 10 })
        #expect(here == byReader)
    }
}
