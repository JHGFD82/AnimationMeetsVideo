import CoreGraphics
import CoreMedia
import Foundation

/// Click to fix a Subject Mask (docs/subject-mask.md): with the effect
/// selected, a click in the viewer makes the flat area under it, and its
/// outline, the subject, an Option-click the background, and a
/// Shift-click the whole thing under it the subject, as macOS's click to
/// segment finds it: adding unless Option says otherwise, as the brush
/// does. Its Fix Point
/// (`PointControlHandles`) is where the same is done from the keys and
/// VoiceOver.
struct SubjectFixHandles: ViewerHandleSet {
    let effectID: UUID
    /// The project and timeline the clip is in: an adjustment clip's fix
    /// is to the footage it reaches.
    let project: EditingProject
    let timelineID: UUID

    /// A press on nothing else in the viewer.
    static let area = HandleID.named("subjectFix")

    static func applies(to effect: Effect) -> Bool { effect.kind == .subjectMask }

    func handles(_ context: HandleContext) -> [ViewerHandle] { [] }
    func outlines(_ context: HandleContext) -> [ViewerOutline] { [] }

    func area(at point: CGPoint, _ context: HandleContext) -> HandleID? {
        guard !context.isLocked, PointControlHandles.locate(effectID, context) != nil else { return nil }
        return Self.area
    }

    func pivot(of handle: HandleID, _ context: HandleContext) -> CGPoint? { nil }
    func edit(_ drag: HandleDrag, _ context: HandleContext) -> HandleEdit? { nil }
    func nudge(_ handle: HandleID, _ direction: NudgeDirection, step: NudgeStep, _ context: HandleContext) -> HandleEdit? { nil }
    func keyTargets(_ context: HandleContext) -> [HandleKeyTarget] { [] }
    func reset(_ handle: HandleID, _ context: HandleContext) -> HandleEdit? { nil }
    func refusal(for handle: HandleID, _ context: HandleContext) -> HandleRefusal? { nil }

    /// What a click with these keys does: adds the area, as the brush
    /// adds; with Option removes it; with Shift adds the object.
    static func clickKind(shift: Bool, option: Bool) -> SubjectEdit.Kind {
        shift ? .object : option ? .remove : .add
    }

    /// A click at `point`, in the frame's pixels: the fix, with the Fix
    /// Point moved there to show where. Nil where there is no footage, or
    /// its matte isn't made yet.
    func click(at point: CGPoint, kind: SubjectEdit.Kind, _ context: HandleContext) -> HandleEdit? {
        guard let found = PointControlHandles.locate(effectID, context),
              abs(found.matrix.a * found.matrix.d - found.matrix.b * found.matrix.c) > 1e-12
        else { return nil }
        let own = point.applying(found.matrix.inverted())
        return fix(at: point, kind: kind, movingFixPointTo: CGPoint(x: own.x - context.center.x, y: own.y - context.center.y), context)
    }

    /// What VoiceOver offers on the Fix Point: the fixes, at it; the
    /// brush's as a dab of its size there.
    func actions(_ context: HandleContext) -> [HandleAction] {
        var kinds: [SubjectEdit.Kind] = [.add, .remove]
        if #available(macOS 27, *) { kinds.append(.object) }
        kinds += [.brushIn, .brushOut]
        return kinds.map { kind in
            HandleAction(name: "\(Self.name(of: kind)) at Fix Point") { context in fixAtFixPoint(kind: kind, context) }
        }
    }

    /// The fix at the effect's Fix Point.
    func fixAtFixPoint(kind: SubjectEdit.Kind, _ context: HandleContext) -> HandleEdit? {
        guard let found = PointControlHandles.locate(effectID, context) else { return nil }
        let values = found.effect.control(.subjectFixPoint)?.values(at: context.sourceTime) ?? [0, 0]
        let own = CGPoint(x: context.center.x + (values.first ?? 0), y: context.center.y + (values.count > 1 ? values[1] : 0))
        return fix(at: own.applying(found.matrix), kind: kind, movingFixPointTo: nil, context)
    }

    static func name(of kind: SubjectEdit.Kind) -> String {
        switch kind {
        case .remove: "Remove Area"
        case .add: "Add Area"
        case .object: "Add Object"
        case .brushOut: "Remove from Mask"
        case .brushIn: "Add to Mask"
        }
    }

