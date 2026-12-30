import CoreGraphics
import CoreMedia
import Foundation

// Combined Mask (see docs/mask-designer.md): one effect that cuts the
// picture by what its parts make together. A part is an ordinary effect, a
// mask, key or matte, that says which Combined Mask it belongs to. Parts
// stay in the clip's list of effects, as the Keyframing effects that drive
// a control do, so everything that finds an effect or walks them all finds
// parts too; the stack itself skips them.

/// How a part joins what the parts above it made: greatest and least, not
/// sums and products, so a shape added twice is the same shape.
enum MaskCombining: String, CaseIterable, Identifiable, Sendable {
    case add, subtract, intersect, difference

    var id: Self { self }

    var name: String {
        switch self {
        case .add: "Add"
        case .subtract: "Subtract"
        case .intersect: "Intersect"
        case .difference: "Difference"
        }
    }

    var systemImage: String {
        switch self {
        case .add: "plus.circle"
        case .subtract: "minus.circle"
        case .intersect: "circle.circle"
        case .difference: "circle.lefthalf.filled"
        }
    }

    var help: String {
        switch self {
        case .add: "Keeps what this covers too"
        case .subtract: "Cuts what this covers"
        case .intersect: "Keeps only what this covers as well"
        case .difference: "Keeps what one of the two covers, not both"
        }
    }

    /// Whether a list that begins with it begins with nothing kept: a
    /// first Subtract or Intersect has the whole picture to work on.
    var startsEmpty: Bool { self == .add || self == .difference }
}

/// What makes an effect a part of a Combined Mask.
struct MaskPart: Equatable, Sendable {
    /// The Combined Mask it belongs to.
    var mask: UUID
    var mode = MaskCombining.add
    /// The part whose outline it counts within, for one inside a region.
    var within: UUID?
}

extension EffectKind {
    /// Whether it can be a part: whatever cuts the picture, but not a
    /// Combined Mask itself.
    var canBeMaskPart: Bool { cutsPicture && self != .combinedMask }
}

// MARK: - The stack

extension Array where Element == Effect {
    /// The parts of the Combined Mask `mask`, in the order they combine;
    /// with `region`, those inside that one, otherwise those in none.
    func maskParts(of mask: UUID, within region: UUID? = nil) -> [Effect] {
        filter { $0.part?.mask == mask && $0.part?.within == region }
    }

    /// Every part of `mask`, each region's directly after it.
    func everyMaskPart(of mask: UUID) -> [Effect] {
        maskParts(of: mask).flatMap { [$0] + maskParts(of: mask, within: $0.id) }
    }

    /// Puts each Combined Mask's parts just above it, so a stack cut short
    /// after it still has them, and lets go of what a part no longer
    /// belongs to: its region, or a mask that is gone, which leaves it an
    /// effect of its own.
    mutating func settleMaskParts() {
        guard contains(where: { $0.part != nil }) else { return }
        let masks = Set(filter { $0.kind == .combinedMask }.map(\.id))
        for index in indices {
            guard let part = self[index].part else { continue }
            guard masks.contains(part.mask), self[index].kind.canBeMaskPart || self[index].missing != nil else {
                self[index].part = nil
                continue
            }
            // Against reads the stack, which a part isn't in.
            self[index].against = nil
        }
        // A region is a part of the same mask that is in none itself.
        let outer = Dictionary(uniqueKeysWithValues: compactMap { effect in
            effect.part.flatMap { $0.within == nil ? (effect.id, $0.mask) : nil }
        })
        for index in indices {
            if let part = self[index].part, let region = part.within, outer[region] != part.mask { self[index].part?.within = nil }
        }
        let parts = Dictionary(grouping: filter { $0.part != nil }) { $0.part!.mask }
        self = filter { $0.part == nil }.flatMap { effect -> [Effect] in
            guard effect.kind == .combinedMask, let own = parts[effect.id] else { return [effect] }
            return own.everyMaskPart(of: effect.id) + [effect]
        }
    }
}

// MARK: - Splitting

extension Effect {
    /// A Combined Mask that does nothing to what its parts make together.
    var leavesMaskWhole: Bool { controls.allSatisfy { $0.isNoOp && !$0.isAnimated } }

