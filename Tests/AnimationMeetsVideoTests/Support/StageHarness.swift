import AppKit
import Metal
import QuartzCore
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// A view with a motion stage over it, in a window off screen, with moves
/// on whatever the Mac running the test has set.
@MainActor
final class StageHarness {
    let stage = MotionStage()
    let window: NSWindow

    init(_ view: some View, size: CGSize) {
        stage.allowsMoves = { true }
        // So a move that is over was ended by what ran it, however busy the
        // Mac, and not by the stage.
        stage.longest = 3_600
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height, alignment: .topLeading).motionStage(stage))
        host.frame = CGRect(origin: .zero, size: size)
        window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
    }
}

extension CGImage {
    /// What it shows at a point, in parts of its width and height from the
    /// top left.
    func shown(x: Double, y: Double) throws -> (red: Double, green: Double, blue: Double) {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        var bytes = [UInt8](repeating: 0, count: 4)
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(
                data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.interpolationQuality = .none
            let size = CGSize(width: width, height: height)
            context.draw(self, in: CGRect(
                origin: CGPoint(x: -(x * size.width).rounded(.down), y: -((1 - y) * size.height).rounded(.down)), size: size
            ))
        }
        return (Double(bytes[0]) / 255, Double(bytes[1]) / 255, Double(bytes[2]) / 255)
    }
}

/// A layer as the system draws it, with its turns in depth, which
/// `CALayer.render(in:)` leaves out. For looking at a move partway.
@MainActor
enum LayerPictures {
    /// `layer` at `scale`, `seconds` after it is first drawn; nil without a
    /// Metal device.
    static func picture(of layer: CALayer, size: CGSize, scale: CGFloat = 2, at seconds: TimeInterval = 0) throws -> CGImage? {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        let width = Int(size.width * scale), height = Int(size.height * scale)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let texture = try #require(device.makeTexture(descriptor: descriptor))
        let root = CALayer()
        MotionStage.still {
            root.frame = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
            root.backgroundColor = .black
            let scaled = CALayer()
            scaled.anchorPoint = .zero
            scaled.bounds = CGRect(origin: .zero, size: size)
            scaled.position = .zero
            scaled.transform = CATransform3DMakeScale(scale, scale, 1)
            scaled.isGeometryFlipped = true
            layer.position = CGPoint(x: size.width / 2, y: size.height / 2)
            scaled.addSublayer(layer)
            root.addSublayer(scaled)
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let renderer = CARenderer(mtlTexture: texture, options: [kCARendererColorSpace: space, kCARendererMetalCommandQueue: queue])
        renderer.layer = root
        renderer.bounds = root.frame
        CATransaction.flush()
        let start = CACurrentMediaTime()
        for time in [start, start + seconds] {
            renderer.beginFrame(atTime: time, timeStamp: nil)
            renderer.addUpdate(renderer.bounds)
            renderer.render()
            renderer.endFrame()
        }
        // What was asked of the queue before this is done once it is.
        let buffer = try #require(queue.makeCommandBuffer())
        buffer.commit()
        buffer.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        // A renderer draws into a texture from the bottom up.
        let rows = stride(from: bytes.count - width * 4, through: 0, by: -width * 4).map { bytes[$0..<$0 + width * 4] }
        let provider = try #require(CGDataProvider(data: Data(rows.joined()) as CFData))
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }

    /// Writes `image` with the pictures `UISnapshots` makes, in a run that
    /// makes them.
    static func keep(_ image: CGImage?, _ name: String) throws {
        guard let directory = SnapshotSupport.directory, let image else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: directory.appending(path: name + ".png"))
    }
}
