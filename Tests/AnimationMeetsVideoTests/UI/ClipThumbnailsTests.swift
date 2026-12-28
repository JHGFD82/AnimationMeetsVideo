import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// Which frame each tile of a clip on the timeline shows
/// (`ClipThumbnails`): one the clip plays, at the moment the tile is at.
@MainActor
@Suite(.serialized)
struct ClipThumbnailsTests {
    private static let height: CGFloat = 45
    private static let tile: CGFloat = 80

    private func media(_ rate: Double, frames: Int = 240, url: URL? = URL(filePath: "/nonexistent/numbered.mov")) -> MediaClip {
        MediaClip(
            name: "Numbered", kind: .video, url: url,
            duration: CMTimeMultiply(Timeline.frameDuration(for: rate), multiplier: Int32(frames)),
            frameRate: rate, colorSpace: .rec709, codecName: "H.264"
        )
    }

    /// Frames `from` up to `to` of `media`, five seconds in.
    private func clip(_ media: MediaClip, from: Int, to: Int) -> TimelineClip {
        let frame = Timeline.frameDuration(for: media.frameRate)
        return TimelineClip(
            id: UUID(), source: .media(media.id), startOffset: CMTime(value: 5, timescale: 1),
            trimStart: CMTimeMultiply(frame, multiplier: Int32(from)), trimEnd: CMTimeMultiply(frame, multiplier: Int32(to))
        )
    }

    private func thumbnails(_ clip: TimelineClip, of media: MediaClip, pixelsPerSecond: CGFloat) -> ClipThumbnails {
        let x = clip.startOffset.seconds * pixelsPerSecond
        return ClipThumbnails(
            clip: clip, footage: .file(media), pixelsPerSecond: pixelsPerSecond, liveX: x, drawnX: x,
            width: clip.placedDuration.seconds * pixelsPerSecond, height: Self.height
        )
    }

    /// Each tile that shows any of the clip: where what is seen of it
    /// starts, in seconds from the clip's start, and the frame it asks for.
    private func shown(_ clip: TimelineClip, of media: MediaClip, pixelsPerSecond: CGFloat) -> [(along: Double, frame: Int)] {
        let view = thumbnails(clip, of: media, pixelsPerSecond: pixelsPerSecond)
        let into = view.liveX - view.originX
        let first = Int((into / Self.tile).rounded(.down)), last = Int(((into + view.width) / Self.tile).rounded(.up))
        return (first..<last).map { index in
            let along = max(0, (CGFloat(index) * Self.tile - into) / pixelsPerSecond)
            let time = view.time(atTile: index, width: Self.tile)
            return (Double(along), Int(((time?.seconds ?? -1) * media.frameRate + 0.001).rounded(.down)))
        }
    }

    /// A nested timeline's tiles have its shape, so a square pattern has
    /// no black either side of it.
    @Test func aNestedTimelinesTilesHaveItsShape() {
        func width(_ size: CGSize) -> CGFloat {
            ClipThumbnails.tileWidth(of: .timeline(UUID(), frame: CMTime(value: 1, timescale: 24), size: size), height: Self.height)
        }
        #expect(ClipThumbnails.tileWidth(of: .file(media(24)), height: Self.height) == Self.tile)
        #expect(width(CGSize(width: 1920, height: 1080)) == Self.tile)
        #expect(width(CGSize(width: 400, height: 400)) == Self.height)
        #expect(width(CGSize(width: 1080, height: 1920)) == (Self.height * 9 / 16).rounded())
        #expect(width(CGSize(width: 4000, height: 10)) == Self.height * 4)
        #expect(width(.zero) == Self.tile)
    }

    /// A shot two seconds long, with tiles of four: its one tile starts
    /// before the shot does.
    @Test(arguments: [24.0, 24000.0 / 1001, 29.97, 60])
    func noTileShowsFootageTheClipDoesNotPlay(rate: Double) {
        let media = media(rate)
        for (from, to) in [(100, 148), (101, 103), (37, 239), (121, 122)] {
            for pixelsPerSecond: CGFloat in [3, 20, 47, 300] {
                let frames = shown(clip(media, from: from, to: to), of: media, pixelsPerSecond: pixelsPerSecond).map(\.frame)
                #expect(frames.allSatisfy { (from..<to).contains($0) }, "\(from)..<\(to) at \(pixelsPerSecond) shows \(frames)")
            }
        }
    }

