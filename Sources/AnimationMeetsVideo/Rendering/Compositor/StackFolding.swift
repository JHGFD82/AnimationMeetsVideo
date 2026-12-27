import CoreGraphics
import CoreMedia
import Foundation

/// Where a clip's picture is and how opaque, after the Position, Scale,
/// Rotation and Opacity steps of its stack.
struct FoldedPlacement: Equatable {
    /// Maps the fitted picture to where it is drawn, in the frame's
    /// coordinates (pixels, origin top left, y down).
    var matrix = CGAffineTransform.identity
    var opacity = 1.0
    /// Where the anchor point is in the frame.
    var anchor: CGPoint

    /// Applies one Transform control. Steps work on the picture as it is on
    /// screen: Position moves along the screen's axes, and Scale and
    /// Rotation turn about the anchor, wherever it is.
    mutating func apply(_ control: EffectControl, movesAnchor: Bool, at time: CMTime) {
        guard control.enabled, !control.isNoOp else { return }
        let values = control.values(at: time)
        switch control.kind {
        case .position:
            guard values.count == 2 else { return }
            matrix = matrix.concatenating(CGAffineTransform(translationX: values[0], y: values[1]))
            if movesAnchor { anchor = CGPoint(x: anchor.x + values[0], y: anchor.y + values[1]) }
        case .scale:
            guard values.count == 2 else { return }
            matrix = aboutAnchor(CGAffineTransform(scaleX: values[0] / 100, y: values[1] / 100))
        case .rotation:
            guard let degrees = values.first else { return }
            matrix = aboutAnchor(CGAffineTransform(rotationAngle: degrees * .pi / 180))
        case .opacity:
            guard let percent = values.first else { return }
            opacity *= (percent / 100).clamped(between: 0, and: 1)
        default:
            break
        }
    }

    /// `matrix` followed by `change`, applied about the anchor.
    private func aboutAnchor(_ change: CGAffineTransform) -> CGAffineTransform {
        matrix
            .concatenating(CGAffineTransform(translationX: -anchor.x, y: -anchor.y))
            .concatenating(change)
            .concatenating(CGAffineTransform(translationX: anchor.x, y: anchor.y))
    }
}

/// One step of a clip's stack as the compositor draws it at a moment.
/// Consecutive Position, Scale, Rotation and Opacity steps are folded into
/// one `place`, so the picture is sampled once however many there are; a
/// step that reads another picture ends the run.
enum ResolvedStep: Equatable, Sendable {
    /// Moves the picture by `matrix` (in the frame's pixels, origin top
    /// left) and multiplies its alpha by `opacity`.
    case place(matrix: CGAffineTransform, opacity: Double)
    /// Keeps the picture as it is here, for a Blending step lower in the
    /// stack to blend against: it is how the picture was just before the
    /// effect with this ID.
    case mark(UUID)
    /// Blends the picture with the backdrop, or with the picture kept at
    /// the mark `against`. `amount` is 0...1.
    case blend(mode: BlendMode, amount: Double, against: UUID?)
    /// Grades the picture's color, a run of Color steps in the order listed.
    case color([ColorOp])
    /// Cuts the picture with the input of the effect with this ID. `amount`
    /// is 0...1.
    case matte(effect: UUID, mode: MatteMode, amount: Double)
    /// Draws a shape over the picture.
    case shape(ShapeStep)
    /// Cuts the picture to a path drawn with the pen (`PathMaskStep`).
    case pathMask(PathMaskStep)
    /// Cuts the picture to the subject of its footage (`SubjectMaskStep`).
    case subjectMask(SubjectMaskStep)
    /// Cuts the picture to what several masks and keys make together
    /// (`CombinedMaskStep`).
    case combinedMask(CombinedMaskStep)
    /// Strokes the outline of the shapes above, their strokes included.
    case outlineStroke(ShapeStroke)
    /// One of the looks of docs/psychedelic-effects.md (`LookRenderer`).
    case look(LookStep)
    /// Draws a sound over the picture, as a shape is drawn
    /// (`WaveformDrawing`).
    case waveform(WaveformStep)
}

