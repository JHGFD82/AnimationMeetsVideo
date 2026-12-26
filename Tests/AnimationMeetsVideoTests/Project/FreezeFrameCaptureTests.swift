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
        let inserted = fixture.project.insertFreezeFrame(still, for: target, in: tl)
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
