import CoreMedia
import SwiftUI

/// Pictures of a clip's footage along it on the timeline, a video file's
/// or a nested timeline's own frames: one thumbnail per tile of the clip,
/// each the frame played where the tile starts, or the clip does in it (so
/// a retimed or reversed clip shows what it plays there). Only
/// the drawn part of the clip is tiled, since a clip zoomed far in can be
/// far wider than the window. Tiles are counted from where the footage's
/// first frame would play, so scrolling doesn't change which frames they
/// show and trimming either end cuts into them rather than moving them;
/// a retimed or reversed clip counts from its start instead.
struct ClipThumbnails: View {
    /// Where the pictures come from.
    enum Footage: Equatable {
        case file(MediaClip)
        /// A nested timeline, by ID, drawn from its `TimelinePreview`, and
        /// how long its frames are; with `isStill`, one picture throughout,
        /// as a pattern's in which nothing moves. `size` is the size it is
        /// shown at (`Timeline.shownSize`), whose shape its tiles have.
        case timeline(UUID, frame: CMTime, isStill: Bool = false, size: CGSize = CGSize(width: 16, height: 9))
    }

    /// How wide a tile is: 16:9 for a file, and a nested timeline's own
    /// shape, so a square pattern isn't drawn between black bars. Kept
    /// within bounds, since a strip of a timeline a few pixels tall would
    /// make tiles wider than the clip, and a sliver hundreds of them.
    static func tileWidth(of footage: Footage, height: CGFloat) -> CGFloat {
        var shape: CGFloat = 16 / 9
        if case .timeline(_, _, _, let size) = footage, size.width > 0, size.height > 0 {
            shape = min(max(size.width / size.height, 0.5), 4)
        }
        return max(1, (height * shape).rounded())
    }

    /// The clip as drawn (a drag's preview included).
    let clip: TimelineClip
    let footage: Footage
    /// How it goes on past the end of its source (`AfterItsEnd`), if it does.
    var fold: SourceFold?
    let pixelsPerSecond: CGFloat
    /// Where the clip starts, and the stretch of it that is drawn, in the
    /// row's points.
    let liveX: CGFloat
    let drawnX: CGFloat
    let width: CGFloat
    let height: CGFloat
    /// Off while the clip is dragged: no picture is read until it is let
    /// go, and the tiles keep what they show (see `FilmstripThumbnail`).
    var loads = true

    @Environment(NestedTimelinePreviews.self) private var nestedPreviews: NestedTimelinePreviews?

    /// The shortest band of pictures worth drawing.
    static let minimumHeight: CGFloat = 22