/// A look's settings at one moment, ready to draw: each control's numbers
/// and choices, how much of it is mixed in, and the clip's time for the
/// looks that move on their own.
struct LookStep: Equatable, Sendable {
    var kind: EffectKind
    /// The effect, whose input a Displace takes its map from.
    var effectID: UUID
    /// Displace: the effect whose input picture it moves, the picture
    /// reaching it being the map; nil when its input is the map.
    var against: UUID?
    var numbers: [ControlKind: [Double]] = [:]
    var choices: [ControlKind: String] = [:]
    /// The clip's source time in seconds, for a look that moves by itself;
    /// 0 for one that doesn't, so its render key doesn't change with it.
    var seconds: Double
    /// 0...1.
    var amount: Double

    /// The step `effect` draws at source time `time`; nil when it draws
    /// nothing (mixed in at 0%).
    init?(_ effect: Effect, at time: CMTime) {
        kind = effect.kind
        effectID = effect.id
        against = effect.kind.readsAgainst ? effect.against : nil
        seconds = effect.changesOnItsOwn ? time.seconds : 0
        amount = 1
        for control in effect.controls where control.enabled {
            if control.kind.isChoice {
                choices[control.kind] = control.choice
            } else {
                numbers[control.kind] = control.values(at: time).enumerated().map { control.kind.clamped($1, index: $0) }
            }
        }
        if let percent = numbers[.amount]?.first { amount = (percent / 100).clamped(between: 0, and: 1) }
        guard amount > 0 else { return nil }
    }

    /// The step as text for the render key: every setting, in a fixed
    /// order, and the time, which a look that moves draws differently.
    var keyText: String {
        func format(_ value: Double) -> String { String(format: "%.6g", value) }
        let numbers = self.numbers.sorted { $0.key.rawValue < $1.key.rawValue }
            .map { "\($0.key.rawValue)=" + $0.value.map(format).joined(separator: ",") }
        let choices = self.choices.sorted { $0.key.rawValue < $1.key.rawValue }.map { "\($0.key.rawValue)=\($0.value)" }
        // A package's look draws what its version and files say, and
        // nothing until it is approved.
        let name = kind.definition.package.map { "\(kind.rawValue)@\($0.version)#\($0.renderIdentity)" } ?? kind.rawValue
        return ([name, format(seconds), format(amount), against?.uuidString ?? "-"] + numbers + choices).joined(separator: " ")
    }

    /// A control's numbers, or its kind's defaults when it is off or gone.
    func values(_ kind: ControlKind) -> [Double] {
        numbers[kind] ?? kind.defaultValues
    }

    func value(_ kind: ControlKind) -> Double {
        values(kind).first ?? 0
    }

    func choice<Option: RawRepresentable>(_ kind: ControlKind, as type: Option.Type = Option.self) -> Option?
    where Option.RawValue == String {
        (choices[kind] ?? kind.defaultChoice).flatMap(Option.init(rawValue:))
    }
}

enum StackFolding {
    /// Where the anchor point is in the frame at source time `time`: its
    /// offset from the middle of the picture, `center`. A shape or text
    /// clip's picture is its drawing, so there the offset is from the
    /// middle of its first shape (the frame's middle plus that shape's
    /// Position), and a shape moved by its Position still turns about
    /// itself.
    static func anchor(effects: [Effect], anchorPoint: AnimatedValue<Vector2>, at time: CMTime, center: CGPoint) -> CGPoint {
        let offset = anchorPoint.value(at: time)
        var origin = center
        if let shape = effects.first(where: { $0.enabled && $0.kind.drawsShape }),
           let position = shape.control(.shapePosition), position.enabled {
            let values = position.values(at: time)
            if values.count == 2 { origin = CGPoint(x: center.x + values[0], y: center.y + values[1]) }
        }
        return CGPoint(x: origin.x + offset.x, y: origin.y + offset.y)
    }

    /// The placement the stack's Transform effects give the fitted picture
    /// at source time `time`, as if nothing but them were in it.
    /// `center` is the center of the picture, where the anchor point's
    /// offset is measured from (see `anchor`).
    static func fold(effects: [Effect], anchorPoint: AnimatedValue<Vector2>, at time: CMTime, center: CGPoint) -> FoldedPlacement {
        fold(effects[...], from: anchor(effects: effects, anchorPoint: anchorPoint, at: time, center: center), at: time)
    }

