import CoreGraphics
import CoreMedia
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import AnimationMeetsVideo

/// Traces one real frame from drags written by hand, to see what a trace
/// does where the app's went wrong: `TRACE_PROBE=<folder>` holding
/// `frame.png` and `<name>.drag`, each a drag as lines of `x y` in the
/// frame's pixels (past its edge where the pointer left the viewer), and
/// a first line `reach <pixels>` if not the default. It writes beside them
/// `lines.png`, what counts as a line, and for each drag `<name>.area.png`
/// and `<name>.loop.txt`. Build it with `-c release -Xswiftc
/// -enable-testing`.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["TRACE_PROBE"] != nil))
struct TraceProbe {
    @Test func tracesDrags() throws {
        let folder = URL(filePath: try #require(ProcessInfo.processInfo.environment["TRACE_PROBE"]))
        let source = try #require(CGImageSourceCreateWithURL(folder.appending(path: "frame.png") as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let picture = try #require(SubjectPicture(image))
        let trace = InkTrace(picture)
        try write(trace.line, width: trace.width, height: trace.height, to: folder.appending(path: "lines.png"))
        let drags = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "drag" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        for file in drags {
            let name = file.deletingPathExtension().lastPathComponent
            var reach = TraceTool.defaultReach, drag: [CGPoint] = [], clicks: [Int] = []
            for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
                var parts = line.split(separator: " ")
                if parts.first == "reach", parts.count == 2, let value = Double(parts[1]) { reach = value; continue }
                if parts.first == "c" {
                    clicks.append(drag.count)
                    parts.removeFirst()
                }
                if parts.count == 2, let x = Double(parts[0]), let y = Double(parts[1]) { drag.append(CGPoint(x: x, y: y)) }
            }
            let started = Date()
            // Clicked round, as the app follows clicks: `c x y` lines are
            // clicks, the rest the pointer moving between them. Written as
            // a loop of the ways between the clicks.
            if name.hasPrefix("clicks"), let first = clicks.first {
                var points = [trace.fixed(near: drag[first], reach: reach)], ways: [[SIMD2<Int32>]] = []
                for (a, b) in zip(clicks, clicks.dropFirst()) {
                    let to = trace.fixed(near: drag[b], reach: reach)
                    ways.append(trace.way(from: points[points.count - 1], by: Array(drag[(a + 1)..<b]), to: to, reach: reach) ?? [])
                    points.append(to)
                }
                let reaches = drag.indices.dropFirst().map { trace.reach(at: drag[$0], heading: CGVector(dx: drag[$0].x - drag[$0 - 1].x, dy: drag[$0].y - drag[$0 - 1].y), most: reach) }
                guard let loop = trace.loop(joining: ways) else {
                    print("\(name): no loop")
                    continue
                }
                let area = trace.area(of: loop, edge: .withLine)
                try write(area.values, width: area.width, height: area.height, to: folder.appending(path: "\(name).area.png"))
                try loop.points.map { "\($0.x) \($0.y)" }.joined(separator: "\n").write(to: folder.appending(path: "\(name).loop.txt"), atomically: true, encoding: .utf8)
                print(String(
                    format: "%@: %d clicks, %.2f on lines, brush %.0f to %.0f, %.1f s", name, clicks.count, loop.onLine,
                    reaches.min() ?? 0, reaches.max() ?? 0, Date().timeIntervalSince(started)
                ))
                continue
            }
            // The line under a drag as it is followed live, brushed over
            // as the app brushes it.
            if name.hasPrefix("path") {
                let brushed = trace.brushed(drag, reach: reach)
                let way = trace.path(along: brushed, reach: reach) ?? []
                try way.map { "\($0.x) \($0.y)" }.joined(separator: "\n")
                    .write(to: folder.appending(path: "\(name).path.txt"), atomically: true, encoding: .utf8)
                print("\(name): \(drag.count) dragged, \(brushed.count) kept, \(way.count) in the way, \(String(format: "%.2f", trace.share(of: way))) on lines")
                continue
            }
            // A drag let go partway, with the rest of the way found, as
            // the dashed outline is, then taken as Return takes it.
            if name.hasPrefix("open") {
                guard let way = trace.path(along: drag, reach: reach) else {
                    print("\(name): no way")
                    continue
                }
                let rest = trace.finish(way) ?? []
                let points = (way + rest).map { CGPoint(x: Double($0.x) + 0.5, y: Double($0.y) + 0.5) }
                try (way + rest).map { "\($0.x) \($0.y)" }.joined(separator: "\n")
                    .write(to: folder.appending(path: "\(name).rest.txt"), atomically: true, encoding: .utf8)
                drag = points
                reach = min(reach, 8)
                print("\(name): \(way.count) traced, \(rest.count) found")
            }
            guard let loop = trace.loop(along: drag, reach: reach) else {
                print("\(name): no loop")
                continue
            }
            let area = trace.area(of: loop, edge: .withLine)
            let path = OutlineFitting.path(around: area)
            try write(area.values, width: area.width, height: area.height, to: folder.appending(path: "\(name).area.png"))
            try loop.points.map { "\($0.x) \($0.y)" }.joined(separator: "\n").write(to: folder.appending(path: "\(name).loop.txt"), atomically: true, encoding: .utf8)
            print(String(format: "%@: %d points, %.2f on lines, %d in path, %.1f s", name, loop.points.count, loop.onLine, path?.vertices.count ?? 0, Date().timeIntervalSince(started)))
            if let path, let outline = OutlineFitting.outline(of: area) {
                // How near the path keeps to the area's edge, and how much
                // it turns all told: a wobble turns more.
                let drawn = PathHandles.flattened(path)
                try drawn.map { "\($0.x) \($0.y)" }.joined(separator: "\n")
                    .write(to: folder.appending(path: "\(name).path.txt"), atomically: true, encoding: .utf8)
                let offs = outline.enumerated().filter { $0.offset % 4 == 0 }.map { item in
                    drawn.map { hypot($0.x - item.element.x, $0.y - item.element.y) }.min() ?? 0
                }
                var turning = 0.0
                for i in drawn.indices {
                    let a = drawn[(i + drawn.count - 1) % drawn.count], b = drawn[i], c = drawn[(i + 1) % drawn.count]
                    let u = CGVector(dx: b.x - a.x, dy: b.y - a.y), v = CGVector(dx: c.x - b.x, dy: c.y - b.y)
                    turning += abs(atan2(u.dx * v.dy - u.dy * v.dx, u.dx * v.dx + u.dy * v.dy))
                }
                print(String(
                    format: "  fit: %d vertices, off the edge %.2f mean, %.2f at most, turns %.1f times",
                    path.vertices.count, offs.reduce(0, +) / Double(max(1, offs.count)), offs.max() ?? 0, turning / (2 * .pi)
                ))
            }
        }
    }

