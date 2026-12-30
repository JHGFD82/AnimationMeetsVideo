import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation

/// The picture that reaches one effect of a clip, at any moment, drawn at
/// the timeline's full size whatever the viewer shows: what a trace
/// follows the lines of (see docs/mask-designer.md, "Following a line").
/// The clip is composed alone, as the viewer composes it, with only the
/// effects above that one; an adjustment clip with the layers it reaches.
actor MaskPicture {
    /// The project cut down to what the picture shows.
    nonisolated let project: EditingProject
    nonisolated let timelineID: UUID
    nonisolated let key: CompositionKey
    /// The ProRes copies it is read from, of the files it shows.
    nonisolated let copies: ViewerCopyIndex

    /// How tall it is drawn, in pixels, when that is less than the timeline's
    /// frame; nil for the frame's own size.
    private nonisolated let height: CGFloat?

    private var composing: Task<HandedOver<AVAssetImageGenerator>?, Never>?

    init?(before effectID: UUID, ofClip clipID: UUID, in timelineID: UUID, of project: EditingProject, copies: ViewerCopyIndex? = nil) {
        guard let cut = Self.cut(project, before: effectID, ofClip: clipID, in: timelineID) else { return nil }
        self.init(cut, timelineID, copies)
    }

    /// The picture a Combined Mask is given with what it cuts tinted, `solo`
    /// alone of its parts when one is named, drawn `height` pixels tall.
    init?(
        showing maskID: UUID, solo: UUID?, ofClip clipID: UUID, in timelineID: UUID, of project: EditingProject, copies: ViewerCopyIndex? = nil,
        height: CGFloat
    ) {
        let viewed = project.viewingMask(maskID, as: .overlay, solo: solo, ofClip: clipID, in: timelineID)
        guard let cut = Self.cut(viewed, before: maskID, includingIt: true, ofClip: clipID, in: timelineID) else { return nil }
        self.init(cut, timelineID, copies, height: height)
    }

    /// The whole picture of a timeline, everything in it as the viewer
    /// shows it.
    init(ofTimeline timelineID: UUID, of project: EditingProject, copies: ViewerCopyIndex? = nil) {
        self.init(project, timelineID, copies)
    }

    /// What shows under a clip where it is cut away: the layers below its own,
    /// in the timeline's frame. Nil when there are none.
    init?(under clipID: UUID, in timelineID: UUID, of project: EditingProject, copies: ViewerCopyIndex? = nil) {
        guard let layer = project.clipAndLayer(clipID, in: timelineID)?.layer else { return nil }
        var cut = project, isBare = true
        cut.updateTimeline(timelineID) { timeline in
            guard let index = timeline.layers.firstIndex(where: { $0.id == layer.id }) else { return }
            let masks = timeline.maskLayerIDs
            let shown = timeline.layers[(index + 1)...].filter { !$0.isHidden && ($0.showsAsMask || !masks.contains($0.id)) }
            isBare = shown.isEmpty
            timeline.layers = timeline.withMasks(of: shown)
        }
        guard !isBare else { return nil }
        self.init(cut, timelineID, copies)
    }

    private init(_ project: EditingProject, _ timelineID: UUID, _ copies: ViewerCopyIndex?, height: CGFloat? = nil) {
        self.project = project
        self.height = height
        self.timelineID = timelineID
        var key = CompositionKey(project: project)
        let drawn = project.timelinesDrawn(from: timelineID)
        key.timelines = key.timelines.filter { drawn.contains($0.id) }
        self.key = key
        self.copies = (copies ?? ViewerCopyIndex()).of(project.filesPlayed(in: timelineID))
    }

    /// Whether `other` is the same picture, read from the same files.
    nonisolated func matches(_ other: MaskPicture) -> Bool {
        key == other.key && timelineID == other.timelineID && copies == other.copies && height == other.height
    }

    /// `project` with nothing in the timeline but the clip, what is above
    /// the effect in its stack (above its Combined Mask, for a part) and, for an adjustment, what it reaches.
    /// `includingIt` keeps the effect too, with its parts.
    static func cut(_ project: EditingProject, before effectID: UUID, includingIt: Bool = false, ofClip clipID: UUID, in timelineID: UUID) -> EditingProject? {
        guard let found = project.clipAndLayer(clipID, in: timelineID), let effect = found.clip.effect(id: effectID) else { return nil }
        let whole = effect.part?.mask ?? effectID
        guard let at = found.clip.effects.index(of: whole) else { return nil }
        var clip = found.clip
        // A Combined Mask's parts are listed just above it, and are the
        // mask, not what reaches it: a part sees what reaches the whole.
        clip.effects = clip.effects[...at].filter { other in
            other.id == whole || other.part?.mask == whole ? includingIt : true
        }
        clip.audioEffects = []
        // They take the next clip's picture, or bring this one in.
        clip.transitionIn = nil
        clip.transitionOut = nil
        clip.shutter = ClipShutter()
        var layer = found.layer
        layer.clips = [clip]
        layer.isHidden = false
        layer.mask = nil
        var project = project
        project.updateTimeline(timelineID) { timeline in
            guard let index = timeline.layers.firstIndex(where: { $0.id == layer.id }) else { return }
            var below: [TimelineLayer] = []
            if clip.source == .adjustment {
                for reached in timeline.layers[(index + 1)...] {
                    below.append(reached)
                    if reached.id == clip.reach { break }
                }
            }
            // The layers under it as their masks cut them; a mask isn't
            // drawn itself unless it was, so one among them stays as it is.
            let masks = timeline.maskLayerIDs
            let shown = below.filter { $0.showsAsMask || !masks.contains($0.id) }
            timeline.layers = [layer] + timeline.withMasks(of: shown)
        }
        return project
    }

    /// The picture at `time` of the timeline; nil when it can't be drawn.
    func image(at time: CMTime) async -> SubjectPicture? {
        guard let generator = await generator() else { return nil }
        return (try? await generator.value.image(at: time).image).flatMap(SubjectPicture.init)
    }

    /// The same as an image to show.
    func drawn(at time: CMTime) async -> HandedOver<CGImage>? {
        guard let generator = await generator() else { return nil }
        return (try? await generator.value.image(at: time).image).map { HandedOver(value: $0) }
    }

    /// Its brightness at `time`, small, to tell drawings apart by.
    func brightness(at time: CMTime) async -> [Double]? {
        await image(at: time).map(Self.small)
    }

    private func generator() async -> HandedOver<AVAssetImageGenerator>? {
        if let composing { return await composing.value }
        let project = project, timelineID = timelineID, copies = copies, height = height
        let task = Task { () -> HandedOver<AVAssetImageGenerator>? in
            guard let composed = try? await CompositionExporter.buildComposedTimeline(for: project, timelineID: timelineID, forPreview: true, viewerCopies: copies),
                  composed.hasPictures
            else { return nil }
            let generator = AVAssetImageGenerator(asset: composed.composition)
            // Drawn small rather than shrunk (`TimelinePreview.generator`).
            let full = project.timeline(id: timelineID)?.frameSize.height ?? 0
            generator.videoComposition = height.flatMap { full > $0 ? composed.videoComposition(scaledBy: $0 / full) : nil } ?? composed.videoComposition
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            return HandedOver(value: generator)
        }
        composing = task
        return await task.value
    }

    /// The time of the first frame after `time` that shows another drawing
    /// than it does, looking no further than `end`: footage animated on
    /// twos or threes holds each for several frames. Nil when there is
    /// none, or none within a hundred frames.
    func nextDrawing(after time: CMTime, frame: CMTime, before end: CMTime) async -> (time: CMTime, from: SubjectPicture, picture: SubjectPicture)? {
        guard let from = await image(at: time) else { return nil }
        let small = Self.small(from)
        var next = CMTimeAdd(time, frame)
        for _ in 0..<100 where next < end {
            guard !Task.isCancelled, let picture = await image(at: next) else { return nil }
            if Self.difference(small, Self.small(picture)) >= SubjectMaskMaker.Drawings.same { return (next, from, picture) }
            next = CMTimeAdd(next, frame)
        }
        return nil
    }

    /// The first frame of the drawing shown at `time`, looking no further
    /// back than `start` nor a hundred frames; nil when it can't be drawn.
    func drawingStart(at time: CMTime, frame: CMTime, from start: CMTime) async -> CMTime? {
        guard let shown = await image(at: time) else { return nil }
        let first = Self.small(shown)
        var at = time
        for _ in 0..<100 {
            let earlier = CMTimeSubtract(at, frame)
            guard earlier >= start else { break }
            guard !Task.isCancelled, let picture = await image(at: earlier) else { return nil }
            if Self.difference(first, Self.small(picture)) >= SubjectMaskMaker.Drawings.same { break }
            at = earlier
        }
        return at
    }

    /// The first frame of the drawing before the one shown at `time`; nil
    /// when that is the first.
    func previousDrawing(before time: CMTime, frame: CMTime, from start: CMTime) async -> CMTime? {
        guard let began = await drawingStart(at: time, frame: frame, from: start) else { return nil }
        let earlier = CMTimeSubtract(began, frame)
        guard earlier >= start else { return nil }
        return await drawingStart(at: earlier, frame: frame, from: start)
    }

    /// The brightness of a picture at 64×36, as `Drawings` compares them.
    static func small(_ picture: SubjectPicture) -> [Double] {
        let w = 64, h = 36
        var sums = [Double](repeating: 0, count: w * h), counts = [Double](repeating: 0, count: w * h)
        for y in stride(from: 0, to: picture.height, by: 3) {
            for x in stride(from: 0, to: picture.width, by: 3) {
                let i = (y * picture.width + x) * 4, at = y * h / picture.height * w + x * w / picture.width
                sums[at] += Double(Int(picture.pixels[i + 2]) * 54 + Int(picture.pixels[i + 1]) * 183 + Int(picture.pixels[i]) * 19) / 256
                counts[at] += 1
            }
        }
        return zip(sums, counts).map { $1 > 0 ? $0 / $1 : 0 }
    }

    static func difference(_ a: [Double], _ b: [Double]) -> Double {
        zip(a, b).reduce(0) { $0 + abs($1.0 - $1.1) } / Double(max(1, a.count))
    }
}
