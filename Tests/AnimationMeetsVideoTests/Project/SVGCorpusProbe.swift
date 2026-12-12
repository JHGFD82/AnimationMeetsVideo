import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Reads real SVG files and draws each as the app does, against AppKit's
/// own drawing of it (`NSImage`, Apple's SVG renderer) at the same size:
/// what reads, what is refused and why, what is left out, how long a read
/// takes, and how far the two drawings differ, the worst named. A list of
/// paths, one a line, or a folder searched for `.svg` files:
///
///     SVG_CORPUS=<file or folder> swift test --filter SVGCorpusProbe
///
/// Differences are mean levels (0...255) of premultiplied RGBA at 96
/// pixels on the long side, over the files AppKit draws.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SVG_CORPUS"] != nil))
struct SVGCorpusProbe {
    static let side = 96

    static func files() throws -> [URL] {
        let given = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["SVG_CORPUS"]))
        var isFolder: ObjCBool = false
        FileManager.default.fileExists(atPath: given.path, isDirectory: &isFolder)
        if isFolder.boolValue {
            let found = FileManager.default.enumerator(at: given, includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL }.filter { $0.pathExtension.lowercased() == "svg" } ?? []
            return found
        }
        return try String(contentsOf: given, encoding: .utf8).split(separator: "\n").map { URL(fileURLWithPath: String($0)) }
    }

    static func pixels(_ draw: (CGContext) -> Void, width: Int, height: Int) -> [UInt8]? {
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let drew: Bool = data.withUnsafeMutableBytes { raw in
            guard let context = CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            draw(context)
            return true
        }
        return drew ? data : nil
    }

    @Test @MainActor func readAndDrawAgainstAppKit() throws {
        let urls = try Self.files()
        var read = 0, refused: [String: Int] = [:], leftOut: [String: Int] = [:]
        var compared: [(name: String, difference: Double)] = []
        var slowest = (name: "", seconds: 0.0), totalSeconds = 0.0
        for url in urls {
            let start = Date()
            let art: VectorArt
            do {
                art = try SVGReader.read(url)
            } catch {
                refused[(error as? LocalizedError)?.errorDescription ?? "\(error)", default: 0] += 1
                // SVG_REFUSED=1 names each refused file.
                if ProcessInfo.processInfo.environment["SVG_REFUSED"] != nil { print("  refused \(url.path): \(error)") }
                continue
            }
            let seconds = Date().timeIntervalSince(start)
            totalSeconds += seconds
            if seconds > slowest.seconds { slowest = (url.path, seconds) }
            read += 1
            // SVG_ITEMS=1 lists the areas covering most of the canvas.
            if ProcessInfo.processInfo.environment["SVG_ITEMS"] != nil {
                for (index, item) in art.items.enumerated() {
                    let box = item.path.cgPath.boundingBoxOfPath
                    guard box.width * box.height > art.size.width * art.size.height / 2 else { continue }
                    print("  item \(index): \(box) fill \(item.fill ?? []) stroke \(item.stroke.map { "\($0.color) \($0.width)" } ?? "-") \(item.path.text.prefix(120))")
                }
            }
            for item in art.leftOut { leftOut[item, default: 0] += 1 }
            // At most `side` on its long side, its aspect kept.
            let scale = Double(Self.side) / Double(max(art.size.width, art.size.height))
            let width = max(1, Int((Double(art.size.width) * scale).rounded()))
            let height = max(1, Int((Double(art.size.height) * scale).rounded()))
            guard let image = NSImage(contentsOf: url), image.isValid else { continue }
            let rect = CGRect(x: 0, y: 0, width: width, height: height)
            let ours = Self.pixels({ context in
                // The canvas's top left at the top: y down, as the frame is.
                context.translateBy(x: 0, y: CGFloat(height))
                context.scaleBy(x: 1, y: -1)
                let space = CGColorSpace(name: CGColorSpace.sRGB)!
                for paint in art.paints(into: rect) {
                    context.saveGState()
                    context.addPath(paint.area)
                    if let gradient = paint.gradient {
                        // As the compositor paints one (`ShapeRendering`).
                        context.clip()
                        GradientRendering.draw(gradient, in: context, covering: paint.area.boundingBoxOfPath, space: space)
                    } else {
                        context.setFillColor(CGColor(colorSpace: space, components: paint.color.map { CGFloat($0) })!)
                        context.fillPath()
                    }
                    context.restoreGState()
                }
            }, width: width, height: height)
            let theirs = Self.pixels({ context in
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
                image.draw(in: rect)
                NSGraphicsContext.restoreGraphicsState()
            }, width: width, height: height)
            guard let ours, let theirs else { continue }
            let sum = zip(ours, theirs).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) }
            compared.append((url.path, sum / Double(ours.count)))
            // SVG_DUMP=<folder> writes both drawings of each file past 50
            // levels apart, to look at.
            if let dump = ProcessInfo.processInfo.environment["SVG_DUMP"], sum / Double(ours.count) > 50 {
                let stem = "\(compared.count)-" + url.deletingPathExtension().lastPathComponent
                for (suffix, data) in [("ours", ours), ("appkit", theirs)] {
                    var bytes = data
                    bytes.withUnsafeMutableBytes { raw in
                        guard let context = CGContext(
                            data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                        ), let image = context.makeImage(),
                        let destination = CGImageDestinationCreateWithURL(
                            URL(fileURLWithPath: dump).appending(path: "\(stem)-\(suffix).png") as CFURL, "public.png" as CFString, 1, nil
                        ) else { return }
                        CGImageDestinationAddImage(destination, image, nil)
                        CGImageDestinationFinalize(destination)
                    }
                }
            }
        }
        let sorted = compared.sorted { $0.difference > $1.difference }
        let within = { (limit: Double) in compared.filter { $0.difference <= limit }.count }
        var report = "SVGCorpusProbe: \(urls.count) files, \(read) read, mean read \(String(format: "%.2f", totalSeconds / Double(max(read, 1)) * 1000)) ms, slowest \(String(format: "%.0f", slowest.seconds * 1000)) ms (\(slowest.name))\n"
        report += "  refused: \(refused.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }.joined(separator: "; "))\n"
        report += "  left out: \(leftOut.sorted { $0.value > $1.value }.map { "\($0.value) \($0.key)" }.joined(separator: "; "))\n"
        report += "  against AppKit, \(compared.count) drawn by both: within 1 level \(within(1)), within 4 \(within(4)), within 16 \(within(16))\n"
        report += "  worst:\n" + sorted.prefix(15).map { String(format: "    %.1f  %@", $0.difference, $0.name) }.joined(separator: "\n")
        print(report)
    }
}