    var body: some View {
        let tile = Self.tileWidth(of: footage, height: height)
        let into = drawnX - originX
        let first = Int((into / tile).rounded(.down))
        let last = Int(((into + width) / tile).rounded(.up))
        ZStack(alignment: .topLeading) {
            if last > first {
                switch footage {
                case .file(let media):
                    if let url = media.url {
                        ForEach(first..<last, id: \.self) { index in
                            if let time = time(atTile: index, width: tile) {
                                FilmstripThumbnail(url: url, time: time, height: height, keepsPictureWhileLoading: true, loads: loads)
                                    .frame(width: tile, height: height)
                                    .clipped()
                                    .offset(x: CGFloat(index) * tile - into)
                            }
                        }
                        restartMarks(Design.ClipTone.video.color)
                    }
                case .timeline(let timelineID, _, _, _):
                    if let preview = nestedPreviews?.preview(of: timelineID) {
                        ForEach(first..<last, id: \.self) { index in
                            if let time = time(atTile: index, width: tile) {
                                TimelineFrame(preview: preview, time: time, height: height, loads: loads)
                                    .frame(width: tile, height: height)
                                    .clipped()
                                    .offset(x: CGFloat(index) * tile - into)
                            }
                        }
                        restartMarks(Design.ClipTone.nested.color)
                    }
                }
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// A line at each start over.
    private func restartMarks(_ color: Color) -> some View {
        ForEach(Self.restarts(of: clip, folding: fold, pixelsPerSecond: pixelsPerSecond, from: drawnX - liveX, width: width), id: \.self) { x in
            Rectangle()
                .fill(color)
                .frame(width: 2, height: height)
                .offset(x: x - (drawnX - liveX) - 1)
        }
    }

    /// Where tile 0 starts, in the row's points.
    var originX: CGFloat {
        guard !clip.isRetimed, !clip.isReversed else { return liveX }
        return clip.timelineTime(forSourceTime: .zero).seconds * pixelsPerSecond
    }

    /// The file time (or nested timeline time) of the picture of tile
    /// `index`: the frame played where the tile starts. Tiles are laid out
    /// from the footage's start, so the clip's first one usually starts
    /// before the clip does; that one shows the clip's first frame, not a
    /// frame of the shot before, which the clip never plays. Nil where the
    /// clip has stopped (`AfterItsEnd`).
    func time(atTile index: Int, width tile: CGFloat) -> CMTime? {
        let x = originX + CGFloat(index) * tile
        let along = CMTime(seconds: Double(max(0, x - liveX) / pixelsPerSecond), preferredTimescale: EditingProject.audioPlacementTimescale)
        let source = clip.sourceTime(atTimelineTime: CMTimeAdd(clip.startOffset, along)).seconds
        switch footage {
        case .file(let media):
            let time = CMTime(seconds: source, preferredTimescale: EditingProject.audioPlacementTimescale)
            if let fold {
                return fold.time(time).map {
                    Self.frameTime(
                        at: media.fileTime(forSourceTime: $0).seconds, from: media.fileTime(forSourceTime: fold.footage.start),
                        to: media.fileTime(forSourceTime: fold.footage.end), frame: Timeline.frameDuration(for: media.frameRate),
                        showsMiddle: true, backwards: clip.isReversed
                    )
                }
            }
            // The middle of the frame, which a file whose times are
            // rounded a little off its rate's still shows that frame at.
            return Self.frameTime(
                at: media.fileTime(forSourceTime: time).seconds,
                from: media.fileTime(forSourceTime: clip.trimStart), to: media.fileTime(forSourceTime: clip.trimEnd),
                frame: Timeline.frameDuration(for: media.frameRate), showsMiddle: true, backwards: clip.isReversed
            )
        case .timeline(_, _, isStill: true, _):
            return .zero
        case .timeline(_, let frame, _, _):
            if let fold {
                return fold.time(CMTime(seconds: source, preferredTimescale: EditingProject.audioPlacementTimescale)).map {
                    Self.frameTime(at: $0.seconds, from: fold.footage.start, to: fold.footage.end, frame: frame, showsMiddle: false, backwards: clip.isReversed)
                }
            }
            // Drawn, not read: at the frame's own time, as it plays.
            return Self.frameTime(at: source, from: clip.trimStart, to: clip.trimEnd, frame: frame, showsMiddle: false, backwards: clip.isReversed)
        }
    }

    /// Closest two marks of a restart are drawn: nearer, they would hide
    /// the pictures.
    static let nearestRestarts: CGFloat = 12

    /// Where `clip` starts its picture over, in points from its start,
    /// across the `width` points of it from `from`; empty for a clip that
    /// doesn't loop, and zoomed out too far to tell them apart.
    static func restarts(of clip: TimelineClip, folding fold: SourceFold?, pixelsPerSecond: CGFloat, from: CGFloat, width: CGFloat) -> [CGFloat] {
        guard let fold, fold.mode == .loop, width > 0, pixelsPerSecond > 0 else { return [] }
        func source(atX x: CGFloat) -> CMTime {
            clip.sourceTime(atTimelineTime: CMTimeAdd(clip.startOffset, CMTime(
                seconds: Double(x / pixelsPerSecond), preferredTimescale: EditingProject.audioPlacementTimescale
            )))
        }
        let ends = [fold.round(at: source(atX: from)), fold.round(at: source(atX: from + width))]
        let rounds = ends.min()!...ends.max()!
        guard CGFloat(rounds.count - 1) * nearestRestarts <= width else { return [] }
        return rounds.map { round in
            let time = clip.timelineTime(forSourceTime: fold.start(ofRound: round))
            return CGFloat(CMTimeSubtract(time, clip.startOffset).seconds) * pixelsPerSecond
        }
        .filter { $0 > max(0, from) + 0.5 && $0 < from + width - 0.5 }
    }

    /// A time on the frame that holds `seconds`, of the frames from `start`
    /// up to `end`: where the frame starts, or with `showsMiddle` halfway
    /// through it. The same for every moment of a frame, so a zoom that
    /// stays on it reuses its picture. Backwards, the frame played from
    /// `seconds` is the one below it (F106).
    static func frameTime(at seconds: Double, from start: CMTime, to end: CMTime, frame: CMTime, showsMiddle: Bool, backwards: Bool) -> CMTime {
        // A hundredth of a frame forgives times rounded on the way here.
        let number = (seconds / frame.seconds + (backwards ? -0.01 : 0.01)).rounded(.down)
        let lead = showsMiddle ? CMTimeMultiplyByRatio(frame, multiplier: 1, divisor: 2) : .zero
        let time = CMTimeAdd(CMTimeMultiply(frame, multiplier: Int32(clamping: Int(number))), lead)
        let last = CMTimeAdd(CMTimeSubtract(end, frame), lead)
        return CMTimeMaximum(.zero, CMTimeMaximum(start, CMTimeMinimum(time, last)))
    }
}