    /// Zoomed in until a tile is a frame or so wide, each is its own frame.
    @Test(arguments: [24.0, 24000.0 / 1001, 60])
    func eachTileShowsTheFramePlayedWhereItStarts(rate: Double) {
        let media = media(rate)
        for pixelsPerSecond: CGFloat in [47, 300, 1921, 4000] {
            for tile in shown(clip(media, from: 100, to: 148), of: media, pixelsPerSecond: pixelsPerSecond) {
                let played = min(147, 100 + Int((tile.along * rate + 0.01).rounded(.down)))
                #expect(tile.frame == played, "\(tile.along) s in at \(pixelsPerSecond)")
            }
        }
    }

    @Test func backwardsTheFirstTileIsTheLastFramePlayed() {
        let media = media(24)
        var clip = clip(media, from: 100, to: 148)
        clip.time.setReversed(true)
        let frames = shown(clip, of: media, pixelsPerSecond: 300).map(\.frame)
        #expect(frames.first == 147)
        #expect(frames.allSatisfy { (100..<148).contains($0) })
    }

    /// Real pictures, as the generator reads them at the times asked for.
    @Test func thePicturesAreOfThoseFrames() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "tiles-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let frame = CMTime(value: 1001, timescale: 24000)
        try await ReviewFixtures.writeCompressedMovie(to: url, picture: .held(hold: 1), timing: .constant(frame), count: 96, keyFrameInterval: 48)
        let media = media(24000.0 / 1001, frames: 96, url: url)
        let view = thumbnails(clip(media, from: 37, to: 61), of: media, pixelsPerSecond: 160)
        let first = Int(((view.liveX - view.originX) / Self.tile).rounded(.down))
        for index in first..<(first + 3) {
            let x = max(view.liveX, view.originX + CGFloat(index) * Self.tile)
            let played = 37 + Int((Double((x - view.liveX) / 160) * media.frameRate + 0.01).rounded(.down))
            let time = try #require(view.time(atTile: index, width: Self.tile))
            let image = try #require(await FrameThumbnails.image(url: url, time: time, height: 180))
            let cgImage = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
            #expect(ReviewFixtures.frameNumber(in: cgImage) == played, "tile \(index)")
        }
    }

    // MARK: Pictures that arrive late

    @MainActor @Observable
    final class Tile {
        var time: CMTime
        init(_ time: CMTime) { self.time = time }
    }

    private struct TileHost: View {
        let tile: Tile
        let url: URL
        var body: some View {
            FilmstripThumbnail(url: url, time: tile.time, height: 180, keepsPictureWhileLoading: true)
                .frame(width: 320, height: 180)
        }
    }

    private func frameShown(in host: NSView) -> Int? {
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return bitmap.cgImage.flatMap { ReviewFixtures.frameNumber(in: $0) }
    }

    /// A tile whose time moves while its picture is being read, to one
    /// already kept, must not go back to the first when that arrives.
    @Test func aPictureArrivingLateDoesNotReplaceTheNewerOne() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "late-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await ReviewFixtures.writeCompressedMovie(to: url, picture: .held(hold: 1), timing: .constant(CMTime(value: 1, timescale: 24)), count: 96, keyFrameInterval: 96)
        let kept = CMTime(value: 9, timescale: 24)
        _ = try #require(await FrameThumbnails.image(url: url, time: kept, height: 180))
        for late in stride(from: 95, to: 75, by: -1) {
            let lateTime = CMTime(value: Int64(late), timescale: 24)
            let tile = Tile(lateTime)
            let host = NSHostingView(rootView: TileHost(tile: tile, url: url))
            host.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.orderBack(nil)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(4)) // real time: lets the read of the first picture start
            let started = FrameThumbnails.cached(url: url, time: lateTime, height: 180) == nil
            tile.time = kept
            try await waitUntil("the kept picture") { frameShown(in: host) == 9 }
            try await Task.sleep(for: .milliseconds(150)) // real time: the first picture would arrive within it
            #expect(frameShown(in: host) == 9, "asked for \(late) first, still being read: \(started)")
            window.close()
        }
    }

    /// Tiles share one generator, so one scrolled out of view must not
    /// take the others' pictures with it.
    @Test func aCancelledPictureLeavesTheOthers() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "shared-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await ReviewFixtures.writeCompressedMovie(to: url, picture: .held(hold: 1), timing: .constant(CMTime(value: 1, timescale: 24)), count: 240, keyFrameInterval: 240)
        var missing: [Int] = []
        for round in 0..<20 {
            let frames = (0..<4).map { 239 - round * 4 - $0 }
            let reads = frames.map { frame in
                Task { await FrameThumbnails.image(url: url, time: CMTime(value: Int64(frame), timescale: 24), height: 180) != nil }
            }
            try await Task.sleep(for: .milliseconds(3)) // real time: lets the reads start
            reads[0].cancel()
            for (frame, read) in zip(frames, reads).dropFirst() where await !read.value { missing.append(frame) }
        }
        #expect(missing.isEmpty, "no picture of frames \(missing)")
    }
}
