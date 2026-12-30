import CoreGraphics
import CoreMedia
import Foundation

/// Drawing masks in the viewer as plain logic (see docs/mask-designer.md,
/// "Drawing on the picture"): which mask a shape drawn goes to, and the
/// project with it there. Trace, Marquee and Lasso share it, so a shape
/// joins what is picked the same way whatever drew it.
enum MaskDrawing {
    /// How a drag that begins with these keys held joins the rest: Shift
    /// adds, Option takes away and both intersect; with neither, `picked`,
    /// the way set beside the tools (nil replaces the shape picked).
    static func joining(shift: Bool, option: Bool, picked: MaskCombining?) -> MaskCombining? {
        switch (shift, option) {
        case (true, true): .intersect
        case (true, false): .add
        case (false, true): .subtract
        case (false, false): picked
        }
    }
}

extension TraceTool {
    /// The mask a shape drawn goes to, made in the aim's project when it
    /// is new, on the selected clip:
    /// - with `mode` nil, the drawn mask picked in the effects panel, whose
    ///   shape it replaces (a marquee that is animated is left alone);
    /// - a Path Mask picked that has no shape yet, whatever the mode;
    /// - with a Combined Mask picked, or a part of one, a new part beside
    ///   it, in the same region;
    /// - with another mask or key picked and a mode, a Combined Mask of
    ///   that one and the new one;
    /// - otherwise a new Path Mask at the end of the clip's stack, as the
    ///   pen makes it, or to take away from the picture, a Combined Mask of
    ///   one.
    /// While the Mask Designer is open on the clip, what isn't a part of
    /// its mask counts as its mask picked: a shape drawn there is always a
    /// part of it, even before the mask is picked, as it is a moment after
    /// the designer opens.
    static func aim(in project: EditingProject, _ setting: PenTool.Setting, adding mode: MaskCombining? = nil) -> Result<Aim, PenTool.Refusal> {
        guard let timeline = project.timeline(id: setting.timelineID), let selection = setting.selection,
              selection.timelineID == setting.timelineID, let found = project.clipAndLayer(selection.timelineClipID, in: setting.timelineID)
        else { return .failure(.nothingToMask) }
        let clip = found.clip, id = setting.timelineID
        guard !setting.locked.contains(clip.id) else { return .failure(.locked) }
        let center = CGPoint(x: timeline.frameSize.width / 2, y: timeline.frameSize.height / 2)
        var picked = setting.selectedEffectID.flatMap { clip.effect(id: $0) }
        if let designed = setting.designedMask, designed.clipID == clip.id, let mask = clip.effect(id: designed.maskID),
           picked?.id != mask.id, picked?.part?.mask != mask.id {
            picked = mask
        }

        func at(_ effectID: UUID, in project: EditingProject, made: Bool, replaced: Effect? = nil) -> Result<Aim, PenTool.Refusal> {
            let target = PenTarget(clipID: clip.id, effectID: effectID)
            guard let located = PenTool.locate(target, in: project, setting) else { return .failure(.nothingToMask) }
            if !made, let driver = PathHandles.driver(of: located, in: clip) { return .failure(.driven(driver)) }
            return .success(Aim(
                project: project, target: target, located: located, center: center,
                made: made ? (found.layer.id, clip.id, effectID) : nil, replaced: replaced
            ))
        }

        var edited = project
        if let picked, picked.kind == .pathMask {
            let waits = picked.control(.path).map { !$0.number.isAnimated && $0.number.value.values.isEmpty } ?? false
            if waits, let mode, picked.part != nil { edited.editEffect(picked.id, ofClip: clip.id, in: id) { $0.part?.mode = mode } }
            if mode == nil || waits { return at(picked.id, in: edited, made: false) }
        } else if let picked, mode == nil, picked.isStillMarquee {
            // In the marquee's place, under its ID.
            var path = Effect.make(.pathMask, among: clip.effects)
            path.id = picked.id
            path.takeSettings(from: picked)
            edited.editClip(clip.id, in: id) { clip in
                if let index = clip.effects.index(of: picked.id) { clip.effects[index] = path }
            }
            return at(picked.id, in: edited, made: false, replaced: picked)
        }

        var mask = picked.flatMap { $0.kind == .combinedMask ? $0.id : $0.part?.mask }
        if mask == nil, mode != nil, let picked, picked.kind.canBeMaskPart {
            mask = edited.combineIntoMask([picked.id], onClip: clip.id, in: id)
        }
        if mask == nil {
            var fresh = setting
            fresh.selectedEffectID = nil
            switch PenTool.begin(.place, on: nil, state: PenState(mode: .mask), in: project, fresh) {
            case .failure(let refusal): return .failure(refusal)
            case .success(let begun):
                guard mode == .subtract else { return at(begun.target.effectID, in: begun.project, made: true) }
                edited = begun.project
                guard edited.combineIntoMask([begun.target.effectID], onClip: clip.id, in: id) != nil else { return .failure(.nothingToMask) }
                edited.editEffect(begun.target.effectID, ofClip: clip.id, in: id) { $0.part?.mode = .subtract }
                return at(begun.target.effectID, in: edited, made: true)
            }
        }
        guard let mask, let added = edited.addMaskPart(.pathMask, mode ?? .add, to: mask, within: picked?.part?.within, ofClip: clip.id, in: id) else {
            return .failure(.nothingToMask)
        }
        return at(added, in: edited, made: true)
    }