    /// Makes a mask, key or matte keep what it cut; false for one with no
    /// setting for that.
    fileprivate mutating func keepOtherSide() -> Bool {
        for index in controls.indices {
            let options = controls[index].kind.definition.choiceOptions.map(\.id)
            let now = controls[index].enabled ? controls[index].choice : controls[index].kind.defaultChoice
            let other: String?
            switch controls[index].kind.savedName {
            case ControlKind.maskKeep.savedName, "keyInvert":
                other = options.count == 2 ? options.first { $0 != now } : nil
            case ControlKind.matteMode.savedName:
                other = switch now.flatMap(MatteMode.init(rawValue:)) {
                case .alpha: MatteMode.invertedAlpha.rawValue
                case .luma: MatteMode.invertedLuma.rawValue
                case .invertedAlpha: MatteMode.alpha.rawValue
                case .invertedLuma: MatteMode.luma.rawValue
                case nil: nil
                }
            default: continue
            }
            guard let other else { return false }
            controls[index].choice = other
            controls[index].enabled = true
            return true
        }
        return false
    }
}

extension Array where Element == Effect {
    /// A part as an effect of the stack that cuts as it did; nil where only
    /// a Combined Mask can say it.
    private func alone(_ part: Effect, from mask: Effect) -> Effect? {
        guard mask.leavesMaskWhole, maskParts(of: mask.id, within: part.id).isEmpty else { return nil }
        var alone = part
        if part.part?.mode == .subtract, part.missing != nil || !alone.keepOtherSide() { return nil }
        alone.part = nil
        alone.enabled = part.enabled && mask.enabled
        return alone
    }

    /// Makes the part `id`, in no region, a mask of its own beside its
    /// Combined Mask (see `EditingProject.splitOffPart`).
    @discardableResult
    fileprivate mutating func splitOff(_ id: UUID) -> UUID? {
        guard let part = first(id: id), let maskID = part.part?.mask, let mask = first(id: maskID) else { return nil }
        let isFirst = maskParts(of: maskID).first?.id == id
        let group = [part] + maskParts(of: maskID, within: id)
        let made: [Effect]
        if let alone = alone(part, from: mask) {
            made = [alone]
        } else {
            // With the whole's settings, which would be lost otherwise.
            let own = mask.duplicated()
            made = group.map { effect in
                var effect = effect
                effect.part?.mask = own.id
                return effect
            } + [own]
        }
        let taken = Set(group.map(\.id))
        removeAll { taken.contains($0.id) }
        // A mask's parts are just before it.
        guard let place = isFirst ? firstIndex(where: { $0.part?.mask == maskID || $0.id == maskID }) : index(of: maskID).map({ $0 + 1 }) else { return nil }
        insert(contentsOf: made, at: place)
        settleMaskParts()
        return made.last?.id
    }

    /// Puts a Combined Mask's only part in its place, where that says the
    /// same; what read the mask reads it.
    fileprivate mutating func unwrapMask(_ maskID: UUID) {
        let parts = everyMaskPart(of: maskID)
        guard parts.count == 1, let mask = first(id: maskID), let alone = alone(parts[0], from: mask), let at = index(of: alone.id) else { return }
        self[at] = alone
        for index in indices where self[index].against == maskID { self[index].against = alone.id }
        removeAll { $0.id == maskID }
        settleMaskParts()
    }
}

// MARK: - Editing

extension EditingProject {
    /// Adds a part of `kind` to the Combined Mask `maskID`, last in its
    /// list or, with `region`, in that part's. Returns its ID.
    @discardableResult
    mutating func addMaskPart(
        _ kind: EffectKind, _ mode: MaskCombining = .add, to maskID: UUID, within region: UUID? = nil, ofClip clipID: UUID, in timelineID: UUID
    ) -> UUID? {
        guard kind.canBeMaskPart, let clip = clipAndLayer(clipID, in: timelineID)?.clip, let at = clip.effects.index(of: maskID),
              clip.effects[at].kind == .combinedMask,
              let added = addEffect(kind, toClip: clipID, in: timelineID, at: at)
        else { return nil }
        editClip(clipID, in: timelineID) { clip in
            guard let index = clip.effects.index(of: added) else { return }
            clip.effects[index].part = MaskPart(mask: maskID, mode: mode, within: region)
            clip.effects.settleMaskParts()
        }
        return added
    }

