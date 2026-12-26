import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Heavy frames drawn whole when there is room, and rightly when there
/// isn't (F194, F195 in docs/code-review-notes.md).
@Suite(.serialized) struct FrameContextTests {
    private static func buffer(_ width: Int, _ height: Int, _ format: OSType) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
        CVPixelBufferCreate(nil, width, height, format, attributes as CFDictionary, &buffer)
        return try #require(buffer)
    }

    /// A picture whose red grows across and green down, in half floats as
    /// frames are decoded for an export.
    private static func chart(_ width: Int, _ height: Int) throws -> CVPixelBuffer {
        let buffer = try buffer(width, height, kCVPixelFormatType_64RGBAHalf)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = try #require(CVPixelBufferGetBaseAddress(buffer)), stride = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            let row = (base + y * stride).assumingMemoryBound(to: Float16.self)
            for x in 0..<width {
                row[x * 4] = Float16(x) / Float16(width)
                row[x * 4 + 1] = Float16(y) / Float16(height)
                row[x * 4 + 2] = 0.5
                row[x * 4 + 3] = 1
            }
        }
        return buffer
    }

    /// Red and green at places spread over `area`, as fractions of it.
    private static func samples(of buffer: CVPixelBuffer, over area: CGRect) throws -> [(at: CGPoint, red: Double, green: Double)] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = try #require(CVPixelBufferGetBaseAddress(buffer)), stride = CVPixelBufferGetBytesPerRow(buffer)
        var samples: [(at: CGPoint, red: Double, green: Double)] = []
        for down in 1..<40 {
            for across in 1..<40 {
                let at = CGPoint(x: Double(across) / 40, y: Double(down) / 40)
                let x = Int(area.minX + area.width * at.x), y = Int(area.minY + area.height * at.y)
                let pixel = (base + y * stride + x * 8).assumingMemoryBound(to: Float16.self)
                samples.append((at, Double(pixel[0]), Double(pixel[1])))
            }
        }
        return samples
    }

    @Test func theRoomGivenGoesByTheMacsMemory() {
        let gigabyte: UInt64 = 1 << 30
        #expect(FrameContext.megabytes(ofMemory: 4 * gigabyte) == 1024)
        #expect(FrameContext.megabytes(ofMemory: 8 * gigabyte) == 1024)
        #expect(FrameContext.megabytes(ofMemory: 24 * gigabyte) == 3072)
        #expect(FrameContext.megabytes(ofMemory: 192 * gigabyte) == 4096)
    }

    /// Drawn whole, a blur past the edges of an 8K frame's margins wants a
    /// larger texture than Metal makes, which ends the process: only
    /// frames well inside that are, the timelines nested in them too.
    @Test func onlyFramesThatFitInATextureAreDrawnWhole() async throws {
        func fits(_ frame: CGSize, nested: CGSize? = nil, output: CGSize? = nil) async throws -> Bool {
            var fixture = try DrawingFixture(frame: frame)
            defer { fixture.cleanUp() }
            let clip = try await fixture.addClip(luma: 120, frames: 4)
            if let nested {
                let made = fixture.project.nestClips([clip.clipID], in: fixture.timelineID, named: "Inside")
                let inside = try #require(made)
                let index = try #require(fixture.project.timelines.firstIndex { $0.id == inside.timelineID })
                fixture.project.timelines[index].frameSize = nested
            }
            let instructions = try await fixture.build().videoComposition?.instructions.compactMap { $0 as? LayeredInstruction }
            return try #require(instructions?.first).fitsTexture(outputSize: output ?? frame)
        }
        #expect(try await fits(CGSize(width: 1920, height: 1080)))
        #expect(try await fits(CGSize(width: 4096, height: 2160)))
        #expect(try await fits(CGSize(width: 2160, height: 5120)))
        #expect(try await !fits(CGSize(width: 6144, height: 3456)))
        #expect(try await !fits(CGSize(width: 4320, height: 7680)))
        // The viewer's half size of it.
        #expect(try await fits(CGSize(width: 7680, height: 4320), output: CGSize(width: 3840, height: 2160)))
        #expect(try await !fits(CGSize(width: 1920, height: 1080), nested: CGSize(width: 7680, height: 4320)))
    }

    /// A clip 320 pixels wide over a look heavy enough for a 4K frame
    /// to be drawn in tiles, by a context left to itself.
    @Test func aSmallSourceIsWholeInAFrameDrawnInTiles() async throws {
        let frame = CGSize(width: 3840, height: 2160)
        var fixture = try DrawingFixture(frame: frame)
        defer { fixture.cleanUp() }
        let under = try await fixture.addClip(luma: 120)
        let url = fixture.directory.appending(path: "small.mov")
        let frameDuration = CMTime(value: 1, timescale: 24)
        try await ReviewFixtures.writeMovie(to: url, picture: .gradient, timing: .constant(frameDuration), count: 24)
        let added = fixture.project.importClip(MediaClip(
            name: "small.mov", kind: .video, url: url, duration: CMTimeMultiply(frameDuration, multiplier: 24),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        ), intoTimeline: fixture.timelineID)
        let top = try #require(added)
        fixture.setTransform([(.scale, [25, 25])], ofClip: top.clipID)
        let rays = fixture.project.addEffect(EffectKind(package: "lightRays"), toClip: under.clipID, in: fixture.timelineID)
        try #require(rays != nil)
        let composed = try await fixture.build()
        let instruction = try #require(composed.videoComposition?.instructions.compactMap { $0 as? LayeredInstruction }.first)
        let source = try Self.chart(320, 180)
        let image = LayeredCompositor.compose(instruction, at: .zero, outputSize: frame) { _ in source }

        // The same frame, drawn whole and in tiles.
        let whole = try Self.buffer(3840, 2160, kCVPixelFormatType_64RGBAHalf)
        let tiled = try Self.buffer(3840, 2160, kCVPixelFormatType_64RGBAHalf)
        try FrameContext.$fits.withValue(true) { try FrameContext(megabytes: 4096).draw(image, into: whole) }
        let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false])
        context.render(image, to: tiled, bounds: CGRect(origin: .zero, size: frame), colorSpace: nil)

        let clip = CGRect(x: 1440, y: 810, width: 960, height: 540)
        let right = try Self.samples(of: whole, over: clip), drawn = try Self.samples(of: tiled, over: clip)
        let wrong = zip(right, drawn).filter { abs($0.red - $1.red) > 0.01 || abs($0.green - $1.green) > 0.01 }
        #expect(wrong.isEmpty, "\(wrong.count) of \(right.count) places show another part of the clip")
        // The clip is there: a little off the chart, its colors converted.
        #expect(right.allSatisfy { abs($0.red - $0.at.x) < 0.25 && abs($0.green - $0.at.y) < 0.25 })
    }

    /// A frame a pass of which doesn't fit in the room given is drawn all
    /// the same. Core Image only refuses passes of over 2 GB, so it takes
    /// an 8K frame, 5 GB and some seconds: run with `LIMITS_PROBE=1`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LIMITS_PROBE"] != nil))
    func aFrameWithoutRoomIsDrawnAnyway() async throws {
        let frame = CGSize(width: 7680, height: 4320)
        var fixture = try DrawingFixture(frame: frame)
        defer { fixture.cleanUp() }
        let clip = try await fixture.addClip(luma: 120)
        let rays = fixture.project.addEffect(EffectKind(package: "lightRays"), toClip: clip.clipID, in: fixture.timelineID)
        try #require(rays != nil)
        let composed = try await fixture.build()
        let instruction = try #require(composed.videoComposition?.instructions.compactMap { $0 as? LayeredInstruction }.first)
        let source = try Self.chart(128, 72)
        let image = LayeredCompositor.compose(instruction, at: .zero, outputSize: frame) { _ in source }

        func drawn(megabytes: Int) throws -> [(at: CGPoint, red: Double, green: Double)] {
            let buffer = try Self.buffer(7680, 4320, kCVPixelFormatType_64RGBAHalf)
            try FrameContext.$fits.withValue(true) { try FrameContext(megabytes: megabytes).draw(image, into: buffer) }
            return try Self.samples(of: buffer, over: CGRect(origin: .zero, size: frame))
        }
        let roomy = try drawn(megabytes: 4096), cramped = try drawn(megabytes: 1024)
        #expect(zip(roomy, cramped).allSatisfy { abs($0.red - $1.red) < 0.01 && abs($0.green - $1.green) < 0.01 })
        // Not two empty frames.
        #expect(roomy.contains { $0.red > 0.4 && $0.green > 0.4 })
    }
}