    // MARK: Marquee

    /// A rectangle or an ellipse as Box Mask and Ellipse Mask keep them:
    /// its middle from the frame's, its size, and its angle in degrees.
    struct Marquee: Equatable {
        enum Shape: String, CaseIterable, Identifiable, Sendable {
            case rectangle, ellipse

            var id: Self { self }
            var name: String { self == .rectangle ? "Rectangle" : "Ellipse" }
            var systemImage: String { self == .rectangle ? "rectangle.dashed" : "oval" }
            var kind: EffectKind? { EffectKind(rawValue: self == .rectangle ? "rectangleMask" : "ellipseMask") }
        }

        var center: CGPoint
        var size: CGSize
        var angle: Double

        /// The one dragged from `a` to `b` in the frame, upright there: on
        /// a clip that is turned it is turned back in its picture. Nil when
        /// it has no size, or the clip has none.
        init?(from a: CGPoint, to b: CGPoint, _ aim: Aim) {
            let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            guard rect.width >= 1, rect.height >= 1,
                  let middle = aim.located.toPath(CGPoint(x: rect.midX, y: rect.midY)),
                  let corner = aim.located.toPath(rect.origin),
                  let right = aim.located.toPath(CGPoint(x: rect.maxX, y: rect.minY)),
                  let below = aim.located.toPath(CGPoint(x: rect.minX, y: rect.maxY))
            else { return nil }
            func tenth(_ value: Double) -> Double { (value * 10).rounded() / 10 }
            center = CGPoint(x: tenth(middle.x), y: tenth(middle.y))
            size = CGSize(width: tenth(distance(corner, right)), height: tenth(distance(corner, below)))
            // Half a turn is the same shape: a mirrored clip isn't turned.
            var turned = atan2(right.y - corner.y, right.x - corner.x) * 180 / .pi
            turned -= 180 * (turned / 180).rounded()
            angle = tenth(turned)
        }
    }

    /// `b`, or with `square`, the nearest place that makes the marquee
    /// from `a` as wide as it is high.
    static func corner(from a: CGPoint, to b: CGPoint, square: Bool) -> CGPoint {
        guard square else { return b }
        let side = max(abs(b.x - a.x), abs(b.y - a.y))
        return CGPoint(x: a.x + (b.x < a.x ? -side : side), y: a.y + (b.y < a.y ? -side : side))
    }

