import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import AnimationMeetsVideo

/// Masks real shots and scores them against masks drawn by hand. The
/// footage can't be kept in the repository, so it comes from a folder:
/// `SUBJECT_MASK_BENCH=<folder>` holding, for each shot,
/// `<shot>/frames/001.png`… and, where there is one, the mask drawn for a
/// frame as `<shot>/truth/001.png` (white inside). Each frame cut out on
/// green is written to `<shot>/out/`. Build it with
/// `-c release -Xswiftc -enable-testing`.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SUBJECT_MASK_BENCH"] != nil))
struct SubjectMaskBenchmark {
    @Test func masksShots() throws {
        let folder = URL(filePath: try #require(ProcessInfo.processInfo.environment["SUBJECT_MASK_BENCH"]))
        let shots = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { FileManager.default.fileExists(atPath: $0.appending(path: "frames").path) }
        for shot in shots.sorted(by: { $0.path < $1.path }) { try mask(shot) }
    }

    private func mask(_ shot: URL) throws {
        let frames = try FileManager.default.contentsOfDirectory(at: shot.appending(path: "frames"), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "png" }.sorted { $0.path < $1.path }
        let out = shot.appending(path: "out")
        try? FileManager.default.removeItem(at: out)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let clock = ContinuousClock()
        let started = clock.now
        let masker = try SubjectMasker(frameCount: frames.count, picture: { try picture(frames[$0]) })
        let survey = clock.now - started
        var lines: [String] = [], overlaps: [Double] = [], closes: [Double] = [], drawing = Duration.zero
        for (index, url) in frames.enumerated() {
            let picture = try picture(url)
            let before = clock.now
            let frame = masker.frame(index, picture: picture)
            drawing += clock.now - before
            var line = "\(url.lastPathComponent) \(frame.outcome.rawValue) \(String(format: "%.3f", frame.agreement))"
            let drawn = shot.appending(path: "truth").appending(path: url.lastPathComponent)
            if FileManager.default.fileExists(atPath: drawn.path) {
                let truth = try matte(drawn)
                let overlap = frame.matte.overlap(with: truth), close = closeness(frame.matte, truth)
                overlaps.append(overlap)
                closes.append(close)
                line += String(format: " overlap %.3f, edge within 2 px %.0f%%", overlap, close * 100)
            }
            lines.append(line)
            try write(cutout(picture, frame.matte), to: out.appending(path: url.lastPathComponent))
        }
        print("== \(shot.lastPathComponent): \(frames.count) frames, \(masker.trustedFrames.count) trusted; a frame's survey \(survey / frames.count), matte \(drawing / frames.count)")
        lines.forEach { print("  ", $0) }
        if let worst = overlaps.min() {
            let overlap = overlaps.reduce(0, +) / Double(overlaps.count), close = closes.reduce(0, +) / Double(closes.count)
            print(String(format: "   MEAN overlap %.4f, worst %.4f, edge within 2 px %.0f%%", overlap, worst, close * 100))
            #expect(overlap > 0.98)
        }
    }

    /// The share of both edges within 2 pixels of the other, leaving out
    /// the frame's own edges.
    private func closeness(_ a: SubjectMatte, _ b: SubjectMatte) -> Double {
        func edge(_ matte: SubjectMatte) -> SubjectMatte {
            let inner = matte.shrunk(by: 1).values
            var edge = matte
            for i in inner.indices {
                let x = i % matte.width, y = i / matte.width
                let framed = x < 6 || y < 6 || x >= matte.width - 6 || y >= matte.height - 6
                edge.values[i] = !framed && matte.values[i] > 127 && inner[i] <= 127 ? 255 : 0
            }
            return edge
        }
        let first = edge(a), second = edge(b)
        let nearFirst = first.grown(by: 2).values, nearSecond = second.grown(by: 2).values
        var total = 0, close = 0
        for i in first.values.indices {
            if first.values[i] != 0 {
                total += 1
                if nearSecond[i] != 0 { close += 1 }
            }
            if second.values[i] != 0 {
                total += 1
                if nearFirst[i] != 0 { close += 1 }
            }
        }
        return total == 0 ? 1 : Double(close) / Double(total)
    }

    private func picture(_ url: URL) throws -> SubjectPicture {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return try #require(SubjectPicture(image))
    }

    private func matte(_ url: URL) throws -> SubjectMatte {
        let picture = try picture(url)
        let values = (0..<picture.width * picture.height).map { picture.pixels[$0 * 4 + 1] }
        return SubjectMatte(width: picture.width, height: picture.height, values: values)
    }

    private func cutout(_ picture: SubjectPicture, _ matte: SubjectMatte) -> SubjectPicture {
        var pixels = picture.pixels
        for i in matte.values.indices where matte.values[i] <= 127 {
            pixels[i * 4] = 0
            pixels[i * 4 + 1] = 255
            pixels[i * 4 + 2] = 0
        }
        return SubjectPicture(width: picture.width, height: picture.height, pixels: pixels)
    }

    private func write(_ picture: SubjectPicture, to url: URL) throws {
        let provider = try #require(CGDataProvider(data: Data(picture.pixels) as CFData))
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let image = try #require(CGImage(
            width: picture.width, height: picture.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: picture.width * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
        let target = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(target, image, nil)
        #expect(CGImageDestinationFinalize(target))
    }
}
