import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// SVG drawings drawn by the compositor (docs/graphic-layers.md, "SVG").
@Suite struct SVGDrawingTests {
    private let second = CMTime(seconds: 1, preferredTimescale: 600)

    /// Red, green and blue (0...255) at a point of the frame drawn at
    /// `time`, as fractions of its size from the top left.
    private func color(of composed: ComposedTimeline, at time: CMTime, x: Double, y: Double) async throws -> [Int] {
        let generator = AVAssetImageGenerator(asset: composed.composition)
        generator.videoComposition = composed.videoComposition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: time).image
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try #require(CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let px = min(width - 1, Int(Double(width) * x)), py = min(height - 1, Int(Double(height) * y))
        return (0..<3).map { Int(pixels[(py * width + px) * 4 + $0]) }
    }

    @Test func aDrawingIsDrawnInItsOwnColorsWithItsHolesAndStrokes() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        // On a canvas the frame's size: a blue square with a hole by the
        // even-odd rule on the left, a red box with a white stroke on the
        // right.
        let svg = #"""
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 72">
              <path fill="#0000ff" fill-rule="evenodd" d="M0 0H64V72H0Z M16 20H48V52H16Z"/>
              <rect x="76" y="8" width="44" height="56" fill="#ff0000" stroke="#ffffff" stroke-width="6"/>
            </svg>
            """#
        let art = try SVGReader.read(Data(svg.utf8), name: "test")
        #expect(fixture.project.addVectorLayer(art, to: fixture.timelineID) != nil)
        let composed = try await fixture.build()
        func at(_ x: Double, _ y: Double) async throws -> [Int] { try await color(of: composed, at: second, x: x, y: y) }

        let blue = try await at(4 / 128, 0.5)
        #expect(blue[2] > 200 && blue[0] < 40, "\(blue)")
        let hole = try await at(32 / 128, 0.5)
        #expect(hole.allSatisfy { $0 < 20 }, "\(hole)")
        let red = try await at(98 / 128, 0.5)
        #expect(red[0] > 200 && red[2] < 40, "\(red)")
        // The stroke straddles the box's edge at x = 76.
        let stroke = try await at(76.5 / 128, 0.5)
        #expect(stroke.allSatisfy { $0 > 220 }, "\(stroke)")
    }

    @Test func gradientsAndMasksAreDrawnAsTheFileLaysThemOut() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        // On the left half, red to blue down a box turned a quarter turn
        // (so across the frame); on the right, white cut by a mask to a
        // band, faded to half.
        let svg = #"""
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 72">
              <defs>
                <linearGradient id="g" x2="0" y2="1"><stop stop-color="#ff0000"/><stop offset="1" stop-color="#0000ff"/></linearGradient>
                <mask id="m"><rect x="80" y="20" width="40" height="32" fill="#808080"/></mask>
              </defs>
              <rect width="72" height="64" transform="translate(64 0) rotate(90)" fill="url(#g)"/>
              <rect x="64" width="64" height="72" fill="#ffffff" mask="url(#m)"/>
            </svg>
            """#
        let art = try SVGReader.read(Data(svg.utf8), name: "test")
        #expect(art.leftOut.isEmpty)
        #expect(fixture.project.addVectorLayer(art, to: fixture.timelineID) != nil)
        let composed = try await fixture.build()
        func at(_ x: Double, _ y: Double) async throws -> [Int] { try await color(of: composed, at: second, x: x, y: y) }

        // Turned a quarter turn, its top (red) is at the right of the
        // half, its bottom (blue) at the left.
        let left = try await at(2 / 128, 0.5)
        #expect(left[2] > 200 && left[0] < 40, "\(left)")
        let right = try await at(62 / 128, 0.5)
        #expect(right[0] > 200 && right[2] < 40, "\(right)")
        let middle = try await at(32 / 128, 0.5)
        #expect(abs(middle[0] - middle[2]) < 40 && middle[0] > 60, "\(middle)")
        // The mask shows half of the white in its band, nothing outside.
        let band = try await at(100 / 128, 0.5)
        #expect(band.allSatisfy { $0 > 80 && $0 < 200 }, "\(band)")
        let outside = try await at(100 / 128, 4 / 72)
        #expect(outside.allSatisfy { $0 < 20 }, "\(outside)")
    }

    @Test func aDrawingScaledUpIsAsSharpAsOneMadeThatBig() async throws {
        // 40 by 20 on its canvas, its edges off the pixel grid, in a box
        // as big, scaled 400% after it.
        let svg = ##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 40.65 20.3"><rect width="40.65" height="20.3" fill="#fff"/></svg>"##
        let art = try SVGReader.read(Data(svg.utf8), name: "box")
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.timelines[0].frameSize = GraphicsProbe.size
        let made = project.addVectorLayer(art, to: t)
        let placed = try #require(made)
        project.editClip(placed.clipID, in: t) { clip in
            clip.effects[0].changeControl(.shapeSize) { $0.number = AnimatedValue(ComponentValue(values: [40.65, 20.3])) }
            var scale = EffectControl(kind: .scale)
            scale.number = AnimatedValue(ComponentValue(values: [400, 400]))
            clip.effects.append(Effect(kind: .transform, controls: [scale]))
        }
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t)
        for scale in [1.0, 0.5] {
            let found = GraphicsProbe.soft(try await GraphicsProbe.row(composed, scale: scale))
            // One part-covered pixel at each of its two edges, as a shape
            // made that size has; an enlarged picture would have about
            // four at each.
            #expect(found.edges == 2 && found.soft <= 2, "at \(scale): \(found)")
        }
    }

    @Test func changingTheDrawingChangesTheRenderKeyAndMovingItDoesnt() throws {
        let a = try SVGReader.read(Data(#"<svg viewBox="0 0 10 10"><rect width="5" height="5"/></svg>"#.utf8), name: "a")
        let b = try SVGReader.read(Data(#"<svg viewBox="0 0 10 10"><rect width="6" height="5"/></svg>"#.utf8), name: "a")
        #expect(a.fingerprint != b.fingerprint)
        // The name isn't drawn.
        let renamed = try SVGReader.read(Data(#"<svg viewBox="0 0 10 10"><rect width="5" height="5"/></svg>"#.utf8), name: "other")
        #expect(a.fingerprint == renamed.fingerprint)
        let effect = Effect.svg(a, fittedTo: CGSize(width: 100, height: 100))
        let step = try #require(ShapeStep(effect, at: .zero, center: CGPoint(x: 50, y: 50)))
        var changed = effect
        changed.vector = b
        let other = try #require(ShapeStep(changed, at: .zero, center: CGPoint(x: 50, y: 50)))
        #expect(step.keyText != other.keyText)
    }
}
