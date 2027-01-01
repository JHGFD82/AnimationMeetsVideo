import AVFoundation
import CoreMedia
import Foundation
import ImageIO
import Testing
@testable import AnimationMeetsVideo

/// The still a freeze frame plays: read from the footage, kept, and drawn
/// as the frame it was (`FreezeFrameCapture`).
@MainActor
@Suite struct FreezeFrameCaptureTests {
    /// A clip of a movie that is dark (40) for its first second and light
    /// (200) for its second, frozen half a second in: the freeze holds the
    /// dark frame for its 2 s, and the clip carries on after it, going light
    /// half a second later.
    @Test func theFreezeHoldsTheFrameAndTheClipCarriesOn() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let url = fixture.directory.appending(path: "m.mov")
        try await writeCompressedMovie(to: url, segments: [(40, 24), (200, 24)])
        let media = MediaClip(
            name: "m", kind: .video, url: url, duration: CMTime(value: 48, timescale: 24),
            frameRate: 24, colorSpace: .rec709, codecName: "H.264"
        )
        let tl = fixture.timelineID
        let made1 = fixture.project.importClip(media, intoTimeline: tl)
        _ = try #require(made1)
        let package = fixture.directory.appending(path: "P.amv", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)

        let target = try #require(fixture.project.freezeFrameTarget(in: tl, at: CMTime(value: 12, timescale: 24), selected: []))
        let still = try await FreezeFrameCapture.capture(media, at: target.sourceTime, packageURL: package)
        #expect(still.kind == .image)
        #expect(still.colorSpace == .rec709)
        #expect(still.name == "m Freeze 00.00.00.12")
        let kept = try #require(still.url)
        #expect(kept.deletingLastPathComponent().lastPathComponent == ProjectStore.mediaFolderName)
        #expect(kept.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL == package.standardizedFileURL)
        let inserted = fixture.project.placeFreezeFrame(still, for: target, in: tl)
        #expect(inserted != nil)

