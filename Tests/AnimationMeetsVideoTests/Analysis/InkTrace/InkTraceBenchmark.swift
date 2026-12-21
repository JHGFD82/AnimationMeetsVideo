import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import AnimationMeetsVideo

/// Traces the outline in real frames from drags as rough as a hand's, and
/// scores them against masks of the same frames. The footage can't be kept
/// in the repository, so it comes from a folder:
/// `INK_TRACE_BENCH=<folder>` holding `<shot>-<frame>.png` and beside each
/// `<shot>-<frame>.matte.png`, white where the object is, in one piece.
/// Frames of one shot, in order, are also carried from each to the next,
/// as Next Drawing does. Build it with `-c release -Xswiftc
/// -enable-testing`.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["INK_TRACE_BENCH"] != nil))
struct InkTraceBenchmark {
    private struct Shot {
        var name: String
        var picture: SubjectPicture
        var truth: SubjectMatte
        var outline: [CGPoint]
    }

    @Test func tracesFrames() throws {
        let folder = URL(filePath: try #require(ProcessInfo.processInfo.environment["INK_TRACE_BENCH"]))
        let names = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".matte.png") }
            .map { String($0.lastPathComponent.dropLast(".matte.png".count)) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        var before: Shot?
        for name in names {
            let shot = try shot(name, in: folder)
            let trace = InkTrace(shot.picture)
            var line = name
            for off in [8.0, 16.0] {
                let drag = rough(shot.outline, off: off)
                let raw = filled(drag, shot.truth)
                guard let loop = trace.loop(along: drag, reach: off + 10) else { continue }
                let area = trace.area(of: loop, edge: .withLine)
                line += String(format: "  %.0f px off: %.3f (drag %.3f)", off, area.overlap(with: shot.truth), raw.overlap(with: shot.truth))
            }
            if let before, before.name.prefix(while: { $0 != "-" }) == name.prefix(while: { $0 != "-" }), before.truth.width == shot.truth.width {
                let moved = OutlineCarrying.carried(before.outline, inside: before.truth, from: before.picture, to: shot.picture)
                if let loop = trace.loop(along: moved, reach: TraceTool.defaultReach) {
                    let area = trace.area(of: loop, edge: .withLine)
                    line += String(
                        format: "  carried: %.3f (left %.3f, on lines %.2f)", area.overlap(with: shot.truth),
                        before.truth.overlap(with: shot.truth), loop.onLine
                    )
                }
            }
            print(line)
            before = shot
        }
    }

    private func shot(_ name: String, in folder: URL) throws -> Shot {
        func image(_ file: String) throws -> SubjectPicture {
            let source = try #require(CGImageSourceCreateWithURL(folder.appending(path: file) as CFURL, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            return try #require(SubjectPicture(image))
        }
        let picture = try image("\(name).png"), drawn = try image("\(name).matte.png")
        let matte = SubjectMatte(
            width: drawn.width, height: drawn.height, values: (0..<drawn.width * drawn.height).map { drawn.pixels[$0 * 4 + 1] }
        )
        let outline = try #require(OutlineFitting.outline(of: matte))
        return Shot(name: name, picture: picture, truth: filled(outline, matte), outline: outline)
    }

    private func filled(_ points: [CGPoint], _ like: SubjectMatte) -> SubjectMatte {
        SubjectMatte(
            width: like.width, height: like.height,
            values: InkTrace.filled(
                points.map {
                    SIMD2(Int32($0.x.clamped(between: 0, and: CGFloat(like.width - 1))), Int32($0.y.clamped(between: 0, and: CGFloat(like.height - 1))))
                },
                width: like.width, height: like.height
            )
        )
    }

    /// `outline` as a hand drags along it: a point every 25 pixels,
    /// wandering up to `off` from it, the same each time.
    private func rough(_ outline: [CGPoint], off: Double) -> [CGPoint] {
        var random = SeededGenerator(state: 7)
        let points = InkTrace.stations(along: outline, every: 25)
        let by = points.map { _ in CGVector(dx: Double.random(in: -off...off, using: &random), dy: Double.random(in: -off...off, using: &random)) }
        return points.indices.map { i in
            let a = by[(i + points.count - 1) % points.count], b = by[i], c = by[(i + 1) % points.count]
            return CGPoint(x: points[i].x + (a.dx + 2 * b.dx + c.dx) * 0.4, y: points[i].y + (a.dy + 2 * b.dy + c.dy) * 0.4)
        }
    }
}