    private func fix(at point: CGPoint, kind: SubjectEdit.Kind, movingFixPointTo fixPoint: CGPoint?, _ context: HandleContext) -> HandleEdit? {
        guard let timeline = project.timeline(id: timelineID),
              let effect = context.clip.effects.first(where: { $0.id == effectID })
        else { return nil }
        let time = context.clip.timelineTime(forShownSourceTime: context.sourceTime, frame: timeline.frameDuration)
        let follows = effect.subjectFollows
        let aimed = kind.isBrush
            ? SubjectFixAiming.stroke(
                through: [point], radius: SubjectBrush.size / 2, of: context.clip, in: timelineID, at: time, project: project, kind: kind,
                follows: follows
            )
            : SubjectFixAiming.target(at: point, of: context.clip, in: timelineID, at: time, project: project, kind: kind, follows: follows)
        guard let target = aimed else { return nil }
        let effectID = effectID
        return HandleEdit(change: { clip in
            guard let index = clip.effects.index(of: effectID) else { return }
            clip.effects[index].subjectFixes.append(target)
            if let fixPoint {
                // Not keyframed: where the last click was, whenever.
                clip.effects[index].changeControl(.subjectFixPoint) { control in
                    control.number = AnimatedValue(ComponentValue(values: [Double(fixPoint.x), Double(fixPoint.y)]))
                }
            }
        }, readout: Self.name(of: kind), actionName: Self.name(of: kind))
    }
}

/// Where a place in the viewer is on the footage a Subject Mask follows
/// there, as a fix to it (`SubjectFix`).
enum SubjectFixAiming {
    /// The fix at `point`, in the frame's pixels after the whole stack of
    /// `clip`, at `time` in its timeline: on its own footage, or for an
    /// adjustment clip the top footage it reaches then, as the compositor
    /// follows (`SubjectMaskFollowing`). Nil off the footage, or before
    /// its matte at that frame is made, which says how large it is.
    static func target(
        at point: CGPoint, of clip: TimelineClip, in timelineID: UUID, at time: CMTime, project: EditingProject,
        kind: SubjectEdit.Kind, follows: SubjectFollows = .top, store: SubjectMaskStore = .shared
    ) -> SubjectFix? {
        guard let aim = aim(of: clip, in: timelineID, at: time, project: project, follows: follows, store: store) else { return nil }
        let own = point.applying(aim.toFootage)
        guard (0...1).contains(own.x), (0...1).contains(own.y) else { return nil }
        return SubjectFix(assetID: aim.assetID, frame: aim.frame, x: own.x, y: own.y, kind: kind)
    }

    /// The brush's stroke through `points`, in the frame's pixels as for
    /// `target`, `radius` of them round each: a fix of `kind` (`brushOut`
    /// or `brushIn`) to the footage. Nil where `target` would be, or when
    /// the stroke misses the footage.
    static func stroke(
        through points: [CGPoint], radius: Double, of clip: TimelineClip, in timelineID: UUID, at time: CMTime,
        project: EditingProject, kind: SubjectEdit.Kind, follows: SubjectFollows = .top, store: SubjectMaskStore = .shared
    ) -> SubjectFix? {
        guard kind.isBrush, !points.isEmpty,
              let aim = aim(of: clip, in: timelineID, at: time, project: project, follows: follows, store: store)
        else {
            return nil
        }
        let own = points.map { $0.applying(aim.toFootage) }
        let reach = radius * aim.heightsPerPixel
        guard own.contains(where: { (-reach...1 + reach).contains($0.y) && (-reach / aim.aspect...1 + reach / aim.aspect).contains($0.x) })
        else { return nil }
        let stroke = SubjectStroke(points: own.map { SIMD2(Double($0.x), Double($0.y)) }, radius: reach)
        return SubjectFix(assetID: aim.assetID, frame: aim.frame, x: own[0].x, y: own[0].y, kind: kind, stroke: stroke)
    }

    /// Where the frame's pixels fall on the footage a fix is to.
    struct Aim {
        var assetID: UUID
        var frame: Int
        /// The frame's pixels, after the whole stack, to fractions of the
        /// footage from its top left.
        var toFootage: CGAffineTransform
        /// The footage's width over its height.
        var aspect: Double
        /// A length in the frame's pixels as a fraction of the footage's
        /// height, on average over the two axes.
        var heightsPerPixel: Double {
            (abs(toFootage.a * toFootage.d - toFootage.b * toFootage.c) * aspect).squareRoot()
        }
    }