    /// Whether `ids` can be made one Combined Mask: keys, mattes and masks
    /// with nothing between them in the stack, or a single one, to add to.
    func canCombineIntoMask(_ ids: [UUID], onClip clipID: UUID, in timelineID: UUID) -> Bool {
        guard !ids.isEmpty, let stack = clipAndLayer(clipID, in: timelineID)?.clip.stackEffects else { return false }
        let places = ids.compactMap { id in stack.index(of: id) }.sorted()
        guard places.count == ids.count, let first = places.first, let last = places.last, last - first == places.count - 1 else { return false }
        return places.allSatisfy { stack[$0].kind.canBeMaskPart && stack[$0].missing == nil }
    }

    /// Gathers masks next to each other into one Combined Mask that cuts as
    /// they do: every part an Intersect. A Chroma Key's Spill Suppression,
    /// which a part's alpha can't carry, becomes a Spill Suppressor after
    /// it. Returns the mask's ID.
    @discardableResult
    mutating func combineIntoMask(_ ids: [UUID], onClip clipID: UUID, in timelineID: UUID) -> UUID? {
        guard canCombineIntoMask(ids, onClip: clipID, in: timelineID), let clip = clipAndLayer(clipID, in: timelineID)?.clip,
              let last = clip.effects.lastIndex(where: { ids.contains($0.id) }),
              let mask = addEffect(.combinedMask, toClip: clipID, in: timelineID, at: last + 1)
        else { return nil }
        editClip(clipID, in: timelineID) { clip in
            for index in clip.effects.indices where ids.contains(clip.effects[index].id) {
                clip.effects[index].part = MaskPart(mask: mask, mode: .intersect)
            }
            // What read one of them reads the whole.
            for index in clip.effects.indices where clip.effects[index].against.map(ids.contains) == true { clip.effects[index].against = mask }
            clip.effects.settleMaskParts()
        }
        for key in clip.effects where ids.contains(key.id) { addDespill(for: key, after: mask, ofClip: clipID, in: timelineID) }
        return mask
    }

    /// The Spill Suppression a Chroma Key did, as a Despill after the mask
    /// it is now a part of.
    private mutating func addDespill(for key: Effect, after mask: UUID, ofClip clipID: UUID, in timelineID: UUID) {
        func control(_ name: String) -> EffectControl? { key.controls.first { $0.kind.savedName == name && $0.enabled } }
        guard key.kind.rawValue == "chromaKey", key.enabled, let color = control("keyColor"), let spill = control("spillSuppression"),
              // Inverted, the key color is what is kept, spill and all.
              control("keyInvert")?.choice != "on", !spill.isNoOp || spill.isAnimated,
              let kind = EffectKind(rawValue: "spillSuppressor"), let at = clipAndLayer(clipID, in: timelineID)?.clip.effects.index(of: mask),
              let despill = addEffect(kind, toClip: clipID, in: timelineID, at: at + 1)
        else { return }
        editEffect(despill, ofClip: clipID, in: timelineID) { effect in
            for index in effect.controls.indices {
                switch effect.controls[index].kind.savedName {
                case "spillColor": effect.controls[index].number = color.number
                case ControlKind.amount.savedName: effect.controls[index].number = spill.number
                default: break
                }
            }
        }
    }

    /// Whether a Combined Mask has parts to turn back into effects.
    func canSeparateMask(_ maskID: UUID, onClip clipID: UUID, in timelineID: UUID) -> Bool {
        guard let clip = clipAndLayer(clipID, in: timelineID)?.clip, clip.effect(id: maskID)?.kind == .combinedMask else { return false }
        return !clip.effects.maskParts(of: maskID).isEmpty
    }

    /// Whether separating it leaves the picture as it is: masks one after
    /// another each cut what is left, so only Intersect and Subtract after
    /// the first part, and nothing done to the whole.
    func separatesExactly(_ maskID: UUID, onClip clipID: UUID, in timelineID: UUID) -> Bool {
        guard let clip = clipAndLayer(clipID, in: timelineID)?.clip, let mask = clip.effect(id: maskID) else { return false }
        return mask.leavesMaskWhole && clip.effects.maskParts(of: maskID).dropFirst().allSatisfy { [.intersect, .subtract].contains($0.part?.mode) }
    }

