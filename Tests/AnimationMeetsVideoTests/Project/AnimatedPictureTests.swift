import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import AnimationMeetsVideo

/// Animated pictures come in as videos, frame for frame.
@Suite(.serialized) struct AnimatedPictureTests {
    private typealias Fixture = AnimatedFixtures
    private let root = FileManager.default.temporaryDirectory.appending(path: "amv-animated-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func write(_ data: Data, as name: String) throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appending(path: name)
        try data.write(to: url)
        return url
    }

    private func makePackage() throws -> URL {
        let package = root.appending(path: "Project.amv", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try ProjectStore.preparePackage(at: package)
        return package
    }

    private func cleanUp() { try? FileManager.default.removeItem(at: root) }

    /// The movie's frames: when each is shown, and its pixels as BGRA.
    private func movieFrames(of url: URL) async throws -> [(time: Double, pixels: [UInt8])] {
        let asset = MediaFile.asset(at: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        #expect(reader.startReading())
        return try await OffPool.run {
            var frames: [(Double, [UInt8])] = []
            while let sample = output.copyNextSampleBuffer() {
                guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
                CVPixelBufferLockBaseAddress(buffer, .readOnly)
                defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
                guard let base = CVPixelBufferGetBaseAddress(buffer) else { continue }
                let width = CVPixelBufferGetWidth(buffer)
                var pixels: [UInt8] = []
                for y in 0..<CVPixelBufferGetHeight(buffer) {
                    pixels += UnsafeRawBufferPointer(start: base + y * CVPixelBufferGetBytesPerRow(buffer), count: width * 4)
                }
                frames.append((CMSampleBufferGetPresentationTimeStamp(sample).seconds, pixels))
            }
            return frames
        }
    }

    /// The frames whose middles of 4×4 blocks aren't the colors they
    /// should be, each named with what was found. The palette's colors but
    /// gray are the same in sRGB and Rec. 709.
    private func wrong(_ frames: [(time: Double, pixels: [UInt8])], _ expected: [[UInt8]]) -> [String] {
        var wrong: [String] = []
        for (index, (frame, colors)) in zip(frames, expected).enumerated() {
            for y in stride(from: 2, to: Fixture.side, by: 4) {
                for x in stride(from: 2, to: Fixture.side, by: 4) {
                    let color = colors[y * Fixture.side + x], at = (y * Fixture.side + x) * 4
                    let found = frame.pixels[at..<(at + 4)].map(Int.init)
                    let (r, g, b) = Fixture.palette[Int(color)]
                    // Clear pixels have no color of their own.
                    let isRight = color == 0 ? found[3] < 4
                        : zip(found, [Int(b), Int(g), Int(r), 255]).allSatisfy { abs($0 - $1) < 6 }
                    if !isRight { wrong.append("frame \(index) at \(x),\(y): \(found) for \(color)") }
                }
            }
        }
        return wrong
    }

    /// Partial frames with clear pixels in them, disposed of as told.
    private func frames(_ disposals: [AnimatedFixtures.Disposal]) -> [AnimatedFixtures.Frame] {
        var holed = Fixture.Frame.fill(4, x: 8, y: 4, width: 12, height: 12, delay: 25, disposal: disposals[1 % disposals.count])
        for row in 4..<8 { for column in 4..<8 { holed.pixels[row * 12 + column] = 0 } }
        return [
            .fill(3, delay: 4, disposal: disposals[0]),
            holed,
            .fill(5, x: 0, y: 12, width: 16, height: 8, delay: 100, disposal: disposals[2 % disposals.count]),
            .fill(7, x: 16, y: 16, width: 8, height: 8, delay: 10, disposal: disposals[0]),
            .fill(2, x: 4, y: 0, width: 4, height: 24, delay: 7),
        ]
    }

    private static let disposals: [[AnimatedFixtures.Disposal]] = [[.keep], [.clear], [.previous], [.keep, .previous, .clear], [.clear, .keep, .previous]]

    @Test(arguments: disposals, ["gif", "png", "apng"])
    func everyFrameIsPutTogetherAndLastsAsLongAsItSays(_ disposals: [AnimatedFixtures.Disposal], _ type: String) async throws {
        defer { cleanUp() }
        let frames = frames(disposals)
        let url = try write(type == "gif" ? Fixture.gif(frames) : try Fixture.apng(frames), as: "Partial.\(type)")
        let package = try makePackage()

        let clip = try await MediaImporter.importClip(at: url, packageURL: package)
        #expect(clip.kind == .video)
        #expect(clip.codecName == (type == "gif" ? "GIF" : "PNG"))
        #expect(!clip.hasAudio)
        #expect(clip.colorSpace == .rec709)
        #expect(abs(clip.duration.seconds - 1.46) < 1e-6)
        #expect(clip.url == url)
        #expect(MediaFile.readableURL(for: url).path.hasPrefix(MatroskaMedia.folder(in: package).path))

        let shown = try await movieFrames(of: url)
        // Its last frame is there again after its end (`AnimatedPicture.tail`).
        #expect(shown.count == frames.count + 1)
        #expect(abs((shown.last?.time ?? 0) - 1.46) < 1e-6)
        for (time, expected) in zip(shown.map(\.time), [0, 0.04, 0.29, 1.29, 1.39]) { #expect(abs(time - expected) < 1e-6) }
        let mistakes = wrong(shown, Fixture.shown(frames))
        #expect(mistakes.isEmpty, "\(mistakes.prefix(4))")
    }

    @Test func aFileOfOneFrameStaysAStill() async throws {
        defer { cleanUp() }
        for (name, data) in [("One.gif", Fixture.gif([.fill(3)])), ("One.apng", try Fixture.apng([.fill(3)]))] {
            let url = try write(data, as: name)
            let clip = try await MediaImporter.importClip(at: url, packageURL: nil)
            #expect(clip.kind == .image)
            #expect(clip.duration == MediaClip.stillLength)
            #expect(MediaFile.isStill(url))
        }
    }

    /// As browsers do: 10 ms or less is 100 ms, and anything longer is
    /// what the file says.
    @Test(arguments: ["gif", "apng"]) func onlyDelaysTooShortToMeanAreChanged(_ type: String) throws {
        defer { cleanUp() }
        let frames = [0, 1, 2, 4].map { Fixture.Frame.fill(3, delay: $0) }
        let url = try write(type == "gif" ? Fixture.gif(frames) : try Fixture.apng(frames), as: "Short.\(type)")
        let delays = try #require(AnimatedPicture.frames(of: url)).delays
        #expect(zip(delays, [0.1, 0.1, 0.02, 0.04]).allSatisfy { abs($0 - $1) < 1e-6 }, "\(delays)")
    }

    @Test func aHEICSIsAVideoToo() async throws {
        defer { cleanUp() }
        let url = try write(Data(), as: "Sequence.heics")
        let gif = try #require(CGImageSourceCreateWithData(Fixture.gif([.fill(3), .fill(4), .fill(5)]) as CFData, nil))
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.heics" as CFString, 3, nil))
        for index in 0..<3 {
            CGImageDestinationAddImage(
                destination, try #require(CGImageSourceCreateImageAtIndex(gif, index, nil)),
                [kCGImagePropertyHEICSDictionary: [kCGImagePropertyHEICSDelayTime: 0.04 * Double(index + 1)]] as CFDictionary
            )
        }
        #expect(CGImageDestinationFinalize(destination))
        let clip = try await MediaImporter.importClip(at: url, packageURL: nil)
        #expect(clip.kind == .video)
        #expect(clip.codecName == "HEICS")
        let shown = try await movieFrames(of: url)
        #expect(shown.count == 4)
        #expect(zip(shown.map(\.time), [0, 0.04, 0.12]).allSatisfy { abs($0 - $1) < 0.002 }, "\(shown.map(\.time))")
    }

    /// Stamps come from the sum of the delays, not from adding up rounded
    /// ones, and no frame is lost.
    @Test func stampsDontDrift() {
        let frames = AnimatedPicture.Frames(width: 10, height: 10, delays: Array(repeating: 1.0 / 144, count: 1440))
        #expect(abs(frames.stamps[1440].seconds - 10) < 1e-9)
        #expect(zip(frames.stamps, frames.stamps.dropFirst()).allSatisfy { $0 < $1 })
        let tiny = AnimatedPicture.Frames(width: 10, height: 10, delays: Array(repeating: 1e-9, count: 5))
        #expect(zip(tiny.stamps, tiny.stamps.dropFirst()).allSatisfy { $0 < $1 })
    }

    @Test func aFileTooLargeIsRefusedWithTheReason() throws {
        try AnimatedPicture.refuseTooLarge(.init(width: 1920, height: 1080, delays: Array(repeating: 0.04, count: 1400)))
        let long = #expect(throws: MediaImportError.self) {
            try AnimatedPicture.refuseTooLarge(.init(width: 1920, height: 1080, delays: Array(repeating: 0.04, count: 1500)))
        }
        #expect(long?.errorDescription?.contains("1500 frames") == true)
        #expect(throws: MediaImportError.self) {
            try AnimatedPicture.refuseTooLarge(.init(width: 9000, height: 10, delays: [0.1, 0.1]))
        }
    }

    /// Half-covered pixels look the same drawn from the movie as they do
    /// from the same picture as a still.
    @Test func seeThroughPixelsDrawAsAStillsDo() async throws {
        var levels: [Int] = []
        for animated in [false, true] {
            var fixture = try DrawingFixture()
            defer { fixture.cleanUp() }
            let url = fixture.directory.appending(path: "Glass.png")
            if animated {
                let one = fixture.directory.appending(path: "One.png")
                try writeStill(to: one) { _, _ in (220, 128) }
                let source = try #require(CGImageSourceCreateWithURL(one as CFURL, nil))
                let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
                let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 2, nil))
                for _ in 0..<2 {
                    CGImageDestinationAddImage(destination, image, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 1.0]] as CFDictionary)
                }
                #expect(CGImageDestinationFinalize(destination))
            } else {
                try writeStill(to: url) { _, _ in (220, 128) }
            }
            _ = try await fixture.addClip(luma: 60)
            let media = try await MediaImporter.importClip(at: url, packageURL: nil)
            #expect(media.kind == (animated ? .video : .image))
            let placed = fixture.project.importClip(media, intoTimeline: fixture.timelineID)
            #expect(placed != nil)
            levels.append(try await grayLevel(of: try await fixture.build(), at: CMTime(value: 1, timescale: 4)))
        }
        #expect(abs(levels[0] - levels[1]) <= 3, "a still gives \(levels[0]), a movie \(levels[1])")
        #expect(levels[0] > 80 && levels[0] < 200)
    }

    /// A project keeps an animated picture as it holds it: as a video, and
    /// one from before they played as a still, without a movie.
    @Test func openingAProjectKeepsWhatItWas() async throws {
        defer { cleanUp() }
        let package = try makePackage()
        let url = try write(Fixture.gif(frames([.keep])), as: "Kept.gif")
        for asStill in [false, true] {
            var project = EditingProject.empty
            project.addMedia(try await MediaImporter.importClip(at: url, packageURL: package, asStill: asStill))
            _ = try await ProjectStore.save(project, to: package)
            let opened = try await ProjectStore.load(from: package).project
            #expect(opened.clips.map(\.kind) == [asStill ? .image : .video])
            let movies = try FileManager.default.contentsOfDirectory(atPath: MatroskaMedia.folder(in: package).path)
            #expect(movies.count == (asStill ? 0 : 1))
        }
    }

    @Test func aFileReplacingAStillIsReadAsOne() async throws {
        defer { cleanUp() }
        let still = try write(Fixture.gif([.fill(3)]), as: "Still.gif")
        let animated = try write(Fixture.gif(frames([.keep])), as: "Animated.gif")
        let analysis = try await MediaReplacer.analyze(
            candidate: animated, replacing: try await MediaImporter.importClip(at: still, packageURL: nil), reference: nil,
            originalScores: .failure(.notCaptured), usedRanges: [], packageURL: nil
        )
        #expect(analysis.replacement.kind == .image)
    }

    @Test @MainActor func thePanelTakesThem() {
        let files = ["a.gif", "a.apng", "a.pdf", "a.ai", "a.eps", "a.webp", "a.txt"].map { URL(fileURLWithPath: "/tmp/\($0)") }
        #expect(MediaImportFlow.importable(files).map(\.lastPathComponent) == files.dropLast().map(\.lastPathComponent))
    }
}