    /// `aim`'s project with `marquee` in the place of its Path Mask, as a
    /// Box or Ellipse Mask under the same ID: the one it replaces moved,
    /// when that is of the same kind. A new one has hard edges, as a shape
    /// drawn has.
    static func project(of aim: Aim, drawing marquee: Marquee, _ shape: Marquee.Shape, timelineID: UUID) -> EditingProject {
        guard let kind = shape.kind else { return aim.project }
        var project = aim.project
        project.editClip(aim.target.clipID, in: timelineID) { clip in
            guard let index = clip.effects.index(of: aim.target.effectID) else { return }
            let path = clip.effects[index]
            var box: Effect
            if let old = aim.replaced, old.kind == kind {
                box = old
                box.part = path.part
            } else {
                var others = clip.effects
                others.remove(at: index)
                box = Effect.make(kind, among: others)
                box.id = path.id
                box.setNumbers("maskFeather", [0])
                box.takeSettings(from: aim.replaced ?? path)
            }
            // Drawn again, it keeps its anchor's place on the shape.
            let anchor = box.controls.first { $0.kind.savedName == "maskAnchor" && $0.enabled }?.number.value.values ?? [0, 0]
            let hung = CGPoint(x: anchor[0] * marquee.size.width / 200, y: anchor[1] * marquee.size.height / 200)
                .applying(CGAffineTransform(rotationAngle: marquee.angle * .pi / 180))
            box.setNumbers("maskCenter", [marquee.center.x + hung.x, marquee.center.y + hung.y])
            box.setNumbers("maskSize", [marquee.size.width, marquee.size.height])
            box.setNumbers("maskAngle", [marquee.angle])
            clip.effects[index] = box
        }
        return project
    }

    // MARK: Lasso

    /// How far from the hand's own line a lasso's path may be, in pixels:
    /// more is smoother, with fewer points.
    static let smoothings: ClosedRange<Double> = 0.5...12
    static let defaultSmoothing = 1.5

    /// A freehand loop as a path of few points, kept within `smoothing` of
    /// the hand's own line; nil when it goes round nothing. In the
    /// picture's pixels, as `drag` is.
    static func path(lassoing drag: [CGPoint], smoothing: Double = defaultSmoothing) -> FreePath? {
        let loop = evened(drag)
        guard loop.count >= 12 else { return nil }
        let path = OutlineFitting.fitted(loop, tolerance: smoothing)
        return path.vertices.count >= 3 ? path : nil
    }

    /// A closed loop's points a pixel apart, however far apart the
    /// pointer's were.
    private static func evened(_ drag: [CGPoint]) -> [CGPoint] {
        guard let first = drag.first else { return [] }
        var points: [CGPoint] = []
        for (a, b) in zip(drag, drag.dropFirst() + [first]) {
            let steps = Int(distance(a, b).rounded(.up))
            for step in 0..<max(0, steps) {
                let t = Double(step) / Double(steps)
                points.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
        return points
    }
}

private extension Effect {
    /// A Box or Ellipse Mask that doesn't move, which another shape can
    /// take the place of without losing any keyframes.
    var isStillMarquee: Bool {
        ["rectangleMask", "ellipseMask"].contains(kind.rawValue) && !controls.contains(where: \.isAnimated)
    }

    mutating func setNumbers(_ name: String, _ values: [Double]) {
        for index in controls.indices where controls[index].kind.savedName == name { controls[index].number.value = ComponentValue(values: values) }
    }

    /// What `other` had that isn't its shape: its place in a mask, its
    /// name, its switch, and the settings both have.
    mutating func takeSettings(from other: Effect) {
        part = other.part
        enabled = other.enabled
        if other.kind.name != other.displayName, !other.displayName.hasPrefix(other.kind.name) { name = other.name }
        guard other.kind != .pathMask || kind == .pathMask else { return }
        for index in controls.indices where !["maskCenter", "maskSize", "maskAngle"].contains(controls[index].kind.savedName) {
            guard let same = other.controls.first(where: { $0.kind.savedName == controls[index].kind.savedName }) else { continue }
            controls[index].number = same.number
            controls[index].choice = same.choice
            controls[index].enabled = same.enabled
        }
    }
}