    /// Turns a Combined Mask back into a mask for each of its parts, one
    /// after another in the stack, with room for effects between them
    /// (`splitOffPart`).
    mutating func separateMask(_ maskID: UUID, onClip clipID: UUID, in timelineID: UUID) {
        guard canSeparateMask(maskID, onClip: clipID, in: timelineID) else { return }
        editClip(clipID, in: timelineID) { clip in
            // Each goes right after the mask, so the last goes first.
            for part in clip.effects.maskParts(of: maskID).dropFirst().reversed() { clip.effects.splitOff(part.id) }
            clip.effects.unwrapMask(maskID)
        }
    }

    /// Whether a part can become a mask of its own: one in no region, with
    /// others left behind.
    func canSplitOffPart(_ id: UUID, onClip clipID: UUID, in timelineID: UUID) -> Bool {
        guard let clip = clipAndLayer(clipID, in: timelineID)?.clip, let part = clip.effect(id: id)?.part, part.within == nil else { return false }
        return clip.effects.maskParts(of: part.mask).count > 1
    }

    /// Takes a part out of its Combined Mask and makes it a mask of its own
    /// in the stack, so effects can go between the two: before the mask if
    /// it was its first part, else after. It cuts what is left there, as an
    /// Intersect does; one that was a Subtract keeps the other side, which
    /// cuts the same. Returns the mask it is now: itself, or a Combined Mask
    /// of its own where it has parts inside it or the whole had settings.
    @discardableResult
    mutating func splitOffPart(_ id: UUID, onClip clipID: UUID, in timelineID: UUID) -> UUID? {
        guard canSplitOffPart(id, onClip: clipID, in: timelineID) else { return nil }
        var made: UUID?
        editClip(clipID, in: timelineID) { clip in made = clip.effects.splitOff(id) }
        return made
    }

    /// Moves a part among those it is listed with, `by` places down.
    mutating func moveMaskPart(_ id: UUID, by places: Int, ofClip clipID: UUID, in timelineID: UUID) {
        editClip(clipID, in: timelineID) { clip in
            guard let part = clip.effect(id: id)?.part else { return }
            let listed = clip.effects.maskParts(of: part.mask, within: part.within)
            guard let from = listed.index(of: id) else { return }
            let to = (from + places).clamped(between: 0, and: listed.count - 1)
            guard to != from, let source = clip.effects.index(of: id) else { return }
            let moving = clip.effects.remove(at: source)
            guard let beside = clip.effects.index(of: listed[to].id) else { return }
            clip.effects.insert(moving, at: to > from ? beside + 1 : beside)
            clip.effects.settleMaskParts()
        }
    }

    /// Puts a part inside `region`, or outside any for nil. A region with
    /// parts of its own can't go inside another.
    mutating func setRegion(_ region: UUID?, ofPart id: UUID, ofClip clipID: UUID, in timelineID: UUID) {
        editClip(clipID, in: timelineID) { clip in
            guard let index = clip.effects.index(of: id), let part = clip.effects[index].part, region != id,
                  region == nil || clip.effects.maskParts(of: part.mask, within: id).isEmpty
            else { return }
            clip.effects[index].part?.within = region
            clip.effects.settleMaskParts()
        }
    }

    /// Makes a part count only from `start` to `end` of the clip's source,
    /// by its Amount holding at 0% on either side: a part for one drawing.
    /// Nil for `end` is the clip's end.
    mutating func countPart(_ id: UUID, onlyFrom start: CMTime, to end: CMTime?, ofClip clipID: UUID, in timelineID: UUID) {
        guard let clip = clipAndLayer(clipID, in: timelineID)?.clip else { return }
        editEffect(id, ofClip: clipID, in: timelineID) { effect in
            guard effect.part != nil else { return }
            effect.changeControl(.amount) { control in
                control.enabled = true
                let shown = control.values(at: start)
                let nothing = ComponentValue(values: [0])
                control.number.setAnimated(false, at: start)
                control.number.setAnimated(true, at: start)
                control.number.set(ComponentValue(values: (shown.first ?? 0) > 0 ? shown : [100]), at: start)
                TraceTool.hold(&control, at: start)
                if clip.trimStart < start {
                    control.number.set(nothing, at: clip.trimStart)
                    TraceTool.hold(&control, at: clip.trimStart)
                }
                if let end, end < clip.trimEnd {
                    control.number.set(nothing, at: end)
                    TraceTool.hold(&control, at: end)
                }
            }
        }
    }

