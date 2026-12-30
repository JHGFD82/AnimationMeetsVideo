import CoreGraphics
import CoreMedia
import Foundation

/// A drag in the viewer that snaps: what it can catch on, gathered once as
/// it begins, and whether Command has lifted that for now (see
/// docs/viewer-handles.md, "Snapping").
struct SnapDrag {
    var targets: [SnapFeature]
    /// The other instances of the art dragged, in a pattern.
    var images: [SnapImage] = []
    /// How near it catches, in frame pixels.
    var reach: Double
    /// Command went down with the drag under way.
    private(set) var isLifted = false
    private var isCommandDown: Bool

    /// `commandHeld`: Command was down as the press began, when it means
    /// something else, so it lifts nothing until it is let go and pressed
    /// again.
    init(targets: [SnapFeature], images: [SnapImage] = [], reach: Double, commandHeld: Bool = false) {
        self.targets = targets
        self.images = images
        self.reach = reach
        isCommandDown = commandHeld
    }

    /// Command is down or up now; returns whether that changes the drag.
    @discardableResult
    mutating func setCommand(_ down: Bool) -> Bool {
        guard down != isCommandDown else { return false }
        isCommandDown = down
        let was = isLifted
        isLifted = down
        return was != isLifted
    }

    /// `set`'s edit for `drag`, carried on to what it caught on, and the
    /// lines to draw for that. A drag Option changes, or one in the
    /// loupe, catches on nothing, as the anchor's doesn't.
    func edit(_ drag: HandleDrag, _ context: HandleContext, by set: any ViewerHandleSet) -> (edit: HandleEdit?, marks: [SnapMark]) {
        var drag = drag
        drag.releases = isLifted
        let edit = context.edit(drag, by: set)
        guard !isLifted, !drag.option, !drag.fine else { return (edit, []) }
        var reached = context
        reached = context.reaching(edit?.applied(to: context.clip) ?? context.held(context.clip))
        // What a drag a little further would do, from the clip as this one
        // left it: how each place moves, whatever the stack makes of it.
        func further(_ d: CGVector, joins: Bool = false) -> HandleEdit? {
            var next = HandleDrag(handle: drag.handle, start: drag.now, shift: drag.shift)
            next.now = CGPoint(x: drag.now.x + d.dx, y: drag.now.y + d.dy)
            next.exact = true
            next.joins = joins
            next.shiftAxis = drag.nearerAxis
            guard let edit = reached.edit(next, by: set) else { return nil }
            return joins ? reached.holding(edit, drag.handle, by: set) : edit
        }
        let here = set.snapFeatures(drag.handle, reached)
        guard !here.isEmpty else { return (edit, []) }
        func places(_ d: CGVector) -> [CGPoint] {
            let after = further(d).map { reached.reaching($0.applied(to: reached.clip)) } ?? reached
            let there = set.snapFeatures(drag.handle, after)
            return there.count == here.count ? there.map(\.place) : here.map(\.place)
        }
        let across = places(CGVector(dx: 1, dy: 0)), down = places(CGVector(dx: 0, dy: 1))
        let moving = here.indices.map { MovingFeature(feature: here[$0], across: across[$0] - here[$0].place, down: down[$0] - here[$0].place) }
        // Each feature against each one's images: only for a few.
        let images = here.count <= 40 ? images : []
        guard let snap = SpatialSnapping.snap(moving, to: targets, images: images, reach: reach) else { return (edit, []) }
        // Already there, it moves no further, and may still be held.
        guard let last = further(snap.correction, joins: true)
            ?? edit.map({ reached.holding(HandleEdit(change: { $0 = reached.clip }, readout: $0.readout, actionName: $0.actionName), drag.handle, by: set) })
        else { return (edit, snap.marks) }
        let clip = last.applied(to: reached.clip)
        return (HandleEdit(change: { $0 = clip }, readout: last.readout, actionName: last.actionName), snap.marks)
    }

    /// Where a loose point goes (one the pen places, a guide): on from
    /// `place`, along `axes` only.
    func snap(_ place: CGPoint, across: Bool = true, down: Bool = true) -> SpatialSnap? {
        snap(.point(place, name: ""), across: across, down: down)
    }

    func snap(_ feature: SnapFeature, across: Bool = true, down: Bool = true) -> SpatialSnap? {
        guard !isLifted else { return nil }
        let moving = MovingFeature(
            feature: feature, across: across ? CGVector(dx: 1, dy: 0) : .zero, down: down ? CGVector(dx: 0, dy: 1) : .zero
        )
        return SpatialSnapping.snap([moving], to: targets, images: images, reach: reach)
    }
}

