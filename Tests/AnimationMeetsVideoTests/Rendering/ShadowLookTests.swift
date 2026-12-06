import AppKit
import CoreImage
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The looks of the Shadows category (docs/effects-shadow.md), drawn with
/// their alpha on a red square over nothing, and on a gray field.
@Suite struct ShadowLookTests {
    private typealias Color = SIMD4<Float>

    private static let kinds = ["dropShadow", "innerShadow", "longShadow", "castShadow", "contactShadow", "patternShadow"]
    /// Those drawn behind the picture, with a Show control.
    private static let behind = ["dropShadow", "longShadow", "castShadow", "contactShadow"]
    private static let size = 96
    private static let canvas = CGRect(x: 0, y: 0, width: size, height: size)

    /// A red square, 32 pixels on a side, in the middle: 32 to 63 across
    /// and down, so its base is 16 below the middle.
    private static let square = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 32, y: 32, width: 32, height: 32))
    private static let field = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: canvas)
    private static let red = Color(1, 0, 0, 1)

    private func shadow(_ kind: String, _ settings: [String: [Double]] = [:], choices: [String: String] = [:]) -> Effect {
        look(EffectKind(package: kind), settings, choices: choices)
    }

    /// `effect` drawn on `picture`, premultiplied, rows from the top.
    private func draw(
        _ effect: Effect, on picture: CIImage = square, space: ProjectColorSpace = .rec709, at seconds: Double = 0
    ) throws -> [Color] {
        let step = try #require(LookStep(effect, at: CMTime(seconds: seconds, preferredTimescale: 600)))
        let drawn = LookRenderer.apply(
            step, to: picture, over: picture.extent, canvas: Self.canvas, frame: Self.canvas, scale: 1, space: space
        )
        var pixels = [Color](repeating: .zero, count: Self.size * Self.size)
        CIContext(options: [.workingColorSpace: NSNull()]).render(
            drawn, toBitmap: &pixels, rowBytes: Self.size * 16, bounds: Self.canvas, format: .RGBAf, colorSpace: nil
        )
        return pixels
    }

    private func pixel(_ colors: [Color], _ x: Int, _ y: Int) -> Color { colors[y * Self.size + x] }

    @Test func theShadowsShipInTheirCategoryInOrder() throws {
        let listed = EffectKind.all.filter { $0.category == .shadow }.map(\.rawValue)
        #expect(listed == Self.kinds)
        for kind in Self.kinds {
            let package = try #require(EffectKind(package: kind).definition.package, "\(kind)")
            #expect(PackageKernels.problem(for: package) == nil, "\(kind)")
            #expect(NSImage(systemSymbolName: package.definition.systemImage, accessibilityDescription: nil) != nil, "\(kind)")
            #expect(shadow(kind, ["amount": [0]]).isNoOp, "\(kind)")
        }
    }

    @Test(arguments: behind) func aShadowBehindLeavesThePictureAndCanShowAlone(_ kind: String) throws {
        let ground = ["shadowGround": [0.0, 16.0]]
        let both = try draw(shadow(kind, ground))
        #expect(close(pixel(both, 48, 48), Self.red, tolerance: 0.002))
        // Black, so only its alpha shows.
        let outside = both.indices.filter { !((32..<64).contains($0 % Self.size) && (32..<64).contains($0 / Self.size)) }
        #expect(outside.contains { both[$0].w > 0.2 })
        #expect(outside.allSatisfy { both[$0].x < 0.002 })
        let alone = try draw(shadow(kind, ground, choices: ["shadowShow": "shadow"]))
        #expect(alone.allSatisfy { $0.x < 0.002 })
        #expect(alone.contains { $0.w > 0.2 })
    }

    @Test func aDropShadowFallsTowardItsAngle() throws {
        let hard: [String: [Double]] = ["shadowDistance": [10], "shadowSoftness": [0], "shadowOpacity": [50]]
        let right = try draw(shadow("dropShadow", hard.merging(["shadowAngle": [0]]) { $1 }))
        #expect(close(pixel(right, 70, 48), Color(0, 0, 0, 0.5), tolerance: 0.002))
        #expect(pixel(right, 76, 48).w < 0.002)
        #expect(pixel(right, 28, 48).w < 0.002)
        // Clockwise: 90° is down the screen.
        let down = try draw(shadow("dropShadow", hard.merging(["shadowAngle": [90]]) { $1 }))
        #expect(pixel(down, 48, 70).w > 0.49)
        #expect(pixel(down, 48, 28).w < 0.002)
        // Its spread fills in a soft edge.
        let soft = try draw(shadow("dropShadow", ["shadowDistance": [0], "shadowSoftness": [12]]))
        let spread = try draw(shadow("dropShadow", ["shadowDistance": [0], "shadowSoftness": [12], "shadowSpread": [80]]))
        #expect(pixel(spread, 68, 48).w > pixel(soft, 68, 48).w + 0.2)
    }

    @Test func aShadowsColorIsTheSameLightInHDR() throws {
        let white: [String: [Double]] = [
            "shadowAngle": [0], "shadowDistance": [10], "shadowSoftness": [0], "shadowOpacity": [100], "shadowColor": [1, 1, 1, 1],
        ]
        let drawn = try draw(shadow("dropShadow", white), space: .rec2020PQ)
        // Reference white, 203 nits, as a PQ signal.
        #expect(abs(pixel(drawn, 70, 48).x - 0.5807) < 0.003)
    }

    @Test func anInnerShadowShadesTheEdgesItComesFromAndKeepsTheAlpha() throws {
        let drawn = try draw(shadow("innerShadow", ["shadowAngle": [0], "shadowDistance": [6], "shadowSoftness": [2], "shadowOpacity": [100]]))
        #expect(pixel(drawn, 34, 48).x < 0.05)
        #expect(close(pixel(drawn, 58, 48), Self.red, tolerance: 0.002))
        #expect(pixel(drawn, 34, 48).w > 0.998)
        #expect(pixel(drawn, 28, 48).w < 0.002)
        // Footage filling the canvas is shaded along its edges.
        let filled = try draw(shadow("innerShadow", ["shadowDistance": [0], "shadowSoftness": [12]]), on: Self.field)
        #expect(pixel(filled, 0, 48).x < 0.4)
        #expect(abs(pixel(filled, 48, 48).x - 0.5) < 0.002)
    }

    @Test func aLongShadowIsSolidAlongItsLengthAndFades() throws {
        let sweep: [String: [Double]] = ["shadowAngle": [0], "shadowLength": [24], "shadowOpacity": [100]]
        let solid = try draw(shadow("longShadow", sweep.merging(["shadowFade": [0]]) { $1 }))
        for x in 64..<86 { #expect(pixel(solid, x, 48).w > 0.99, "\(x)") }
        #expect(pixel(solid, 90, 48).w < 0.002)
        #expect(pixel(solid, 28, 48).w < 0.002)
        #expect(pixel(solid, 70, 70).w < 0.002)
        // Evenly, from all of it to none.
        let fading = try draw(shadow("longShadow", sweep))
        #expect(abs(pixel(fading, 76, 48).w - 0.5) < 0.08)
        #expect(pixel(fading, 65, 48).w > 0.85)
        #expect(pixel(fading, 86, 48).w < 0.15)
        // A half clear picture's is as long, and half as dark.
        let half = Self.square.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.5)])
        let faint = try draw(shadow("longShadow", sweep), on: half)
        #expect(abs(pixel(faint, 76, 48).w - 0.25) < 0.04)
        // No length, no shadow.
        let none = try draw(shadow("longShadow", ["shadowLength": [0]]))
        #expect(pixel(none, 66, 48).w < 0.002)
    }

    @Test func aCastShadowLiesOnTheGroundAndSoftensAwayFromIt() throws {
        let cast: [String: [Double]] = [
            "shadowGround": [0, 16], "shadowAngle": [90], "shadowLength": [80], "shadowFade": [0], "shadowOpacity": [100],
        ]
        let front = try draw(shadow("castShadow", cast.merging(["shadowSoftness": [0]]) { $1 }))
        // 32 tall at 80% is 25 pixels down from the base at 64.
        #expect(pixel(front, 48, 66).w > 0.99)
        #expect(pixel(front, 48, 86).w > 0.99)
        #expect(pixel(front, 48, 92).w < 0.002)
        #expect(pixel(front, 48, 28).w < 0.002)
        // Leaning right, its far end has moved and its near end hasn't.
        let leaning = try draw(shadow("castShadow", cast.merging(["shadowAngle": [45], "shadowSoftness": [0]]) { $1 }))
        #expect(pixel(leaning, 34, 64).w > 0.9)
        #expect(pixel(leaning, 34, 78).w < 0.002)
        #expect(pixel(leaning, 74, 78).w > 0.99)
        // Soft at the far end only.
        let soft = try draw(shadow("castShadow", cast.merging(["shadowSoftness": [40]]) { $1 }))
        #expect(pixel(soft, 33, 64).w > 0.95)
        let far = pixel(soft, 33, 84).w
        #expect(far > 0.1 && far < 0.9)
        // Behind, it shows above the ground beside the picture.
        let behind = try draw(shadow("castShadow", cast.merging(["shadowAngle": [-30], "shadowSoftness": [0]]) { $1 }))
        #expect(pixel(behind, 70, 56).w > 0.99)
        #expect(pixel(behind, 48, 70).w < 0.002)
    }

    @Test func aContactShadowFadesAsThePictureLifts() throws {
        let contact: [String: [Double]] = [
            "shadowGround": [0, 16], "shadowReach": [40], "shadowDepth": [5], "shadowSoftness": [0], "shadowOpacity": [100],
        ]
        let resting = try draw(shadow("contactShadow", contact))
        #expect(pixel(resting, 48, 66).w > 0.95)
        #expect(pixel(resting, 48, 72).w < 0.002)
        #expect(pixel(resting, 20, 66).w < 0.002)
        let lifted = try draw(shadow("contactShadow", contact), on: Self.square.transformed(by: CGAffineTransform(translationX: 0, y: 20)))
        #expect(abs(pixel(lifted, 48, 66).w - 0.5) < 0.05)
        let gone = try draw(shadow("contactShadow", contact), on: Self.square.transformed(by: CGAffineTransform(translationX: 0, y: 41)))
        #expect(pixel(gone, 48, 66).w < 0.002)
    }

    @Test(arguments: ["blinds", "window", "leaves"]) func aPatternShadowDarkensPartsOfThePicture(_ pattern: String) throws {
        let choices = ["shadowPattern": pattern]
        let sharp: [String: [Double]] = ["shadowSoftness": [0], "shadowOpacity": [100]]
        let drawn = try draw(shadow("patternShadow", sharp, choices: choices), on: Self.field)
        #expect(drawn.contains { abs($0.x - 0.5) < 0.002 })
        #expect(drawn.contains { $0.x < 0.02 })
        #expect(drawn.allSatisfy { $0.w > 0.998 && $0.x < 0.502 })
        // Nothing where there is no picture.
        let onSquare = try draw(shadow("patternShadow", sharp, choices: choices))
        #expect(pixel(onSquare, 4, 4).w < 0.002)
        // Still unless it sways.
        let still = try draw(shadow("patternShadow", sharp, choices: choices), on: Self.field, at: 1)
        #expect(zip(drawn, still).allSatisfy { close($0, $1, tolerance: 0.001) })
        let swaying = shadow("patternShadow", sharp.merging(["shadowSway": [0.25]]) { $1 }, choices: choices)
        let before = try draw(swaying, on: Self.field)
        let after = try draw(swaying, on: Self.field, at: 1)
        #expect(zip(before, after).contains { !close($0, $1, tolerance: 0.05) })
    }

    /// Each shadow at its defaults, on a title or a plain wall, as PNGs to
    /// look at: `SNAPSHOT_DIR=<folder> swift test --filter ShadowLookTests`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] != nil)) func snapshots() throws {
        let folder = URL(filePath: try #require(ProcessInfo.processInfo.environment["SNAPSHOT_DIR"]))
        let frame = CGRect(x: 0, y: 0, width: 960, height: 540)
        let canvas = frame.insetBy(dx: -480, dy: -270)
        let bitmap = try #require(CGContext(
            data: nil, width: 960, height: 540, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let text = NSAttributedString(string: "Shadow", attributes: [
            .font: NSFont.boldSystemFont(ofSize: 120), .foregroundColor: NSColor(red: 1, green: 0.6, blue: 0.2, alpha: 1),
        ])
        // Its baseline where the Ground controls start, 43 below the middle.
        bitmap.textPosition = CGPoint(x: 250, y: 227)
        CTLineDraw(CTLineCreateWithAttributedString(text), bitmap)
        let title = CIImage(cgImage: try #require(bitmap.makeImage()), options: [.colorSpace: NSNull()])
        let wall = CIImage(color: CIColor(red: 0.8, green: 0.82, blue: 0.85)).cropped(to: frame)
        let context = CIContext(options: [.workingColorSpace: NSNull()])
        var cases: [(String, Effect, CIImage)] = Self.kinds.filter { $0 != "patternShadow" }.map { ($0, shadow($0), title) }
        for pattern in ["blinds", "window", "leaves"] {
            cases.append(("patternShadow-\(pattern)", shadow("patternShadow", choices: ["shadowPattern": pattern]), wall))
        }
        for (name, effect, picture) in cases {
            let step = try #require(LookStep(effect, at: .zero))
            let drawn = LookRenderer.apply(
                step, to: picture, over: picture.extent, canvas: canvas, frame: frame, scale: 1, space: .rec709
            ).composited(over: wall)
            let image = try #require(context.createCGImage(drawn, from: frame))
            let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try png.write(to: folder.appending(path: "\(name).png"))
        }
    }
}
