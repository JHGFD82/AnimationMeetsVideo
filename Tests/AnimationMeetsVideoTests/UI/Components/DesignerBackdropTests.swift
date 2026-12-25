import AppKit
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// The art behind the designers (docs/designer-backdrops.md): there, the
/// size it is drawn to, and dim enough to read text on.
@MainActor
@Suite struct DesignerBackdropTests {
    @Test(arguments: DesignerBackdrop.Art.allCases)
    func isTheSizeOfTheLargestWindow(art: DesignerBackdrop.Art) throws {
        let page = try #require(art.page)
        #expect(DocumentPages.size(of: page) == CGSize(width: 3000, height: 1500))
    }

    @Test(arguments: DesignerBackdrop.Art.allCases)
    func theFaintestTextReadsOnAllOfIt(art: DesignerBackdrop.Art) throws {
        let page = try #require(art.page)
        let pixels = try pixels(of: page, in: CGSize(width: 3000, height: 1500), scale: 0.5)
        let text = try luminance(Design.textTertiary)
        let brightest = try #require(Set(pixels).map(luminance(ofPixel:)).max())
        #expect(BarColor.contrast(text, brightest) >= 4.5)
        // And the art is there at all: more than the bare surface.
        #expect(Set(pixels).count > 1)
    }

    /// A small area shows the art's bottom right corner at its own size.
    @Test func aSmallAreaShowsTheBottomRightCorner() throws {
        let page = try #require(DesignerBackdrop.Art.keyframeDesigner.page)
        let whole = try pixels(of: page, in: CGSize(width: 3000, height: 1500), scale: 1)
        let corner = try pixels(of: page, in: CGSize(width: 800, height: 300), scale: 1)
        // Rows come from the top.
        for row in stride(from: 0, to: 300, by: 20) {
            let start = (1200 + row) * 3000 + 2200
            let apart = zip(whole[start..<start + 800], corner[row * 800..<(row + 1) * 800]).map(difference).max()
            // The smoothing of edges can round differently between the
            // two; art a point out of place is over 20 apart.
            #expect(try #require(apart) <= 4, "row \(row)")
        }
    }

    /// How far apart two pixels are in the channel they differ most in.
    private func difference(_ a: UInt32, _ b: UInt32) -> Int {
        [0, 8, 16].map { abs(Int((a >> $0) & 0xFF) - Int((b >> $0) & 0xFF)) }.max() ?? 0
    }

    /// The art as the backdrop shows it, dimmed over its surface, in sRGB:
    /// a pixel's red, green and blue from its lowest byte up.
    private func pixels(of page: CGPDFPage, in size: CGSize, scale: CGFloat) throws -> [UInt32] {
        let width = Int(size.width * scale), height = Int(size.height * scale)
        var pixels = [UInt32](repeating: 0, count: width * height)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let surface = try #require(NSColor(Design.Surface.sunken.color).usingColorSpace(.sRGB))
        try pixels.withUnsafeMutableBytes { bytes in
            let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            let context = try #require(CGContext(
                data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: info
            ))
            context.setFillColor(surface.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.scaleBy(x: scale, y: scale)
            context.setAlpha(DesignerBackdrop.strength)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            DesignerBackdrop.draw(page, in: size, context: context)
            context.endTransparencyLayer()
        }
        return pixels
    }

    private func luminance(ofPixel pixel: UInt32) -> Double {
        BarColor.luminance(
            red: Double(pixel & 0xFF) / 255, green: Double((pixel >> 8) & 0xFF) / 255, blue: Double((pixel >> 16) & 0xFF) / 255
        )
    }

    private func luminance(_ color: Color) throws -> Double {
        let color = try #require(NSColor(color).usingColorSpace(.sRGB))
        return BarColor.luminance(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent)
    }
}