/// What a drag in a timeline's viewer can catch on.
enum ViewerSnapTargets {
    /// The frame's own places, the guides when they show, and those of
    /// every visible layer's picture at `time` and the shapes in it but
    /// `clipID`'s: only what is
    /// in `visible` (frame pixels), the nearest to `point` first, no more
    /// than `SpatialSnapping.limit`. `pictureSize` gives a media file's or
    /// a page's size where it is known; what isn't measured yet is left
    /// out, since its box would be the frame's. `pattern` is what the
    /// Pattern Designer adds (`PatternSnapTargets`).
    static func gather(
        in project: EditingProject, timelineID: UUID, at time: CMTime, excluding clipID: UUID?, guides: Bool,
        visible: CGRect, near point: CGPoint, pattern: [SnapFeature] = [], pictureSize: (ShownPicture) -> CGSize?
    ) -> [SnapFeature] {
        guard let timeline = project.timeline(id: timelineID) else { return [] }
        let size = timeline.frameSize
        // First, so that they win over what is as near.
        var targets = pattern
        if guides { targets += timeline.guides.map { $0.snapTarget(in: size) } }
        targets += SnapFeature.box(corners(CGRect(origin: .zero, size: size)), name: "Frame", middleLines: true)
        for (_, clip) in shownClips(in: timeline, at: time) where clip.id != clipID {
            let sourceTime = clip.shownSourceTime(atTimelineTime: time, frame: timeline.frameDuration)
            var measured: CGSize?
            if let picture = ShownPicture(clip) {
                measured = pictureSize(picture)
                if measured == nil { continue }
            }
            let context = HandleContext(clip: clip, sourceTime: sourceTime, frameSize: size, pictureRect: .zero)
            let rect = TransformHandles.pictureRect(of: clip, in: project, frameSize: size, pictureSize: measured, at: sourceTime)
            let box = TransformHandles.corners(TransformHandles.fold(clip, context), rect)
            targets += SnapFeature.box(box, name: project.clipName(clip.id, in: timelineID), middleLines: true)
            if clip.source == .graphic { targets += ShapeSnapTargets.shapes(context) }
        }
        func distance(_ feature: SnapFeature) -> Double {
            if let normal = feature.normal {
                return abs(Double((point.x - feature.place.x) * normal.dx + (point.y - feature.place.y) * normal.dy))
            }
            return Double(hypot(point.x - feature.place.x, point.y - feature.place.y))
        }
        let inView = targets.filter { isIn(visible, $0) }
        guard inView.count > SpatialSnapping.limit else { return inView }
        return Array(inView.map { ($0, distance($0)) }.sorted { $0.1 < $1.1 }.prefix(SpatialSnapping.limit).map(\.0))
    }

    /// The clips whose pictures show at `time`, by layer from the top.
    static func shownClips(in timeline: Timeline, at time: CMTime) -> [(layer: TimelineLayer, clip: TimelineClip)] {
        timeline.layers.compactMap { layer in
            guard layer.kind == .video, !layer.isAdjustment, let clip = timeline.clip(at: time, layer: layer.id), layer.plays(clip) else { return nil }
            return (layer, clip)
        }
    }

    private static func corners(_ r: CGRect) -> [CGPoint] {
        [BoxPoint.topLeft, .topRight, .bottomRight, .bottomLeft].map { $0.point(in: r) }
    }

    /// Whether a point is in `rect`, or a line crosses it.
    private static func isIn(_ rect: CGRect, _ feature: SnapFeature) -> Bool {
        guard let normal = feature.normal else { return rect.insetBy(dx: -1, dy: -1).contains(feature.place) }
        let sides = corners(rect).map { ($0.x - feature.place.x) * normal.dx + ($0.y - feature.place.y) * normal.dy }
        guard let low = sides.min(), let high = sides.max(), low <= 1, high >= -1 else { return false }
        guard feature.isLimited else { return true }
        let a = feature.ends[0], b = feature.ends[1]
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y)).intersects(rect)
    }
}

/// A media file's picture, or one page of it, whose size is its own.
struct ShownPicture: Hashable, Sendable {
    var mediaID: UUID
    var page: Int

    init(mediaID: UUID, page: Int) {
        self.mediaID = mediaID
        self.page = page
    }

    /// The picture `clip` shows; nil for one that isn't of a file.
    init?(_ clip: TimelineClip) {
        guard case .media(let id) = clip.source else { return nil }
        self.init(mediaID: id, page: clip.page)
    }
}