    /// The Transform steps of `effects`, starting with the anchor at
    /// `anchor`.
    private static func fold(_ effects: ArraySlice<Effect>, from anchor: CGPoint, at time: CMTime) -> FoldedPlacement {
        var placement = FoldedPlacement(anchor: anchor)
        for effect in effects where effect.enabled && effect.kind == .transform {
            for control in effect.controls {
                placement.apply(control, movesAnchor: effect.movesAnchor, at: time)
            }
        }
        return placement
    }

    /// Where the steps after the effect at `index` put what it draws: an
    /// effect works in the frame's pixels at its own place in the stack,
    /// and the Transform effects below it move the picture afterwards.
    /// The whole fold with the fold of the effects above it undone (the
    /// anchor taken from the whole stack, as drawing does). Nil when those
    /// above scale the picture to nothing, so there is no way back.
    static func placement(after index: Int, effects: [Effect], anchorPoint: AnimatedValue<Vector2>, at time: CMTime, center: CGPoint) -> CGAffineTransform? {
        let start = anchor(effects: effects, anchorPoint: anchorPoint, at: time, center: center)
        let whole = fold(effects[...], from: start, at: time).matrix
        let above = fold(effects.prefix(max(0, min(index, effects.count))), from: start, at: time).matrix
        guard abs(above.a * above.d - above.b * above.c) > 1e-12 else { return nil }
        return above.inverted().concatenating(whole)
    }