    /// Gives a drawn mask a shape of its own from `time` (in the clip's
    /// source) on, to be drawn again or adjusted there: the shape it has,
    /// in a hold keyframe, with what was drawn before held until it.
    mutating func redrawShape(of id: UUID, at time: CMTime, ofClip clipID: UUID, in timelineID: UUID) {
        guard let clip = clipAndLayer(clipID, in: timelineID)?.clip else { return }
        editEffect(id, ofClip: clipID, in: timelineID) { effect in
            for index in effect.controls.indices where effect.isMaskShape(effect.controls[index]) {
                let shown = effect.controls[index].number.value(at: time)
                if !effect.controls[index].isAnimated {
                    effect.controls[index].number.setAnimated(true, at: CMTimeMinimum(clip.trimStart, time))
                }
                effect.controls[index].number.set(shown, at: time)
                if let before = effect.controls[index].number.keyframes.last(where: { $0.time < time })?.time {
                    TraceTool.hold(&effect.controls[index], at: before)
                }
                TraceTool.hold(&effect.controls[index], at: time)
            }
        }
    }

    /// Eases a drawn mask's shape at `time` to the next one, or holds it
    /// until then.
    mutating func setShape(of id: UUID, blendsToNext blends: Bool, at time: CMTime, ofClip clipID: UUID, in timelineID: UUID) {
        editEffect(id, ofClip: clipID, in: timelineID) { effect in
            for index in effect.controls.indices where effect.isMaskShape(effect.controls[index]) {
                guard let keyframe = effect.controls[index].number.keyframes.last(where: { $0.time <= time }), keyframe.hold == blends else { continue }
                effect.controls[index].number.toggleHold(at: keyframe.time)
            }
        }
    }

    /// The project as the viewer shows it for a designer's View and Solo:
    /// never saved, rendered or exported, since only the viewer is given it.
    func viewingMask(_ maskID: UUID, as view: SubjectMaskView, solo: UUID?, ofClip clipID: UUID, in timelineID: UUID) -> EditingProject {
        guard view != .result || solo != nil else { return self }
        var shown = self
        shown.editClip(clipID, in: timelineID) { clip in
            guard let mask = clip.effects.index(of: maskID) else { return }
            clip.effects[mask].maskView = view
            guard let solo, let alone = clip.effects.index(of: solo), clip.effects[alone].part?.mask == maskID else { return }
            for index in clip.effects.indices where clip.effects[index].part?.mask == maskID {
                let inside = clip.effects[index].part?.within == solo
                if index != alone, !inside { clip.effects[index].enabled = false }
            }
            clip.effects[alone].part = MaskPart(mask: maskID, mode: .add)
        }
        return shown
    }
}

// MARK: - Drawing

/// A Combined Mask at one moment, ready to draw.
struct CombinedMaskStep: Equatable, Sendable {
    struct Part: Equatable, Sendable {
        var mode: MaskCombining
        /// 0...1: how much of what it does is applied.
        var amount: Double
        /// What it does on its own, whole: a mask, key or matte step.
        var step: ResolvedStep
        /// For a region, what counts inside it.
        var inside: [Part]
    }

    var parts: [Part]
    var expand: Double
    var feather: Double
    var keepsOutside: Bool
    /// 0...1.
    var amount: Double
    var view: SubjectMaskView

    /// Nil when it cuts nothing: no part has anything to say, or it is
    /// mixed in at 0%.
    init?(_ effect: Effect, among effects: [Effect], at time: CMTime, center: CGPoint) {
        func single(_ kind: ControlKind) -> Double {
            guard let control = effect.control(kind), control.enabled else { return kind.defaultValues.first ?? 0 }
            return kind.clamped(control.values(at: time).first ?? 0)
        }
        amount = Self.amount(of: effect, at: time)
        parts = effects.maskParts(of: effect.id).compactMap { Self.part($0, among: effects, at: time, center: center) }
        guard amount > 0, !parts.isEmpty else { return nil }
        expand = single(.maskExpand)
        feather = max(0, single(.maskFeather))
        keepsOutside = effect.choice(.maskKeep, as: MaskKeep.self) == .outside && effect.control(.maskKeep)?.enabled != false
        view = effect.maskView
    }

