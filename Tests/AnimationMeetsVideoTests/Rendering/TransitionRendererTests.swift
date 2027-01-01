import CoreGraphics
import CoreImage
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Draws test pictures through `TransitionRenderer` and reads back pixels.
struct RenderProbe {
    let bounds = CGRect(x: 0, y: 0, width: 64, height: 32)
    private let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

    func solid(_ red: Double, _ green: Double, _ blue: Double) -> CIImage {
        CIImage(color: CIColor(red: red, green: green, blue: blue)).cropped(to: bounds)
    }

    /// White on the left half, black on the right.
    var halves: CIImage {
        let left = CGRect(x: 0, y: 0, width: bounds.width / 2, height: bounds.height)
        return solid(1, 1, 1).cropped(to: left).composited(over: solid(0, 0, 0))
    }

    /// White on the top half, black on the bottom.
    var topHalf: CIImage {
        let top = CGRect(x: 0, y: bounds.height / 2, width: bounds.width, height: bounds.height / 2)
        return solid(1, 1, 1).cropped(to: top).composited(over: solid(0, 0, 0))
    }

    func draw(
        _ kind: TransitionKind,
        _ progress: Double,
        from a: CIImage,
        to b: CIImage,
        options: TransitionOptions? = nil,
        entering: Bool = true,
        mattes: MatteMapSet = MatteMapSet()
    ) -> CIImage {
        let frame = TransitionFrame(kind: kind, options: options ?? kind.defaultOptions, progress: progress, entering: entering)
        return TransitionRenderer.draw(frame, from: a, to: b, in: bounds, mattes: mattes)
    }

    /// The red, green and blue at a point given as fractions of the frame
    /// from its top left, from 0 to 255.
    func pixel(_ image: CIImage, x: Double, y: Double) throws -> [Int] {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let cgImage = try #require(context.createCGImage(image, from: bounds, format: .RGBA8, colorSpace: space))
        let width = cgImage.width, height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let bitmap = try #require(CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        bitmap.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        let px = min(width - 1, Int(Double(width) * x)), py = min(height - 1, Int(Double(height) * y))
        let index = (py * width + px) * 4
        return [Int(pixels[index]), Int(pixels[index + 1]), Int(pixels[index + 2])]
    }

    func isNear(_ value: [Int], _ expected: [Int], within tolerance: Int = 8) -> Bool {
        zip(value, expected).allSatisfy { abs($0 - $1) <= tolerance }
    }
}

@Suite struct TransitionRendererTests {
    let probe = RenderProbe()

    @Test(arguments: TransitionKind.allCases.filter(\.drawsTwoPictures))
    func startsOnThePictureBeforeAndEndsOnThePictureAfter(kind: TransitionKind) throws {
        let red = probe.solid(1, 0, 0), blue = probe.solid(0, 0, 1)
        for (x, y) in [(0.5, 0.5), (0.1, 0.2), (0.9, 0.8)] {
            #expect(probe.isNear(try probe.pixel(probe.draw(kind, 0, from: red, to: blue), x: x, y: y), [255, 0, 0]))
            #expect(probe.isNear(try probe.pixel(probe.draw(kind, 1, from: red, to: blue), x: x, y: y), [0, 0, 255]))
        }
    }

