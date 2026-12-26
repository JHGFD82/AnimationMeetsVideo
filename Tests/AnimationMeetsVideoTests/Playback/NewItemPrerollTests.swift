import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Prerolled while the frame it was sent to is still being decoded, an item
/// hands over parts of other frames in its place, and the paused viewer
/// keeps it (F209). Which frames depends on the encoder: in this movie, the
/// 45th, 162nd and sometimes 190th, always the same ones.
@MainActor
struct NewItemPrerollTests {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// The color `x`, `y` pixels from the top left of a picture.
    private static func color(of buffer: CVPixelBuffer, x: Int, y: Int) -> [UInt8] {
        let image = CIImage(cvPixelBuffer: buffer)
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(
            image, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: x, y: Int(image.extent.height) - 1 - y, width: 1, height: 1),
            format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        return pixel
    }

    @Test func aNewItemShowsTheWholeFrameItWasSentTo() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "amv-new-item-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let frame = CMTime(value: 1, timescale: 24), count = 240
        try await ReviewFixtures.writeMovie(to: url, picture: .held(hold: 1), timing: .constant(frame), count: count)
        var project = EditingProject.empty
        project.timelines[0].frameSize = CGSize(width: ReviewFixtures.width, height: ReviewFixtures.height)
        project.importClip(MediaClip(
            name: "clip", kind: .video, url: url, duration: CMTimeMultiply(frame, multiplier: Int32(count)),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        ), intoTimeline: project.rootTimelineID)
        let composed = try await CompositionExporter.buildComposedTimeline(
            for: project, timelineID: project.rootTimelineID, forPreview: true
        )
        let playback = PlaybackModel()
        defer { playback.clearItem() }

        for number in [44, 45, 46, 162, 190] {
            let shown = await playback.swap(
                to: composed, key: StructureKey(project: project), frameRate: 24, at: CMTimeMultiply(frame, multiplier: Int32(number))
            )
            #expect(shown)
            let buffer = try #require(playback.display.buffer)
            // Where the frame's disc is (`ReviewFixtures`), and its color.
            let x = 40 + number * 23 % (ReviewFixtures.width - 80)
            let y = ReviewFixtures.barHeight + 30 + number * 17 % (ReviewFixtures.height - ReviewFixtures.barHeight - 60)
            let color = Self.color(of: buffer, x: x, y: y)
            #expect(color[0] > 190 && color[2] < 130, "frame \(number) shows \(color) where its disc is")
        }
    }
}