    private static func amount(of effect: Effect, at time: CMTime) -> Double {
        guard let control = effect.control(.amount), control.enabled, let percent = control.values(at: time).first else { return 1 }
        return (percent / 100).clamped(between: 0, and: 1)
    }

    private static func part(_ effect: Effect, among effects: [Effect], at time: CMTime, center: CGPoint) -> Part? {
        guard effect.enabled, effect.missing == nil, let part = effect.part, let step = step(effect, at: time, center: center) else { return nil }
        let inside = part.within == nil
            ? effects.maskParts(of: part.mask, within: effect.id).compactMap { Self.part($0, among: effects, at: time, center: center) } : []
        return Part(mode: part.mode, amount: amount(of: effect, at: time), step: step, inside: inside)
    }

    /// `effect`'s own step, at its whole Amount and as a result, not a
    /// view: the Combined Mask applies the Amount.
    private static func step(_ effect: Effect, at time: CMTime, center: CGPoint) -> ResolvedStep? {
        switch effect.kind {
        case .matte:
            guard effect.input != nil, let take = effect.control(.matteMode), take.enabled, amount(of: effect, at: time) > 0 else { return nil }
            return .matte(effect: effect.id, mode: take.matteMode, amount: 1)
        case .pathMask:
            guard var mask = PathMaskStep(effect, at: time, center: center) else { return nil }
            mask.amount = 1
            return .pathMask(mask)
        case .subjectMask:
            guard var mask = SubjectMaskStep(effect, at: time, center: center) else { return nil }
            mask.amount = 1
            mask.view = .result
            return .subjectMask(mask)
        case _ where effect.kind.isLook:
            guard !effect.isNoOp, var look = LookStep(effect, at: time) else { return nil }
            look.amount = 1
            look.against = nil
            // A key's View shows its matte in place of the picture.
            look.choices = look.choices.filter { $0.key.savedName != "keyView" }
            return .look(look)
        default:
            return nil
        }
    }

    /// Whether a part's coverage comes from more than its settings and the
    /// picture: a matte made in the background, another picture or moment.
    var readsOtherPictures: Bool { parts.contains(where: Self.readsOthers) }

    private static func readsOthers(_ part: Part) -> Bool {
        if part.inside.contains(where: readsOthers) { return true }
        switch part.step {
        case .subjectMask, .matte: return true
        case .look(let look): return look.kind.definition.package.map { !$0.pictures.isEmpty } ?? false
        default: return false
        }
    }

    /// What it cuts, in words, for a render's key; `text` says a part's
    /// step.
    func keyText(_ text: (ResolvedStep) -> String) -> String {
        func n(_ value: Double) -> String { String(format: "%.5f", value) }
        func list(_ parts: [Part]) -> String {
            "[" + parts.map { "\($0.mode.rawValue) \(n($0.amount)) \(text($0.step)) \(list($0.inside))" }.joined(separator: "; ") + "]"
        }
        return "c \(n(expand)) \(n(feather)) \(keepsOutside ? "o" : "i") \(n(amount)) \(view.rawValue) " + list(parts)
    }
}

extension Effect {
    /// Whether this is a mask of a shape drawn or dragged, which can have
    /// another on another drawing.
    var isDrawnMask: Bool {
        [.pathMask, EffectKind(rawValue: "rectangleMask"), EffectKind(rawValue: "ellipseMask"), EffectKind(rawValue: "fourPointMask")].contains(kind)
    }

    /// Whether `control` is part of a drawn mask's shape, rather than how
    /// its edge or strength is, or where a Path Mask's whole shape is put.
    func isMaskShape(_ control: EffectControl) -> Bool {
        isDrawnMask && ![.maskFeather, .maskExpand, .maskKeep, .amount].contains(control.kind) && !MaskPlacement.controls.contains(control.kind)
            && !["maskFeather", "maskExpand", "maskKeep", "amount"].contains(control.kind.savedName)
    }

    /// Whether the shape at `time` eases to a later one; nil when there is
    /// no later one to ease to.
    func shapeBlendsToNext(at time: CMTime) -> Bool? {
        for control in controls where isMaskShape(control) {
            guard control.number.keyframes.contains(where: { $0.time > time }),
                  let keyframe = control.number.keyframes.last(where: { $0.time <= time })
            else { continue }
            return !keyframe.hold
        }
        return nil
    }
}