    /// The lines' fills: the clip on the other side of the cut, and a
    /// gradient from the center out or across. With none set, and no blur
    /// or bulge, nothing is changed.
    @Test func speedLinesAreFilledAsSet() throws {
        let bounds = probe.bounds
        let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: bounds), blue = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: bounds)
        func edge(_ progress: Double, y: Double = 0.03, _ change: (inout TransitionOptions) -> Void) throws -> [[Int]] {
            var options = TransitionKind.speedLines.defaultOptions
            options.amount = 1
            change(&options)
            let frame = TransitionFrame(kind: .speedLines, options: options, progress: progress, entering: true)
            let drawn = TransitionRenderer.draw(frame, from: red, to: blue, in: bounds)
            return try stride(from: 0.02, to: 0.99, by: 0.02).map { try probe.pixel(drawn, x: $0, y: y) }
        }
        // Before the cut, blue lines over red; after it, red over blue.
        for progress in [0.45, 0.55] {
            let pixels = try edge(progress) { $0.fill = .otherPicture }
            #expect(pixels.contains { $0[0] > 240 && $0[2] < 15 })
            #expect(pixels.contains { $0[2] > 240 && $0[0] < 15 })
        }
        // Green rises across, from none at the left.
        let across = try edge(0.45) { options in
            options.fill = .gradient
            options.gradientRun = .across
            options.secondColor = TransitionColor(red: 0, green: 1, blue: 0)
        }
        #expect((across.prefix(12).map { $0[1] }.max() ?? 0) < 90)
        #expect((across.suffix(12).map { $0[1] }.max() ?? 0) > 170)
        // Blur mixes the lines with what is between them.
        func between(_ pixels: [[Int]]) -> Int { pixels.count { (30...225).contains($0[0]) } }
        #expect(try between(edge(0.45, y: 0.3) { $0.set(.blur, to: 1, on: .speedLines) }) > between(edge(0.45, y: 0.3) { _ in }))
    }

    @Test func aDipGoesThroughItsColor() throws {
        let red = probe.solid(1, 0, 0), blue = probe.solid(0, 0, 1)
        #expect(probe.isNear(try probe.pixel(probe.draw(.dipToColor, 0.25, from: red, to: blue), x: 0.5, y: 0.5), [128, 0, 0]))
        #expect(probe.isNear(try probe.pixel(probe.draw(.dipToColor, 0.5, from: red, to: blue), x: 0.5, y: 0.5), [0, 0, 0]))
        #expect(probe.isNear(try probe.pixel(probe.draw(.dipToColor, 0.75, from: red, to: blue), x: 0.5, y: 0.5), [0, 0, 128]))
        var white = TransitionKind.dipToColor.defaultOptions
        white.color = .white
        let middle = probe.draw(.dipToColor, 0.5, from: red, to: blue, options: white)
        #expect(probe.isNear(try probe.pixel(middle, x: 0.5, y: 0.5), [255, 255, 255]))
    }

    @Test func anAdditiveDissolveAddsThePicturesHalfway() throws {
        let middle = probe.draw(.additiveDissolve, 0.5, from: probe.solid(1, 0, 0), to: probe.solid(0, 0, 1))
        #expect(probe.isNear(try probe.pixel(middle, x: 0.5, y: 0.5), [255, 0, 255]))
    }

    @Test func aChannelDissolveCrossesRedFirstAndBlueLast() throws {
        let middle = try probe.pixel(probe.draw(.channelDissolve, 0.5, from: probe.solid(0, 0, 0), to: probe.solid(1, 1, 1)), x: 0.5, y: 0.5)
        #expect(probe.isNear(middle, [212, 128, 42], within: 12))
    }

    @Test func aBlurDissolveSoftensEdgesHalfway() throws {
        var strong = TransitionKind.blurDissolve.defaultOptions
        strong.amount = 1
        let middle = probe.draw(.blurDissolve, 0.5, from: probe.halves, to: probe.halves, options: strong)
        let justRight = try probe.pixel(middle, x: 0.53, y: 0.5)
        #expect(justRight[0] > 15 && justRight[0] < 200)
        let colors = probe.draw(.blurDissolve, 0.5, from: probe.solid(1, 0, 0), to: probe.solid(0, 0, 1))
        #expect(probe.isNear(try probe.pixel(colors, x: 0.5, y: 0.5), [128, 0, 128]))
    }

    // MARK: Wipes

    /// Whether the point shows blue, the picture after, rather than red.
    private func showsAfter(_ image: CIImage, x: Double, y: Double) throws -> Bool {
        let value = try probe.pixel(image, x: x, y: y)
        return value[2] > 200 && value[0] < 55
    }

    private func wipe(_ kind: TransitionKind, _ progress: Double, _ change: (inout TransitionOptions) -> Void = { _ in }) -> CIImage {
        var options = kind.defaultOptions
        change(&options)
        return probe.draw(kind, progress, from: probe.solid(1, 0, 0), to: probe.solid(0, 0, 1), options: options)
    }

    @Test func anIrisOpensFromItsCenter() throws {
        for shape in IrisShape.allCases {
            let half = wipe(.iris, 0.5) { $0.shape = shape }
            #expect(try showsAfter(half, x: 0.5, y: 0.5))
            #expect(try !showsAfter(half, x: 0.02, y: 0.05))
        }
        let offCenter = wipe(.iris, 0.2) { $0.center = CGPoint(x: 0.2, y: 0.25) }
        #expect(try showsAfter(offCenter, x: 0.2, y: 0.25))
        #expect(try !showsAfter(offCenter, x: 0.8, y: 0.75))
    }

    @Test func aClockWipeSweepsClockwiseFromTwelve() throws {
        let quarter = wipe(.clockWipe, 0.3)
        #expect(try showsAfter(quarter, x: 0.6, y: 0.1))
        #expect(try !showsAfter(quarter, x: 0.4, y: 0.1))
        #expect(try !showsAfter(quarter, x: 0.4, y: 0.9))
    }

    @Test func blindsOpenEachStripFromItsSide() throws {
        let right = wipe(.blinds, 0.5) { $0.count = 2; $0.direction = .right }
        #expect(try showsAfter(right, x: 0.1, y: 0.5))
        #expect(try !showsAfter(right, x: 0.4, y: 0.5))
        #expect(try showsAfter(right, x: 0.6, y: 0.5))
        #expect(try !showsAfter(right, x: 0.9, y: 0.5))
        let up = wipe(.blinds, 0.5) { $0.count = 2; $0.direction = .up }
        // Each strip opens from its bottom.
        #expect(try showsAfter(up, x: 0.5, y: 0.9))
        #expect(try !showsAfter(up, x: 0.5, y: 0.6))
    }

    @Test func aDiagonalGridTurnsTheTopLeftFirst() throws {
        let early = wipe(.grid, 0.3) { $0.order = .diagonal }
        #expect(try showsAfter(early, x: 0.05, y: 0.1))
        #expect(try !showsAfter(early, x: 0.95, y: 0.9))
    }

    @Test func aMatteWipeOfNoiseRevealsScatteredParts() throws {
        let half = wipe(.matteWipe, 0.5)
        var shown = 0
        for row in 0..<4 {
            for col in 0..<8 where try showsAfter(half, x: (Double(col) + 0.5) / 8, y: (Double(row) + 0.5) / 4) {
                shown += 1
            }
        }
        #expect(shown > 4 && shown < 28)
    }

    /// As many of its blocks as it has got through, from the first frame.
    @Test(arguments: [0.1, 0.25, 0.5, 0.75, 0.9]) func aMatteWipeOfNoiseUncoversEvenly(progress: Double) throws {
        let drawn = wipe(.matteWipe, progress)
        var blue = 0
        for row in 0..<16 {
            for col in 0..<32 { blue += try probe.pixel(drawn, x: (Double(col) + 0.5) / 32, y: (Double(row) + 0.5) / 16)[2] }
        }
        // The edge between shown and hidden is soft past both ends.
        let share = Double(blue) / Double(255 * 16 * 32)
        #expect(abs(share - (progress * 1.2 - 0.1)) < 0.08)
    }

    /// Between two pictures of one gray, waves have nothing to carry: no
    /// part is lightened, and none is missing at the frame's edges.
    @Test(arguments: [0.05, 0.3, 0.6, 0.95]) func aRippleKeepsThePicturesBrightness(progress: Double) throws {
        let gray = probe.solid(0.4, 0.4, 0.4)
        let drawn = probe.draw(.ripple, progress, from: gray, to: gray)
        for row in 0..<32 {
            for col in 0..<64 where row % 31 == 0 || col % 9 == 0 {
                let red = try probe.pixel(drawn, x: (Double(col) + 0.5) / 64, y: (Double(row) + 0.5) / 32)[0]
                #expect(abs(red - 102) <= 2, "\(red) at \(col), \(row)")
            }
        }
    }

    @Test func aMatteWipeRevealsTheBrightPartsOfItsMapFirst() throws {
        let id = UUID()
        var options = TransitionKind.matteWipe.defaultOptions
        options.matte = .clip(id)
        let early = probe.draw(.matteWipe, 0.3, from: probe.solid(1, 0, 0), to: probe.solid(0, 0, 1), options: options,
                               mattes: MatteMapSet(images: [id: probe.halves]))
        #expect(try showsAfter(early, x: 0.2, y: 0.5))
        #expect(try !showsAfter(early, x: 0.8, y: 0.5))
    }

    // MARK: Moves

    @Test func aPushMovesBothPicturesTogether() throws {
        let right = wipe(.push, 0.5) { $0.direction = .right }
        #expect(try showsAfter(right, x: 0.25, y: 0.5))
        #expect(try !showsAfter(right, x: 0.75, y: 0.5))
        let up = wipe(.push, 0.5) { $0.direction = .up }
        #expect(try showsAfter(up, x: 0.5, y: 0.75))
        #expect(try !showsAfter(up, x: 0.5, y: 0.25))
    }

    private func crossZoom(_ change: (inout TransitionOptions) -> Void) -> TransitionOptions {
        var options = TransitionKind.crossZoom.defaultOptions
        options.amount = 0
        change(&options)
        return options
    }

    /// Going back, the picture before is under half its size at 0.42: its
    /// left half's edge stays at the center, and past its own edges its
    /// mirror image shows, never bare black.
    @Test func aCrossZoomGoingBackMirrorsThePictureThatShrinks() throws {
        let red = probe.solid(1, 0, 0), blue = probe.solid(0, 0, 1)
        for motion in [ZoomMotion.forward, .back] {
            for center in [CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1)] {
                let options = crossZoom { $0.zoomMotion = motion; $0.center = center }
                for (x, y) in [(0.01, 0.02), (0.99, 0.02), (0.01, 0.98), (0.99, 0.98), (0.5, 0.5)] {
                    let before = probe.draw(.crossZoom, 0.42, from: red, to: blue, options: options)
                    let after = probe.draw(.crossZoom, 0.58, from: red, to: blue, options: options)
                    #expect(probe.isNear(try probe.pixel(before, x: x, y: y), [255, 0, 0]))
                    #expect(probe.isNear(try probe.pixel(after, x: x, y: y), [0, 0, 255]))
                }
            }
        }
        // White on the left: zoomed out about the left edge, its mirror
        // image puts white at the right edge again.
        let back = crossZoom { $0.zoomMotion = .back; $0.center = CGPoint(x: 0, y: 0.5) }
        let shrunk = probe.draw(.crossZoom, 0.43, from: probe.halves, to: blue, options: back)
        #expect(probe.isNear(try probe.pixel(shrunk, x: 0.1, y: 0.5), [255, 255, 255]))
        #expect(probe.isNear(try probe.pixel(shrunk, x: 0.55, y: 0.5), [0, 0, 0]))
        #expect(probe.isNear(try probe.pixel(shrunk, x: 0.98, y: 0.5), [255, 255, 255]))
    }

    /// The picture after grows into place going forward and shrinks into
    /// place going back: an edge right of the center starts nearer to it,
    /// or farther from it, than where it ends.
    @Test func aCrossZoomKeepsItsWayThroughTheCut() throws {
        let center = CGPoint(x: 0, y: 0.5), red = probe.solid(1, 0, 0)
        let forward = probe.draw(.crossZoom, 0.6, from: red, to: probe.halves, options: crossZoom { $0.zoomMotion = .forward; $0.center = center })
        let back = probe.draw(.crossZoom, 0.6, from: red, to: probe.halves, options: crossZoom { $0.zoomMotion = .back; $0.center = center })
        #expect(probe.isNear(try probe.pixel(forward, x: 0.42, y: 0.5), [0, 0, 0]))
        #expect(probe.isNear(try probe.pixel(back, x: 0.7, y: 0.5), [255, 255, 255]))
    }

    @Test func aCrossZoomsFringingPartsTheColorsAtAnEdge() throws {
        let options = crossZoom { $0.zoomMotion = .forward; $0.center = CGPoint(x: 0, y: 0.5) }
        var fringed = options
        fringed.fringing = 1
        let plain = probe.draw(.crossZoom, 0.3, from: probe.halves, to: probe.solid(0, 0, 0), options: options)
        let parted = probe.draw(.crossZoom, 0.3, from: probe.halves, to: probe.solid(0, 0, 0), options: fringed)
        var most = 0
        for step in 0..<64 {
            let x = (Double(step) + 0.5) / 64
            let gray = try probe.pixel(plain, x: x, y: 0.5), color = try probe.pixel(parted, x: x, y: 0.5)
            #expect(abs(gray[0] - gray[2]) <= 2)
            most = max(most, color[0] - color[2])
        }
        #expect(most > 200)
    }

    @Test func aCrossZoomsBulgeSwellsTheMiddle() throws {
        // A white bar about the center, which swelling makes wider.
        let bar = probe.solid(1, 1, 1).cropped(to: CGRect(x: 26, y: 0, width: 12, height: 32)).composited(over: probe.solid(0, 0, 0))
        func width(_ bulge: Double) throws -> Int {
            let image = probe.draw(.crossZoom, 0.2, from: bar, to: bar, options: crossZoom { $0.bulge = bulge })
            return try (0..<64).filter { try probe.pixel(image, x: (Double($0) + 0.5) / 64, y: 0.5)[0] > 127 }.count
        }
        #expect(try width(1) > width(0))
    }

    /// A bulge adds to a zoom rather than undoing it: it makes the middle
    /// of the enlarged picture wider and of the shrunk one narrower.
    @Test func aCrossZoomsBulgePinchesThePictureThatShrinks() throws {
        let bar = probe.solid(1, 1, 1).cropped(to: CGRect(x: 20, y: 0, width: 24, height: 32)).composited(over: probe.solid(0, 0, 0))
        func width(_ motion: ZoomMotion, bulge: Double) throws -> Int {
            let image = probe.draw(.crossZoom, 0.6, from: bar, to: bar, options: crossZoom { $0.zoomMotion = motion; $0.bulge = bulge })
            // The middle bar only, not its mirror images.
            var count = 0
            for step in [-1, 1] {
                var column = step < 0 ? 31 : 32
                while (0..<64).contains(column), try probe.pixel(image, x: (Double(column) + 0.5) / 64, y: 0.5)[0] > 127 {
                    count += 1
                    column += step
                }
            }
            return count
        }
        #expect(try width(.forward, bulge: 1) < width(.forward, bulge: 0))
        #expect(try width(.forward, bulge: 0) < 24)
        #expect(try width(.back, bulge: 1) > width(.back, bulge: 0))
    }

    @Test func aSplitOpensThePictureBeforeFromTheMiddle() throws {
        let sideways = wipe(.split, 0.5) { $0.direction = .left }
        #expect(try showsAfter(sideways, x: 0.5, y: 0.5))
        #expect(try !showsAfter(sideways, x: 0.1, y: 0.5))
        #expect(try !showsAfter(sideways, x: 0.9, y: 0.5))
        let upright = wipe(.split, 0.5) { $0.direction = .down }
        #expect(try showsAfter(upright, x: 0.5, y: 0.5))
        #expect(try !showsAfter(upright, x: 0.5, y: 0.05))
    }

    // MARK: 3D

    /// Whether the point shows red, the picture before.
    private func showsBefore(_ image: CIImage, x: Double, y: Double) throws -> Bool {
        let value = try probe.pixel(image, x: x, y: y)
        return value[0] > 200 && value[2] < 55
    }

    @Test func aFlipShowsTheFrontThenTheBack() throws {
        let early = wipe(.flip, 0.25)
        #expect(try showsBefore(early, x: 0.5, y: 0.5))
        // Turned, the card no longer reaches the edge it turns away from.
        let side = try probe.pixel(early, x: 0.02, y: 0.5)
        #expect(side.allSatisfy { $0 < 20 })
        #expect(try showsAfter(wipe(.flip, 0.75), x: 0.5, y: 0.5))
    }

    @Test func aCubeBringsTheNextFaceInFromTheSideItMovesAwayFrom() throws {
        let left = wipe(.cube, 0.5) { $0.direction = .left }
        #expect(try showsBefore(left, x: 0.25, y: 0.5))
        #expect(try showsAfter(left, x: 0.75, y: 0.5))
        let up = wipe(.cube, 0.5) { $0.direction = .up }
        #expect(try showsBefore(up, x: 0.5, y: 0.25))
        #expect(try showsAfter(up, x: 0.5, y: 0.75))
    }

    @Test func aPageCurlIsNeitherPictureAloneHalfway() throws {
        // The curled page and its shaded back cover parts of both.
        let half = wipe(.pageCurl, 0.5)
        var before = 0, after = 0
        for x in [0.1, 0.5, 0.9] {
            for y in [0.2, 0.8] {
                if try showsBefore(half, x: x, y: y) { before += 1 }
                if try showsAfter(half, x: x, y: y) { after += 1 }
            }
        }
        #expect(before < 6 && after < 6)
    }

    // MARK: Stylized

    @Test func pixelatingTurnsAnEdgeIntoBlocksHalfway() throws {
        var strong = TransitionKind.pixelate.defaultOptions
        strong.amount = 1
        let middle = probe.draw(.pixelate, 0.5, from: probe.halves, to: probe.halves, options: strong)
        // Blocks about 7 points wide straddle the edge at the middle, so a
        // point just left of it may turn black and one just right white;
        // either way each block is one flat value.
        let values = try (0..<8).map { try probe.pixel(middle, x: 0.40 + Double($0) * 0.025, y: 0.5)[0] }
        #expect(values.allSatisfy { $0 < 20 || $0 > 235 })
    }

    @Test func aGlitchIsTheSameEachTimeItPlays() throws {
        let first = wipe(.glitch, 0.4)
        let second = wipe(.glitch, 0.4)
        for (x, y) in [(0.1, 0.1), (0.5, 0.5), (0.9, 0.7)] {
            #expect(try probe.pixel(first, x: x, y: y) == probe.pixel(second, x: x, y: y))
        }
    }
}
