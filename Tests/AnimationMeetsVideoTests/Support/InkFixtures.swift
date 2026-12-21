import AVFoundation
import CoreGraphics
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// A drawn figure for the outline tests: a black line round a body with
/// ears, folds inside it, over a background with a line of its own.
enum InkFigure {
    static let width = 640, height = 360

    /// The middle of the outline, in pixels from the top left, its body's
    /// middle at `center`.
    static func outline(center: CGPoint = CGPoint(x: 320, y: 190), size: Double = 1) -> [CGPoint] {
        (0..<360).map { degree in
            let a = Double(degree) * .pi / 180
            // Two ears at the top, as sharp as a drawing's.
            let ear = max(0, 1 - abs(abs(a - 1.5 * .pi) - 0.5) / 0.22)
            let radius = (90 + 12 * cos(3 * a) + 40 * ear) * size
            return CGPoint(x: center.x + radius * 1.15 * cos(a), y: center.y + radius * sin(a))
        }
    }

    static func image(
        center: CGPoint = CGPoint(x: 320, y: 190), size: Double = 1, line: Double = 2.5, isBroken: Bool = false, blackBehind: Bool = false,
        hasFigure: Bool = true
    ) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )!
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        func fill(_ gray: CGFloat, _ rect: CGRect) {
            context.setFillColor(CGColor(gray: gray, alpha: 1))
            context.fill(rect)
        }
        fill(blackBehind ? 0 : 0.75, CGRect(x: 0, y: 0, width: width, height: height))
        context.setLineWidth(line)
        context.setLineJoin(.round)
        context.setStrokeColor(CGColor(gray: 0, alpha: 1))
        // The background's own line, well clear of the figure.
        context.strokeLineSegments(between: [CGPoint(x: 0, y: 345), CGPoint(x: width, y: 345)])
        guard hasFigure else { return context.makeImage()! }
        let outline = outline(center: center, size: size)
        let path = CGMutablePath()
        path.addLines(between: outline)
        path.closeSubpath()
        context.addPath(path)
        context.setFillColor(CGColor(srgbRed: 0.95, green: 0.7, blue: 0.55, alpha: 1))
        context.fillPath()
        if isBroken {
            // Twelve degrees of it missing, on the right.
            context.addLines(between: Array(outline[6..<354]))
        } else {
            context.addPath(path)
        }
        context.strokePath()
        // Folds and a texture inside, for a match to hold on to.
        context.strokeLineSegments(between: [
            CGPoint(x: center.x - 40, y: center.y - 20), CGPoint(x: center.x - 10, y: center.y + 30),
            CGPoint(x: center.x + 20, y: center.y - 30), CGPoint(x: center.x + 45, y: center.y + 15),
        ])
        context.strokeEllipse(in: CGRect(x: center.x - 30, y: center.y - 50, width: 18, height: 12))
        return context.makeImage()!
    }

    static func picture(_ image: CGImage) -> SubjectPicture { SubjectPicture(image)! }

    /// A drag round `outline`, off it by up to `off` pixels, in and out.
    static func drag(_ outline: [CGPoint], off: Double) -> [CGPoint] {
        let middle = CGPoint(x: outline.map(\.x).reduce(0, +) / CGFloat(outline.count), y: outline.map(\.y).reduce(0, +) / CGFloat(outline.count))
        return stride(from: 0, to: outline.count, by: 8).map { index in
            let p = outline[index], dx = p.x - middle.x, dy = p.y - middle.y, far = hypot(dx, dy)
            let by = off * sin(Double(index) * 0.11)
            return CGPoint(x: p.x + dx / far * by, y: p.y + dy / far * by)
        }
    }

    static func matte(_ outline: [CGPoint]) -> SubjectMatte {
        SubjectMatte(
            width: width, height: height,
            values: InkTrace.filled(outline.map { SIMD2(Int32($0.x), Int32($0.y)) }, width: width, height: height)
        )
    }

    static func matte(_ path: FreePath) -> SubjectMatte { matte(TraceTool.points(along: path)) }

    /// A movie at 24 frames a second of `images`, each held `frames`.
    static func writeMovie(_ images: [CGImage], holding frames: Int, to url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.proRes422, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        try #require(writer.startWriting(), "\(String(describing: writer.error))")
        writer.startSession(atSourceTime: .zero)
        for index in 0..<(images.count * frames) {
            var made: CVPixelBuffer?
            CVPixelBufferCreate(
                nil, width, height, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made
            )
            let buffer = try #require(made)
            CVPixelBufferLockBaseAddress(buffer, [])
            CGContext(
                data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            )?.draw(images[index / frames], in: CGRect(x: 0, y: 0, width: width, height: height))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(1)) } // real time: polls the writer's input, ready again within milliseconds
            #expect(adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: 24)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        try #require(writer.status == .completed, "\(String(describing: writer.error))")
    }
}

/// A timeline of the figure's own size playing a movie of it: three
/// drawings, each held three frames, the figure moving right.
struct InkFixture {
    var project = EditingProject.empty
    let url = FileManager.default.temporaryDirectory.appending(path: "amv-ink-\(UUID().uuidString).mov")
    let layerID: UUID
    let clipID: UUID

    static let centers = [CGPoint(x: 300, y: 190), CGPoint(x: 312, y: 194), CGPoint(x: 330, y: 190)]

    init() async throws {
        try await InkFigure.writeMovie(Self.centers.map { InkFigure.image(center: $0) }, holding: 3, to: url)
        project.timelines[0].frameSize = CGSize(width: InkFigure.width, height: InkFigure.height)
        let media = MediaClip(
            name: "figure.mov", kind: .video, url: url, duration: CMTime(value: 9, timescale: 24), frameRate: 24, colorSpace: .rec709,
            codecName: "ProRes"
        )
        let placed = project.importClip(media, intoTimeline: project.rootTimelineID)
        (layerID, clipID) = try #require(placed)
    }

    var timelineID: UUID { project.rootTimelineID }
    var selection: TimelineSelection { TimelineSelection(timelineID: timelineID, layerID: layerID, timelineClipID: clipID) }
    func setting(at time: CMTime = .zero, effect: UUID? = nil) -> PenTool.Setting {
        PenTool.Setting(timelineID: timelineID, time: time, selection: selection, selectedEffectID: effect)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: url) }
}
