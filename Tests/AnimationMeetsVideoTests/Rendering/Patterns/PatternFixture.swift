import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import QuartzCore
import simd
import Testing
@testable import AnimationMeetsVideo

/// A pattern drawn straight through the compositor, over nothing, into half
/// floats as the app's frames are, so every pixel's alpha can be read.
struct PatternFixture {
    typealias Color = SIMD4<Float>

    /// The timeline's frame, and the pattern's.
    var size = CGSize(width: 320, height: 180)
    var frame = CGSize(width: 320, height: 180)
    var pattern: PatternDraw
    /// The pattern's layers' clips, top first.
    var clips: [DrawClip] = []
    /// The stack of the pattern clip.
    var effects: [Effect] = []
    var pictures: [CMPersistentTrackID: CVPixelBuffer] = [:]
    private let context = FrameContext()

    init(_ layout: PatternLayout, _ cell: PatternCell, size: CGSize = CGSize(width: 320, height: 180)) {
        self.size = size
        frame = size
        pattern = PatternDraw(layout: layout, cell: cell, center: CGPoint(x: size.width / 2, y: size.height / 2), bounds: size)
    }

    var geometry: PatternGeometry { pattern.geometry }

    static func effect(_ kind: EffectKind, _ values: [ControlKind: [Double]]) -> Effect {
        var effect = Effect(kind: kind)
        for (control, value) in values {
            guard let index = effect.controls.firstIndex(where: { $0.kind == control }) else {
                Issue.record("\(kind) has no \(control)")
                continue
            }
            effect.controls[index].enabled = true
            effect.controls[index].number = AnimatedValue(ComponentValue(values: value))
        }
        return effect
    }

    static func solid(_ size: CGSize, at place: CGPoint = .zero, _ color: [Double] = [0.8, 0.4, 0.2, 1]) -> Effect {
// A Solid has no Position of its own.
        place == .zero
            ? effect(.solid, [.shapeSize: [size.width, size.height], .solidColor: color])
            : effect(.rectangle, [.shapeSize: [size.width, size.height], .fill: color, .shapePosition: [place.x, place.y]])
    }

    static func ellipse(_ size: CGSize, at place: CGPoint = .zero, _ color: [Double] = [0.1, 0.6, 0.9, 1]) -> Effect {
        effect(.ellipse, [.shapeSize: [size.width, size.height], .fill: color, .shapePosition: [place.x, place.y]])
    }

    static func path(_ points: [CGPoint], _ color: [Double] = [0.8, 0.4, 0.2, 1]) -> Effect {
        var effect = effect(.path, [.fill: color])
        let index = effect.controls.firstIndex { $0.kind == .path }!
        let path = FreePath(vertices: points.map { FreePath.Vertex($0) }, closed: true)
        effect.controls[index].setPath(path, at: .zero)
        effect.controls[index].enabled = true
        return effect
    }

    static func transform(position: CGVector = .zero, scale: CGSize = CGSize(width: 100, height: 100), rotation: Double = 0, opacity: Double = 100) -> Effect {
        effect(.transform, [
            .position: [position.dx, position.dy], .scale: [scale.width, scale.height], .rotation: [rotation], .opacity: [opacity],
        ])
    }

    /// Puts a shape clip on a layer of its own under the others.
    mutating func addShape(_ effects: [Effect], cut: Bool) {
        add(.graphic, effects, cut: cut)
    }

