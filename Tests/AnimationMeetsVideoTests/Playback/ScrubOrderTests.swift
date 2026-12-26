import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// A fast drag one way shows pictures that go that way too. They come from
/// three places (rough seeks, filmstrip stand-ins and the scrub cache), and
/// shown as they came, an older one after a newer one, the footage wiggled
/// back and forth under a steady drag.
@MainActor
@Suite(.serialized) struct ScrubOrderTests {
    private static let frames = 96

    private func frame(_ number: Int) -> CMTime { CMTime(value: Int64(number), timescale: 24) }

    /// The mean green of a picture, 0 to 255: the clip brightens by about
    /// two a frame, so it says which frame a picture is.
    private func brightness(_ buffer: CVPixelBuffer, _ context: CIContext) -> Double {
        let image = CIImage(cvPixelBuffer: buffer)
        let mean = image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: image.extent)])
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(mean, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        return Double(pixel[1])
    }

    @Test func aPictureGoesTheWayOfTheMoves() {
        var order = ScrubOrder()
        #expect(order.takes(3))
        order.noteMove(to: 5)
        order.noteMove(to: 6)
        order.noteShown(5)
        // Nearer, the same again, and farther.
        #expect(order.takes(5.8))
        #expect(order.takes(5))
        #expect(!order.takes(4))
        // Ahead of the moves, the picture waits for them.
        order.noteShown(6.5)
        #expect(!order.takes(6))
        order.noteMove(to: 7)
        #expect(order.takes(6.9))
        // Turned around, it goes back with them.
        order.noteShown(7)
        order.noteMove(to: 6)
        #expect(order.takes(6.2))
        // A picture far from anywhere the moves go is replaced.
        order.noteShown(1)
        #expect(order.takes(6))
    }

    /// Where a filmstrip has pictures, in frames.
    @Test(arguments: [[], [0, 48], [0, 24, 48, 72]], [true, false])
    func aSteadyDragNeverStepsBack(kept: [Int], forward: Bool) async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let url = fixture.directory.appending(path: "ramp.mov")
        try await writeMovie(to: url, segments: (0..<Self.frames).map { (luma: UInt8(20 + 2 * $0), frames: 1) })
        let media = MediaClip(
            name: "ramp.mov", kind: .video, url: url, duration: frame(Self.frames),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        let placed = fixture.project.importClip(media, intoTimeline: fixture.timelineID)
        _ = try #require(placed)
        let composed = try await fixture.build(forPreview: true)
        for number in kept { _ = await FrameThumbnails.image(url: url, time: frame(number), height: 45) }

        let playback = PlaybackModel()
        defer { playback.clearItem() }
        playback.scrubCache.settleSeconds = 3600
        let path = forward ? Array(stride(from: 8, through: 88, by: 4)) : Array(stride(from: 88, through: 8, by: -4))
        await playback.swap(to: composed, key: StructureKey(project: fixture.project), frameRate: 24, at: frame(path[0]))
        // Each seek takes as long as three moves, as long-GOP footage's do.
        let clock = ManualClock()
        playback.paceClock = PaceClock(clock)
        let seek = playback.startSeek
        playback.startSeek = { time, tolerance, done in
            seek(time, tolerance) {
                Task {
                    try? await Task.sleep(for: .milliseconds(45)) // real time: a slow seek's
                    done()
                }
            }
        }
        let context = CIContext()
        var shown: [Double] = []
        playback.display.onShow = { shown.append(self.brightness($0, context)) }
        for number in path.dropFirst() {
            playback.seek(to: frame(number))
            clock.advance(by: .milliseconds(16))
            try await Task.sleep(for: .milliseconds(16)) // real time: a drag's pace, against the seeks
        }
        let duringDrag = shown
        clock.advance(by: ScrubPacing.rest)
        try await waitUntil("the player to land") { abs(playback.player.currentTime().seconds - frame(path.last!).seconds) < 0.001 }

        let back = zip(duringDrag, duringDrag.dropFirst()).filter { forward ? $1 < $0 - 1.5 : $1 > $0 + 1.5 }
        #expect(duringDrag.count > 1, "the drag showed \(duringDrag)")
        #expect(back.isEmpty, "shown in order: \(duringDrag)")
    }
}