        let composed = try await fixture.build()
        func gray(_ frame: Int64) async throws -> Int {
            try await grayLevel(of: composed, at: CMTime(value: frame, timescale: 24))
        }
        // Drawn as the footage draws its dark and light frames (the read
        // back lifts both a little): the footage before it, the freeze
        // (frames 12 to 59) across where the footage turned light, then
        // the footage from frame 12 on.
        let dark = try await gray(6)
        let light = try await gray(72)
        #expect(light - dark > 100)
        for frame: Int64 in [12, 30, 59, 60, 65] {
            let level = try await gray(frame)
            #expect(abs(level - dark) <= 2, "frame \(frame) is \(level), the footage's dark frames \(dark)")
        }
        let later = try await gray(80)
        #expect(abs(later - light) <= 2, "frame 80 is \(later)")
    }

    /// Written at 16 bits a channel, tagged with the footage's color space,
    /// so the still decodes back to the values the footage had.
    @Test func theStillIsSixteenBitInTheFootagesSpace() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-freeze-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "m.mov")
        try await writeCompressedMovie(to: url, segments: [(120, 12)])
        let media = MediaClip(
            name: "m", kind: .video, url: url, duration: CMTime(value: 12, timescale: 24),
            frameRate: 24, colorSpace: .rec709, codecName: "H.264"
        )
        let png = directory.appending(path: "f.png")
        try await FreezeFrameCapture.write(media, at: CMTime(value: 3, timescale: 24), to: png)
        let source = try #require(CGImageSourceCreateWithURL(png as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.bitsPerComponent == 16)
        #expect(image.width == 128 && image.height == 72)
        #expect(image.colorSpace?.name == CGColorSpace.itur_709)
    }

    @Test func anUnsavedProjectsFreezeIsKeptInTheFolderGiven() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-freeze-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "m.mov")
        try await writeCompressedMovie(to: url, segments: [(120, 12)])
        let media = MediaClip(
            name: "m", kind: .video, url: url, duration: CMTime(value: 12, timescale: 24),
            frameRate: 24, colorSpace: .rec709, codecName: "H.264"
        )
        let unsaved = directory.appending(path: "Freeze Frames", directoryHint: .isDirectory)
        let first = try await FreezeFrameCapture.capture(media, at: .zero, packageURL: nil, unsaved: unsaved)
        let second = try await FreezeFrameCapture.capture(media, at: .zero, packageURL: nil, unsaved: unsaved)
        #expect(first.url?.deletingLastPathComponent().standardizedFileURL == unsaved.standardizedFileURL)
        // The same moment twice is two files.
        #expect(first.url != second.url)
    }

    /// All the timeline shows, as the viewer draws it: a light clip at half
    /// its size over a dark one.
    @Test func aTimelinesFreezeIsAllItShows() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        try await fixture.addClip(luma: 40)
        let over = try await fixture.addClip(luma: 200)
        fixture.setTransform([(.scale, [50, 50])], ofClip: over.clipID)
        let tl = fixture.timelineID, at = CMTime(value: 30, timescale: 24)
        let source = try #require(fixture.project.freezeFrameSource(in: tl, at: at))
        #expect(source == .timeline(tl, time: at))
        let folder = fixture.directory.appending(path: "Freeze Frames", directoryHint: .isDirectory)
        let still = try await FreezeFrameCapture.capture(source, in: fixture.project, packageURL: nil, unsaved: folder)
        #expect(still.name.hasSuffix("Freeze 00.00.01.06"), "\(still.name)")

        let composed = try await fixture.build()
        var alone = try DrawingFixture()
        defer { alone.cleanUp() }
        let placed = alone.project.importClip(still, intoTimeline: alone.timelineID)
        #expect(placed != nil)
        let frozen = try await alone.build()
        for (x, y) in [(0.5, 0.5), (0.1, 0.5), (0.9, 0.9)] {
            let shown = try await grayLevel(of: composed, at: at, x: x, y: y)
            let kept = try await grayLevel(of: frozen, at: .zero, x: x, y: y)
            #expect(abs(shown - kept) <= 2, "\(x), \(y): \(kept) for \(shown)")
        }
        let middle = try await grayLevel(of: frozen, at: .zero), corner = try await grayLevel(of: frozen, at: .zero, x: 0.1)
        #expect(middle - corner > 100)
    }

    /// Shapes alone are kept over nothing, to go over other footage.
    @Test func aShapesFreezeIsSeeThroughAroundIt() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let under = try await fixture.addClip(luma: 120)
        let tl = fixture.timelineID
        let made = fixture.project.addGenerator(.ellipse, to: tl, onLayer: under.layerID, at: .zero)
        let clip = try #require(made).clipID
        let source = try #require(fixture.project.freezeFrameSource(ofClip: clip, in: tl, at: CMTime(value: 6, timescale: 24)))
        let folder = fixture.directory.appending(path: "Freeze Frames", directoryHint: .isDirectory)
        let still = try await FreezeFrameCapture.capture(source, in: fixture.project, packageURL: nil, unsaved: folder)
        let file = try #require(still.url)
        let read = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(read, 0, nil))
        func alpha(x: Int, y: Int) throws -> UInt8 {
            let pixel = try #require(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
            var bytes = [UInt8](repeating: 0, count: 4)
            let context = try #require(CGContext(
                data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return bytes[3]
        }
        #expect(try alpha(x: 1, y: 1) == 0)
        #expect(try alpha(x: image.width / 2, y: image.height / 2) > 250)
    }

    @Test func aMissingFileSaysSo() async throws {
        let media = MediaClip(
            name: "gone", kind: .video, url: URL(filePath: "/nonexistent/gone.mov"), duration: CMTime(value: 1, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "H.264"
        )
        let png = FileManager.default.temporaryDirectory.appending(path: "amv-freeze-\(UUID().uuidString).png")
        await #expect(throws: FreezeFrameError.unreadableFrame) {
            try await FreezeFrameCapture.write(media, at: .zero, to: png)
        }
    }
}