    private mutating func add(_ content: DrawClip.Content, _ effects: [Effect], cut: Bool) {
        let layer = UUID()
        if cut { pattern.cutLayers.insert(layer) }
        clips.append(DrawClip(
            content: content, stack: ClipStack(effects: effects, center: CGPoint(x: frame.width / 2, y: frame.height / 2)),
            range: CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1)), owner: UUID(), layerID: layer
        ))
    }

    /// Footage of `pixels`, stretched over `rect` of the pattern's frame
    /// (from its middle).
    mutating func addFootage(_ pixels: CGSize, over rect: CGRect, effects: [Effect] = [], cut: Bool, _ color: (Double, Double) -> Color) throws {
        var harness = CompositorHarness(size: pixels)
        let track = CMPersistentTrackID(pictures.count + 1)
        try harness.addPicture(track: track, color)
        pictures[track] = harness.pictures[track]
        let base = CGAffineTransform(scaleX: rect.width / pixels.width, y: rect.height / pixels.height)
            .concatenating(CGAffineTransform(translationX: rect.minX + frame.width / 2, y: rect.minY + frame.height / 2))
        add(.media(MediaDraw(
            trackID: track, base: base, url: URL(fileURLWithPath: "/dev/null"), sourceStart: .zero, segmentStart: .zero
        )), effects, cut: cut)
    }

    /// The pattern as a clip.
    var clip: DrawClip {
        DrawClip(
            content: .group(GroupDraw(frameSize: frame, toOuter: .identity, passThrough: false, children: clips, pattern: PatternPlan(pattern))),
            stack: ClipStack(effects: effects, center: CGPoint(x: size.width / 2, y: size.height / 2)),
            range: CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1)), owner: UUID()
        )
    }

    struct Drawn {
        var width: Int
        var height: Int
        /// Premultiplied, from the top left.
        var pixels: [Color]

        subscript(x: Int, y: Int) -> Color { pixels[y * width + x] }
        var leastAlpha: Float { pixels.map(\.w).min() ?? 0 }
        var greatestAlpha: Float { pixels.map(\.w).max() ?? 0 }
    }

    /// The frame drawn into `buffer`, or one made for it.
    @discardableResult private func rendered(_ others: [DrawClip]? = nil, quality: Double = 1, into made: CVPixelBuffer? = nil) throws -> CVPixelBuffer {
        let instruction = LayeredInstruction(
            timeRange: CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1)), clips: try DrawClip.assembled(others ?? [clip]),
            renderSize: size, colorSpace: .rec709, keepsTransparency: true
        )
        let output = CGSize(width: (size.width * quality).rounded(), height: (size.height * quality).rounded())
        let pictures = pictures
        return try FrameContext.$fits.withValue(instruction.fitsTexture(outputSize: output)) {
            let buffer = try made ?? Self.buffer(output)
            try context.draw(LayeredCompositor.compose(instruction, at: .zero, outputSize: output) { pictures[$0] }, into: buffer)
            return buffer
        }
    }

    private static func buffer(_ size: CGSize) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(
            nil, Int(size.width), Int(size.height), kCVPixelFormatType_64RGBAHalf,
            [kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]] as CFDictionary, &made
        )
        return try #require(made)
    }

    /// How long each of `frames` drawings of it takes, in seconds, `change`
    /// made before each.
    mutating func drawingTimes(_ frames: Int, _ change: (inout PatternFixture, Int) -> Void) throws -> [Double] {
        let buffer = try Self.buffer(size)
        return try (0..<frames).map { frame in
            change(&self, frame)
            let start = CACurrentMediaTime()
            _ = try autoreleasepool { try rendered(into: buffer) }
            return CACurrentMediaTime() - start
        }
    }

    /// The frame, `quality` of its full size, over nothing.
    func draw(_ others: [DrawClip]? = nil, quality: Double = 1) throws -> Drawn {
        let buffer = try rendered(others, quality: quality)
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = try #require(CVPixelBufferGetBaseAddress(buffer))
        var drawn = Drawn(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer), pixels: [])
        drawn.pixels.reserveCapacity(drawn.width * drawn.height)
        for y in 0..<drawn.height {
            let row = base.advanced(by: y * CVPixelBufferGetBytesPerRow(buffer)).assumingMemoryBound(to: SIMD4<Float16>.self)
            for x in 0..<drawn.width { drawn.pixels.append(Color(row[x])) }
        }
        return drawn
    }

    /// A move of the pattern: a size, a turn and a fraction of a pixel.
    static func moves(_ count: Int, seed: UInt64, sizes: ClosedRange<Double> = 0.25...2.5) -> [CGAffineTransform] {
        var random = SeededGenerator(state: seed)
        return (0..<count).map { index in
            let size = sizes.lowerBound * pow(sizes.upperBound / sizes.lowerBound, Double(index) / Double(max(count - 1, 1)))
            let squeeze = index % 3 == 2 ? 0.8 : 1
            let turn = index % 4 == 0 ? 0 : Double.random(in: 0..<(2 * .pi), using: &random)
            return CGAffineTransform(scaleX: size, y: size * squeeze).concatenating(CGAffineTransform(rotationAngle: turn))
                .concatenating(CGAffineTransform(translationX: .random(in: -60...60, using: &random), y: .random(in: -60...60, using: &random)))
        }
    }
}