    /// The steps to draw for the stack at source time `time`: nothing while
    /// every control is at its default. `timelineTime` is the time in the
    /// clip's timeline, which a Waveform hears the sound at; the source
    /// time stands in for it when not given.
    static func steps(
        effects: [Effect], anchorPoint: AnimatedValue<Vector2>, at time: CMTime, center: CGPoint, timelineTime: CMTime? = nil
    ) -> [ResolvedStep] {
        var placement = FoldedPlacement(anchor: anchor(effects: effects, anchorPoint: anchorPoint, at: time, center: center))
        var colors: [ColorOp] = []
        var steps: [ResolvedStep] = []
        // What has built up becomes steps; the anchor keeps its place in the
        // frame, so what follows turns about it as before. Moving a picture
        // and grading its color don't depend on each other, so a run of both
        // is one move and one grade whatever order they were listed in.
        func flush() {
            if placement.matrix != .identity || placement.opacity != 1 {
                steps.append(.place(matrix: placement.matrix, opacity: placement.opacity))
                placement.matrix = .identity
                placement.opacity = 1
            }
            if !colors.isEmpty {
                steps.append(.color(colors))
                colors = []
            }
        }
        // Shapes joined to one above them, which draws them all; one that
        // cuts a group is drawn with each of its shapes.
        let joined = effects.contains { $0.combining != .separate } ? effects.drawnOutlines : nil
        let targets = Set(effects.compactMap { $0.kind.readsAgainst && $0.enabled ? $0.against : nil })

        for (position, effect) in effects.enumerated() {
            // Its Combined Mask draws it.
            guard effect.part == nil else { continue }
            if targets.contains(effect.id) {
                flush()
                steps.append(.mark(effect.id))
            }
            guard effect.enabled else { continue }
            switch effect.kind {
            case .transform:
                for control in effect.controls {
                    placement.apply(control, movesAnchor: effect.movesAnchor, at: time)
                }
            case .color:
                for control in effect.controls where control.enabled && !control.isNoOp {
                    if let op = ColorOp(control, at: time) { colors.append(op) }
                }
            case .matte:
                // Without a picture to cut with there is nothing to do.
                guard effect.input != nil, let take = effect.control(.matteMode), take.enabled else { continue }
                var amount = 1.0
                if let control = effect.control(.amount), control.enabled, let percent = control.values(at: time).first {
                    amount = (percent / 100).clamped(between: 0, and: 1)
                }
                guard amount > 0 else { continue }
                flush()
                steps.append(.matte(effect: effect.id, mode: take.matteMode, amount: amount))
            case .solid, .rectangle, .ellipse, .polygon, .star, .path, .svg, .text:
                // Drawn over what the steps above made of the picture, so
                // they come first.
                // Text takes the Text Animators and Behaviors directly below it.
                let animators = effects.textAnimators(ofTextAt: position)
                // And the outline of the last shape above it, to follow.
                guard let group = joined.map({ effect.isCombinableShape ? $0[position] : [position] }) ?? [position] else { continue }
                let followed = group.contains { effects[$0].kind == .text } ? pathAbove(steps) : nil
                let made = group.count > 1
                    ? ShapeStep.combined(
                        group.map { effects[$0] }, animators: group.map { effects.textAnimators(ofTextAt: $0) }, followed: followed, at: time, center: center
                    )
                    : ShapeStep(effect, at: time, center: center, animators: animators, followed: followed)
                guard let shape = made else { continue }
                flush()
                steps.append(.shape(shape))
            case .pathMask:
                // An open or empty path cuts nothing.
                guard let mask = PathMaskStep(effect, at: time, center: center) else { continue }
                flush()
                steps.append(.pathMask(mask))
            case .subjectMask:
                guard let mask = SubjectMaskStep(effect, at: time, center: center) else { continue }
                flush()
                steps.append(.subjectMask(mask))
            case .combinedMask:
                guard let mask = CombinedMaskStep(effect, among: effects, at: time, center: center) else { continue }
                flush()
                steps.append(.combinedMask(mask))
            case .stroke:
                guard let style = ShapeStroke(effect, at: time) else { continue }
                flush()
                steps.append(.outlineStroke(style))
            case .waveform:
                let follows = effect.choice(.waveShape, as: WaveformShape.self) == .path
                guard let setup = WaveformSetup(effect, at: time, center: center, followed: follows ? pathAbove(steps) : nil) else { continue }
                flush()
                steps.append(.waveform(WaveformStep(effectID: effect.id, setup: setup, time: (timelineTime ?? time).seconds)))
            case .blending:
                guard let mode = effect.control(.mode), mode.enabled, mode.blendMode != .normal else { continue }
                var amount = 1.0
                if let control = effect.control(.amount), control.enabled, let percent = control.values(at: time).first {
                    amount = (percent / 100).clamped(between: 0, and: 1)
                }
                guard amount > 0 else { continue }
                flush()
                steps.append(.blend(mode: mode.blendMode, amount: amount, against: effect.against))
            case _ where effect.kind.isLook:
                guard let look = LookStep(effect, at: time) else { continue }
                flush()
                steps.append(.look(look))
            default:
                // Sound effects live in a clip's `audioEffects`, played by
                // its audio track's tap. Keyframing effects draw nothing:
                // the keyframes they wrote are on the controls below.
                continue
            }
        }
        flush()
        return steps
    }

    /// The outline of the last shape drawn in `steps`, for text or a
    /// Waveform after it to follow.
    private static func pathAbove(_ steps: [ResolvedStep]) -> TextPath? {
        for case .shape(let above) in steps.reversed() {
            if case .text = above.outline { continue }
            return TextPath(flattening: above.path)
        }
        return nil
    }
}

/// A Path Mask at one moment, ready to draw: its path in the frame's
/// pixels (origin top left, y down), how far it is grown or shrunk and
/// softened, which side is kept and how much of the cut is applied.
struct PathMaskStep: Equatable, Sendable {
    var path: FreePath
    /// The middle of the frame, which the path's points are measured from.
    var center: CGPoint
    /// Pixels the path is grown by; negative shrinks it.
    var expand: Double
    /// Pixels across which the edge goes from kept to cut, centered on it.
    var feather: Double
    var keepsOutside: Bool
    /// 0...1.
    var amount: Double

