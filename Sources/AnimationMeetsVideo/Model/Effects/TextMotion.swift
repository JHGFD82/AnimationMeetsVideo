import CoreMedia
import Foundation

/// A ready-made way for a text's letters to move, which the Text Designer
/// adds under it (docs/text-designer.md, "Motions"): a Text Behavior set up
/// to keep going, or a Text Animator with its Offset keyframed, which
/// brings the letters in one after another. Every setting is an ordinary
/// one afterward.
enum TextMotion: String, CaseIterable, Identifiable, Sendable {
    // They keep going.
    case wave, sway, pulse, shimmer, jitter, fan
    // They bring the letters in.
    case typeOn, riseIn, dropIn, popIn, spinIn

    var id: Self { self }

    var name: String {
        switch self {
        case .wave: "Wave"
        case .sway: "Sway"
        case .pulse: "Pulse"
        case .shimmer: "Shimmer"
        case .jitter: "Jitter"
        case .fan: "Fan"
        case .typeOn: "Type On"
        case .riseIn: "Rise In"
        case .dropIn: "Drop In"
        case .popIn: "Pop In"
        case .spinIn: "Spin In"
        }
    }

    /// What it does, for a tile's help and VoiceOver.
    var summary: String {
        switch self {
        case .wave: "The letters rise and fall, one after another"
        case .sway: "The letters swing from their feet"
        case .pulse: "The letters grow and shrink in turn"
        case .shimmer: "A dimness passes through the letters"
        case .jitter: "Each letter shakes on its own, twelve times a second"
        case .fan: "The letters lean from left to right, and hold still"
        case .typeOn: "The letters appear one after another"
        case .riseIn: "The letters come up into place, one after another"
        case .dropIn: "The letters fall into place, one after another"
        case .popIn: "The letters grow from nothing, one after another"
        case .spinIn: "The letters turn into place, one after another"
        }
    }

    /// Whether it brings the letters in rather than keeping them moving.
    var arrives: Bool { kind == .textAnimator }

    var kind: EffectKind {
        switch self {
        case .wave, .sway, .pulse, .shimmer, .jitter, .fan: .textBehavior
        case .typeOn, .riseIn, .dropIn, .popIn, .spinIn: .textAnimator
        }
    }

    static let moving = allCases.filter { !$0.arrives }
    static let arriving = allCases.filter(\.arrives)

    /// `effect`, new and of this motion's kind, set up for letters `size`
    /// pixels high. One that arrives does from `start` until `end`, source
    /// times.
    func setUp(_ effect: inout Effect, size: Double, from start: CMTime, to end: CMTime) {
        func set(_ kind: ControlKind, _ values: Double...) {
            effect.changeControl(kind) { $0.number = AnimatedValue(ComponentValue(values: values)) }
        }
        func turn(from first: Double, to last: Double) {
            set(.behaviorFirstRotation, first)
            set(.behaviorLastRotation, last)
        }
        /// Passes over the range, and how fast they go by.
        func flow(_ pattern: TextBehaviorPattern, passes: Double, speed: Double) {
            effect.changeControl(.behaviorPattern) { $0.choice = pattern.rawValue }
            set(.behaviorPasses, passes)
            set(.behaviorSpeed, speed)
        }
        let step = max(1, size.rounded())
        switch self {
        case .wave:
            turn(from: 0, to: 0)
            set(.behaviorFirstPosition, 0, (step * 0.2).rounded())
            set(.behaviorLastPosition, 0, -(step * 0.2).rounded())
            flow(.oscillate, passes: 3, speed: 1.5)
        case .sway:
            turn(from: -8, to: 8)
            set(.behaviorFirstPivot, 50, 100)
            set(.behaviorLastPivot, 50, 100)
            flow(.oscillate, passes: 2, speed: 1)
        case .pulse:
            turn(from: 0, to: 0)
            set(.behaviorFirstScale, 85)
            set(.behaviorLastScale, 115)
            flow(.oscillate, passes: 2, speed: 1.5)
        case .shimmer:
            turn(from: 0, to: 0)
            set(.behaviorFirstOpacity, 100)
            set(.behaviorLastOpacity, 30)
            flow(.oscillate, passes: 2, speed: 1.5)
        case .jitter:
            turn(from: -6, to: 6)
            set(.behaviorFirstPosition, 0, (step * 0.04).rounded(.up))
            set(.behaviorLastPosition, 0, -(step * 0.04).rounded(.up))
            flow(.random, passes: 1, speed: 12)
        case .fan:
            turn(from: -30, to: 30)
        case .typeOn, .riseIn, .dropIn, .popIn, .spinIn:
            set(.animatorOpacity, 0)
            if self == .riseIn { set(.animatorPosition, 0, (step * 0.6).rounded()) }
            if self == .dropIn { set(.animatorPosition, 0, -(step * 0.8).rounded()) }
            if self == .popIn { set(.animatorScale, 0) }
            if self == .spinIn {
                set(.animatorRotation, -90)
                set(.animatorScale, 40)
            }
            // The range leaves the letters from the first on, each in
            // place once it has.
            effect.changeControl(.animatorOffset) { offset in
                offset.number.setAnimated(true, at: start)
                offset.setComponent(0, to: 0, at: start)
                offset.setComponent(0, to: 100, at: end)
            }
        }
    }
}