    /// The picture a trace reads in a saved project, beside the probe's
    /// drags: `TRACE_PROBE_PROJECT=<package>` (a copy: loading it may fill
    /// its caches) and `TRACE_PROBE_EFFECT=<clip id>,<effect id>` write
    /// `picture-<n>.png` for the clip's first frames.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TRACE_PROBE_PROJECT"] != nil))
    func picturesOfAProject() async throws {
        let environment = ProcessInfo.processInfo.environment
        let folder = URL(filePath: try #require(environment["TRACE_PROBE"]))
        let project = try await ProjectStore.load(from: URL(filePath: try #require(environment["TRACE_PROBE_PROJECT"]))).project
        let ids = try #require(environment["TRACE_PROBE_EFFECT"]).split(separator: ",").compactMap { UUID(uuidString: String($0)) }
        try #require(ids.count == 2)
        let timelineID = try #require(project.timelines.first { $0.layers.contains { $0.clips.contains { $0.id == ids[0] } } }?.id)
        let clip = try #require(project.clipAndLayer(ids[0], in: timelineID)?.clip)
        let frame = try #require(project.timeline(id: timelineID)).frameDuration
        let source = try #require(MaskPicture(before: ids[1], ofClip: ids[0], in: timelineID, of: project))
        for n in 0..<4 {
            let time = CMTimeAdd(clip.startOffset, CMTimeMultiply(frame, multiplier: Int32(n)))
            let picture = try #require(await source.image(at: time))
            let provider = try #require(CGDataProvider(data: Data(picture.pixels) as CFData))
            let image = try #require(CGImage(
                width: picture.width, height: picture.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: picture.width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
            ))
            let url = folder.appending(path: "picture-\(n).png")
            let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, image, nil)
            #expect(CGImageDestinationFinalize(destination))
            print("picture \(n) at \(time.seconds) s: \(picture.width)×\(picture.height)")
        }
    }

    private func write(_ values: [UInt8], width: Int, height: Int, to url: URL) throws {
        let provider = CGDataProvider(data: Data(values) as CFData)
        let made = provider.flatMap {
            CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                provider: $0, decode: nil, shouldInterpolate: false, intent: .defaultIntent
            )
        }
        let image = try #require(made)
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
    }
}