    /// The step `effect` draws at source time `time`; nil when it cuts
    /// nothing: its path off, open or of fewer than two points, or mixed in
    /// at 0%.
    init?(_ effect: Effect, at time: CMTime, center: CGPoint) {
        guard let control = effect.control(.path), control.enabled else { return nil }
        let path = control.freePath(at: time)
        guard path.encloses else { return nil }
        func single(_ kind: ControlKind) -> Double {
            guard let control = effect.control(kind), control.enabled else { return kind.defaultValues.first ?? 0 }
            return kind.clamped(control.values(at: time).first ?? 0)
        }
        amount = 1
        if let control = effect.control(.amount), control.enabled, let percent = control.values(at: time).first {
            amount = (percent / 100).clamped(between: 0, and: 1)
        }
        guard amount > 0 else { return nil }
        self.path = path
        self.center = center
        expand = single(.maskExpand)
        feather = max(0, single(.maskFeather))
        keepsOutside = effect.choice(.maskKeep, as: MaskKeep.self) == .outside && effect.control(.maskKeep)?.enabled != false
    }

    /// The area kept, before feathering, in the frame's pixels: the path,
    /// grown or shrunk by `expand` with Core Graphics' path operations.
    var area: CGPath {
        let outline = path.cgPath(origin: center)
        guard expand != 0 else { return outline }
        let band = outline.copy(strokingWithWidth: abs(expand) * 2, lineCap: .round, lineJoin: .round, miterLimit: 10)
        return expand > 0 ? outline.union(band) : outline.subtracting(band)
    }

    /// What it cuts, in words, for a render's key.
    var keyText: String {
        func n(_ value: Double) -> String { String(format: "%.5f", value) }
        return "q \(n(center.x)),\(n(center.y)) \(n(expand)) \(n(feather)) \(keepsOutside ? "o" : "i") \(n(amount)) "
            + path.values.map(n).joined(separator: ",")
    }
}

/// A Subject Mask's settings at one moment. Which matte it cuts with is
/// the compositor's to find, from the footage it follows then
/// (`SubjectMaskFollowing`).
struct SubjectMaskStep: Equatable, Sendable {
    /// Pixels the subject is grown by; negative shrinks it.
    var expand: Double
    /// Pixels across which the edge goes from kept to cut, centered on it.
    var feather: Double
    var keepsOutside: Bool
    /// 0...1.
    var amount: Double
    /// Its Path, closed: what it encloses is the subject too, in the
    /// frame's pixels at the effect's place, as a Path Mask's is. Grown
    /// and feathered with the rest, not on its own.
    var adds: PathMaskStep?
    /// On an adjustment clip, which footage it reaches it follows.
    var follows: SubjectFollows = .top
    /// Its cut, or the matte to judge it by.
    var view: SubjectMaskView = .result

    /// Nil when it cuts nothing: mixed in at 0%.
    init?(_ effect: Effect, at time: CMTime, center: CGPoint) {
        func single(_ kind: ControlKind) -> Double {
            guard let control = effect.control(kind), control.enabled else { return kind.defaultValues.first ?? 0 }
            return kind.clamped(control.values(at: time).first ?? 0)
        }
        amount = 1
        if let control = effect.control(.amount), control.enabled, let percent = control.values(at: time).first {
            amount = (percent / 100).clamped(between: 0, and: 1)
        }
        guard amount > 0 else { return nil }
        expand = single(.maskExpand)
        feather = max(0, single(.maskFeather))
        keepsOutside = effect.choice(.maskKeep, as: MaskKeep.self) == .outside && effect.control(.maskKeep)?.enabled != false
        follows = effect.subjectFollows
        view = effect.subjectView
        if var path = PathMaskStep(effect, at: time, center: center), path.path.encloses {
            path.expand = 0
            path.feather = 0
            adds = path
        }
    }

    init(expand: Double = 0, feather: Double = 0, keepsOutside: Bool = false, amount: Double = 1) {
        self.expand = expand
        self.feather = feather
        self.keepsOutside = keepsOutside
        self.amount = amount
    }

    /// What it cuts, in words, for a render's key.
    var keyText: String {
        func n(_ value: Double) -> String { String(format: "%.5f", value) }
        return "u \(n(expand)) \(n(feather)) \(keepsOutside ? "o" : "i") \(n(amount))" + (follows == .top ? "" : " f\(follows.rawValue)")
            + (view == .result ? "" : " v\(view.rawValue)")
            + (adds.map { " + " + $0.keyText } ?? "")
    }
}