extension TimelineClip {
    /// The Text effect the Text Designer works on: the one picked, or that
    /// the one picked animates, or else the first.
    func designedText(picked: UUID?) -> Effect? {
        if let picked, let index = effects.index(of: picked) {
            if effects[index].kind == .text { return effects[index] }
            if effects[index].kind.animatesText, effects.textAnimatorHasText(at: index) {
                return effects.prefix(index).last { $0.kind == .text }
            }
        }
        return effects.first { $0.kind == .text }
    }

    /// The Text Animators and Behaviors of the text `textID`, top to bottom.
    func textAnimators(of textID: UUID) -> [Effect] {
        effects.index(of: textID).map { effects.textAnimators(ofTextAt: $0) } ?? []
    }
}

extension EditingProject {
    /// How long the letters take to arrive: a second, or half the clip
    /// when that is shorter.
    static let textArrival = CMTime(value: 1, timescale: 1)

    /// Adds an effect that animates the letters of the text `textID`, below
    /// any it has: `motion`, or a plain one of `kind`. Its ID, or nil when
    /// the clip has no such text.
    @discardableResult
    mutating func addTextMotion(
        _ motion: TextMotion?, kind: EffectKind = .textBehavior, toText textID: UUID, ofClip clipID: UUID, in timelineID: UUID
    ) -> UUID? {
        guard let timeline = timeline(id: timelineID), let clip = clipAndLayer(clipID, in: timelineID)?.clip,
              let at = clip.effects.index(of: textID), clip.effects[at].kind == .text
        else { return nil }
        let below = clip.effects.textAnimators(ofTextAt: at).last.flatMap { clip.effects.index(of: $0.id) } ?? at
        let kind = motion?.kind ?? kind
        guard kind.animatesText, let added = addEffect(kind, toClip: clipID, in: timelineID, at: below + 1) else { return nil }
        guard let motion else { return added }
        let frame = timeline.frameDuration, length = CMTimeSubtract(clip.endOffset, clip.startOffset)
        let arrival = CMTimeMinimum(Self.textArrival, timeline.frameAligned(CMTimeMultiplyByRatio(length, multiplier: 1, divisor: 2), .down))
        let start = clip.shownSourceTime(atTimelineTime: clip.startOffset, frame: frame)
        let end = clip.shownSourceTime(atTimelineTime: CMTimeAdd(clip.startOffset, CMTimeMaximum(arrival, frame)), frame: frame)
        let size = clip.effects[at].control(.fontSize)?.values(at: start).first ?? 100
        editEffect(added, ofClip: clipID, in: timelineID) { motion.setUp(&$0, size: size, from: start, to: end) }
        return added
    }

    /// Slides the pattern of the Text Behavior or the range of the Text
    /// Animator `effectID` by `share` of its range, from where `opened` has
    /// it, at source time `time`: what dragging the Text Designer's chart
    /// along does.
    mutating func slideTextMotion(
        _ effectID: UUID, by share: Double, from opened: Effect, at time: CMTime, ofClip clipID: UUID, in timelineID: UUID
    ) {
        func number(_ kind: ControlKind) -> Double {
            opened.control(kind).flatMap { $0.enabled ? $0.values(at: time).first : nil } ?? kind.defaultValues.first ?? 0
        }
        let kind: ControlKind, value: Double
        if opened.kind == .textBehavior {
            guard opened.choice(.behaviorPattern) != TextBehaviorPattern.random else { return }
            kind = .behaviorOffset
            // One trip there is as wide as the range over its passes.
            value = ((number(kind) + share * number(.behaviorPasses)) * 1000).rounded() / 1000
        } else {
            kind = .animatorOffset
            value = (number(kind) + share * 100).rounded()
        }
        editEffect(effectID, ofClip: clipID, in: timelineID) { effect in
            if effect.control(kind) == nil { effect.addControl(kind) }
            effect.changeControl(kind) { control in
                control.enabled = true
                control.setComponent(0, to: value, at: time)
            }
        }
    }
}