    /// The aim for a fix to `clip` at `time`, as `target` finds its
    /// footage; an adjustment clip's is to the footage `follows` picks.
    static func aim(
        of clip: TimelineClip, in timelineID: UUID, at time: CMTime, project: EditingProject, follows: SubjectFollows = .top,
        store: SubjectMaskStore = .shared
    ) -> Aim? {
        guard let timeline = project.timeline(id: timelineID) else { return nil }
        let center = CGPoint(x: timeline.frameSize.width / 2, y: timeline.frameSize.height / 2)
        let sourceTime = clip.shownSourceTime(atTimelineTime: time, frame: timeline.frameDuration)
        guard let whole = StackFolding.placement(
            after: 0, effects: clip.effects, anchorPoint: clip.anchorPoint, at: sourceTime, center: center
        ), abs(whole.a * whole.d - whole.b * whole.c) > 1e-12 else { return nil }
        switch clip.source {
        case .media(let assetID):
            guard let footage = footage(assetID, of: clip, at: sourceTime, in: timeline, project: project),
                  let matte = store.matte(of: footage.url, frame: footage.frame), matte.width > 0, matte.height > 0 else { return nil }
            let size = CGSize(width: matte.width, height: matte.height)
            let rect = CGRect(origin: .zero, size: size).applying(.fitting(size, into: timeline.frameSize))
            let toFootage = whole.inverted()
                .concatenating(CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
                .concatenating(CGAffineTransform(scaleX: 1 / rect.width, y: 1 / rect.height))
            return Aim(assetID: footage.assetID, frame: footage.frame, toFootage: toFootage, aspect: Double(matte.width) / Double(matte.height))
        case .adjustment:
            guard let reached = reachedFootage(below: clip, in: timeline, at: time, project: project, follows: follows),
                  var aim = aim(of: reached, in: timelineID, at: time, project: project, store: store)
            else { return nil }
            aim.toFootage = whole.inverted().concatenating(aim.toFootage)
            return aim
        case .timeline, .graphic:
            return nil
        }
    }

    /// The footage a Subject Mask on `clip` follows at `time` in its
    /// timeline, and which frame of its file shows then.
    struct Followed {
        var clip: TimelineClip
        var assetID: UUID
        var url: URL
        /// How long a frame of the file is, as mattes count them.
        var frameSeconds: Double
        var frame: Int
        /// The clip is a freeze frame, which shows this one frame throughout.
        var isFrozen = false
    }

    /// The video `clip`, of the asset `assetID`, shows at `sourceTime`, and
    /// which frame of it: a freeze frame's is the one it was read from.
    private static func footage(
        _ assetID: UUID, of clip: TimelineClip, at sourceTime: CMTime, in timeline: Timeline, project: EditingProject
    ) -> Followed? {
        guard let asset = project.mediaClip(id: assetID) else { return nil }
        if let from = project.frozenFrame(of: asset, rate: timeline.frameRate) {
            return Followed(
                clip: clip, assetID: from.video.id, url: from.url.standardizedFileURL, frameSeconds: from.frameSeconds, frame: from.frame, isFrozen: true
            )
        }
        guard asset.kind == .video, let url = asset.url, let shown = clip.fileTime(in: asset, forSourceTime: sourceTime) else { return nil }
        let frameSeconds = Timeline.frameDuration(for: asset.frameRate > 0 ? asset.frameRate : timeline.frameRate).seconds
        let frame = SubjectMaskStore.frame(at: shown.seconds, frameDuration: frameSeconds)
        return Followed(clip: clip, assetID: assetID, url: url.standardizedFileURL, frameSeconds: frameSeconds, frame: frame)
    }

    static func followed(
        by clip: TimelineClip, in timeline: Timeline, at time: CMTime, project: EditingProject, follows: SubjectFollows = .top
    ) -> Followed? {
        switch clip.source {
        case .media(let assetID):
            return footage(assetID, of: clip, at: clip.shownSourceTime(atTimelineTime: time, frame: timeline.frameDuration), in: timeline, project: project)
        case .adjustment:
            return reachedFootage(below: clip, in: timeline, at: time, project: project, follows: follows)
                .flatMap { followed(by: $0, in: timeline, at: time, project: project) }
        case .timeline, .graphic:
            return nil
        }
    }

    /// The timeline time `followed.clip` shows frame `frame` of its file
    /// at, the middle of it; nil when the clip doesn't show it.
    static func time(of frame: Int, in followed: Followed, timeline: Timeline, project: EditingProject) -> CMTime? {
        if followed.isFrozen { return frame == followed.frame ? followed.clip.startOffset : nil }
        let alignment = project.mediaClip(id: followed.assetID)?.alignmentOffset.seconds ?? 0
        let source = CMTime(seconds: (Double(frame) + 0.5) * followed.frameSeconds - alignment, preferredTimescale: 600_000)
        // Footage that loops shows it once a round: the first is taken.
        let clip = followed.clip
        for source in project.sourceFold(of: clip)?.times(of: source, from: clip.trimStart, to: clip.trimEnd) ?? [source] {
            let near = timeline.frameAligned(clip.timelineTime(forShownSourceTime: source, frame: timeline.frameDuration), .down)
            // The timeline frame that shows it: that one, or one beside it,
            // as rounding and a reversed clip leave it.
            for step in [0, 1, -1] {
                let time = CMTimeAdd(near, CMTimeMultiply(timeline.frameDuration, multiplier: Int32(step)))
                guard time >= clip.startOffset, time < clip.endOffset else { continue }
                if self.followed(by: clip, in: timeline, at: time, project: project)?.frame == frame { return time }
            }
        }
        return nil
    }

    /// The fix at the Fix Point of the Subject Mask `effectID` on `clip`,
    /// at `time` in its timeline: what the panel's buttons do. The brush's
    /// is a dab `radius` of the frame's pixels round it.
    static func atFixPoint(
        of effectID: UUID, on clip: TimelineClip, in timelineID: UUID, at time: CMTime, project: EditingProject, kind: SubjectEdit.Kind,
        radius: Double = SubjectBrush.size / 2
    ) -> SubjectFix? {
        guard let timeline = project.timeline(id: timelineID), let index = clip.effects.index(of: effectID) else { return nil }
        let center = CGPoint(x: timeline.frameSize.width / 2, y: timeline.frameSize.height / 2)
        let sourceTime = clip.shownSourceTime(atTimelineTime: time, frame: timeline.frameDuration)
        let values = clip.effects[index].control(.subjectFixPoint)?.values(at: sourceTime) ?? [0, 0]
        let own = CGPoint(x: center.x + (values.first ?? 0), y: center.y + (values.count > 1 ? values[1] : 0))
        guard let matrix = StackFolding.placement(
            after: index, effects: clip.effects, anchorPoint: clip.anchorPoint, at: sourceTime, center: center
        ) else { return nil }
        let point = own.applying(matrix)
        let follows = clip.effects[index].subjectFollows
        if kind.isBrush {
            return stroke(through: [point], radius: radius, of: clip, in: timelineID, at: time, project: project, kind: kind, follows: follows)
        }
        return target(at: point, of: clip, in: timelineID, at: time, project: project, kind: kind, follows: follows)
    }

    /// The clip of video footage, or a freeze frame of some, an adjustment
    /// clip reaches at `time` that `follows` picks, counted from the top.
    static func reachedFootage(
        below adjustment: TimelineClip, in timeline: Timeline, at time: CMTime, project: EditingProject, follows: SubjectFollows = .top
    ) -> TimelineClip? {
        guard let index = timeline.layers.firstIndex(where: { $0.clips.contains { $0.id == adjustment.id } }) else { return nil }
        var reached: [TimelineClip] = []
        for layer in timeline.layers[(index + 1)...] where layer.kind == .video && !layer.isHidden && !timeline.isOnlyMask(layer) {
            if let clip = layer.clips.first(where: { clip in
                guard clip.enabled, clip.streams != .audio, time >= clip.startOffset, time < clip.endOffset,
                      case .media(let id) = clip.source, let media = project.mediaClip(id: id)
                else { return false }
                return media.kind == .video || project.frozenFrame(of: media, rate: timeline.frameRate) != nil
            }) {
                reached.append(clip)
                if follows == .top { break }
            }
            if layer.id == adjustment.reach { break }
        }
        return follows.pick(reached)
    }
}
