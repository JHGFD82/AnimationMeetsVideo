import CoreGraphics
import CoreMedia
import Foundation

// The model behind effect stacks (see docs/effects.md). A visual clip holds
// an ordered list of effects, each an ordered list of controls, and the
// renderer applies them top to bottom. Everything starts as a no-op: a
// control at its default changes nothing.

/// How a Blending step combines the clip with what it is blended against.
enum BlendMode: String, CaseIterable, Identifiable, Sendable {
    case normal, darken, multiply, colorBurn, linearBurn
    case lighten, screen, colorDodge, add
    case overlay, softLight, hardLight
    case difference, exclusion, subtract, divide
    case hue, saturation, color, luminosity

    var id: Self { self }

    var name: String {
        switch self {
        case .normal: "Normal"
        case .darken: "Darken"
        case .multiply: "Multiply"
        case .colorBurn: "Color Burn"
        case .linearBurn: "Linear Burn"
        case .lighten: "Lighten"
        case .screen: "Screen"
        case .colorDodge: "Color Dodge"
        case .add: "Add"
        case .overlay: "Overlay"
        case .softLight: "Soft Light"
        case .hardLight: "Hard Light"
        case .difference: "Difference"
        case .exclusion: "Exclusion"
        case .subtract: "Subtract"
        case .divide: "Divide"
        case .hue: "Hue"
        case .saturation: "Saturation"
        case .color: "Color"
        case .luminosity: "Luminosity"
        }
    }
}

/// A group of effects in the library.
enum EffectCategory: String, CaseIterable, Identifiable, Sendable {
    case foundations
    /// Text and the shapes, which make graphic clips of their own (the
    /// browser's Generators tab), and what works on them in such a clip's
    /// stack: Stroke, Text Animator and Text Behavior, the only ones the
    /// library lists. Stroke works on any clip: with no shapes to follow
    /// it strokes the edge of the picture's alpha (`AlphaStroke`).
    case shapes
    case mattes
    /// Corrects color: levels, curves-like tone, black and white.
    case correction
    /// Softens or sharpens by reading beside each pixel.
    case blur
    /// Cuts the picture by its color or brightness, or to a shape, as
    /// packages: keys and masks.
    case keying
    /// Light added to the picture: glows, vignettes, flares.
    case light
    /// Shadows the picture casts, or that fall on it.
    case shadow
    /// Redraws the picture as something else: halftone, pixelate, emboss.
    case stylize
    /// Remaps the picture's colors (see docs/psychedelic-effects.md).
    case recolor
    /// Grain, snow and procedural fields.
    case noise
    /// Moves pixels, keeping their colors.
    case distortion
    /// A pattern's cell and a pattern clip's own settings, each kept as an
    /// effect so its controls are keyframed, edited and saved as any are
    /// (`PatternSetup`). Not offered: neither can be added to a stack.
    case pattern
    /// Effects that draw nothing and write keyframes onto other controls
    /// instead (see docs/keyframing-effects.md).
    case keyframing
    case sound

    var id: Self { self }

    var name: String {
        switch self {
        case .foundations: "Foundations"
        case .shapes: "For Shapes & Text"
        case .mattes: "Mattes"
        case .correction: "Color Correction"
        case .blur: "Blur & Sharpen"
        case .keying: "Keying & Masks"
        case .light: "Light"
        case .shadow: "Shadows"
        case .stylize: "Stylize"
        case .recolor: "Color"
        case .noise: "Noise"
        case .distortion: "Distortion"
        case .pattern: "Pattern"
        case .keyframing: "Keyframing"
        case .sound: "Sound"
        }
    }
}

/// What a Matte takes from its picture to cut the clip with.
enum MatteMode: String, CaseIterable, Identifiable, Sendable {
    /// The clip shows where the picture is opaque.
    case alpha
    /// The clip shows where the picture is bright.
    case luma
    case invertedAlpha
    case invertedLuma

    var id: Self { self }

    var name: String {
        switch self {
        case .alpha: "Alpha"
        case .luma: "Luma"
        case .invertedAlpha: "Inverted Alpha"
        case .invertedLuma: "Inverted Luma"
        }
    }

    var usesLuma: Bool { self == .luma || self == .invertedLuma }
    var isInverted: Bool { self == .invertedAlpha || self == .invertedLuma }
}

/// A picture an effect takes besides the clip's: it comes from the browser,
/// not the timeline, so it takes up no layer and belongs to the clip, as
/// part of the effect's step. See docs/effects.md, "Inputs".
struct EffectInput: Equatable, Sendable {
    enum Source: Equatable, Sendable {
        case asset(UUID)
        case timeline(UUID)
    }

    var source: Source
    /// Where in the input it is when the clip starts. A moving input plays
    /// from the start of the clip.
    var offset = CMTime.zero
    /// Whether it plays again from its start at its end, rather than holding
    /// its last frame.
    var loops = false
}

/// A kind of effect the library offers, by the name it is saved under.
/// What it is (its name, category and controls) is its definition in the
/// `EffectRegistry`; the built-in kinds are in BuiltInEffects.swift. Sound
/// effects (see docs/audio.md, "Sound effects") go in a clip's
/// `audioEffects` and play through the EQ's own filters or Apple's Audio
/// Units; the rest change its picture.
struct EffectKind: RawRepresentable, Hashable, Identifiable, Sendable {
    let rawValue: String

    /// The kind saved as `rawValue`, if one is registered.
    init?(rawValue: String) {
        guard EffectRegistry.current.effect(named: rawValue) != nil else { return nil }
        self.rawValue = rawValue
    }

    /// One of the kinds in BuiltInEffects.swift, which are always
    /// registered.
    init(builtIn rawValue: String) {
        self.rawValue = rawValue
    }

    /// Every registered kind that can be added and saved, in the library's
    /// order.
    static var all: [EffectKind] { EffectRegistry.current.addable }

    var id: Self { self }

    var definition: EffectDefinition { EffectRegistry.current.definition(of: self) }

    var name: String { definition.name }

    var category: EffectCategory { definition.category }

    /// Whether it works on the clip's sound rather than its picture.
    var isAudio: Bool { category == .sound }

    /// Whether it writes keyframes onto another control rather than
    /// changing the picture or the sound.
    var isKeyframing: Bool { category == .keyframing }

    /// For a Keyframing effect: whether it reshapes the target's own
    /// keyframes, rather than making a signal combined with them.
    var reshapesTarget: Bool { definition.reshapesTarget }

    /// Whether it is one of the shapes, or strokes them.
    var isShape: Bool { category == .shapes }

    /// Whether it draws a shape of its own, rather than stroking others.
    var drawsShape: Bool { definition.drawsShape }

    var systemImage: String { definition.systemImage }

    /// Whether the effect takes a picture dragged from the browser.
    var takesInput: Bool { definition.takesInput }

    /// Whether it can read the picture as it was before an earlier effect
    /// in the stack ("Against"): Blending blends with it, Displace moves it.
    var readsAgainst: Bool { definition.readsAgainst }

    /// Whether the picture it makes depends on the size it is drawn at, so a
    /// nested timeline holding it can't have its move pushed into its
    /// layers (a blur whose radius is in pixels, say). Effects that work on
    /// single pixels, or move them, don't, and shapes are drawn at the size
    /// they end up.
    var dependsOnPixelSize: Bool { definition.dependsOnPixelSize }

    /// Whether it is one of the looks of docs/psychedelic-effects.md, or
    /// another package's, which are drawn as a `.look` step.
    var isLook: Bool { definition.isLook }

    /// Whether it reads beside each pixel or moves pixels, rather than
    /// changing each one where it is: a warp or general kernel, or a
    /// built-in filter after it (a blur). Opacity and shapes above it are
    /// settled first, and a Stroke below it has no outline to follow.
    var readsBesidePixels: Bool { definition.readsBesidePixels }

    /// Whether, as a look, it changes what the shapes above it cover, so
    /// a Stroke below follows the picture's alpha, not their outlines:
    /// keys and masks, and whatever reads beside each pixel.
    var endsShapeOutlines: Bool { readsBesidePixels || category == .keying }

    /// Whether it replaces the picture with one it makes, rather than
    /// changing the one that reaches it.
    var generates: Bool { definition.generates }

    /// The controls a new effect of this kind lists, in order.
    var controlKinds: [ControlKind] { definition.controlKinds }
}

/// One control of an effect, by the name it is saved under. Each is a step
/// of its own. What it holds is its definition in the `EffectRegistry`.
struct ControlKind: RawRepresentable, Hashable, Identifiable, Sendable {
    let rawValue: String

    /// The kind saved as `rawValue`, if one is registered.
    init?(rawValue: String) {
        guard EffectRegistry.current.control(named: rawValue) != nil else { return nil }
        self.rawValue = rawValue
    }

    /// One of the kinds in BuiltInEffects.swift, which are always
    /// registered.
    init(builtIn rawValue: String) {
        self.rawValue = rawValue
    }

    var id: Self { self }

    var definition: ControlDefinition { EffectRegistry.current.definition(of: self) }

    var name: String { definition.name }

    /// The effect kind that lists the control; for one every shape lists,
    /// the rectangle.
    var effectKind: EffectKind { definition.effectKind }

    /// Whether the control changes nothing at its default, so it can be
    /// shown dimmed there. A compressor's, limiter's or voice isolation's
    /// controls always matter: at their defaults they still work. So do a
    /// shape's, which draw it.
    var hasNeutralDefault: Bool { definition.hasNeutralDefault }

    /// Whether the control is a choice from a list rather than numbers.
    var isChoice: Bool { !definition.choiceOptions.isEmpty }

    /// What a choice offers, as raw values and names; empty for numbers.
    var choiceOptions: [(id: String, name: String)] { definition.choiceOptions }

    /// What a new choice control picks.
    var defaultChoice: String? { definition.defaultChoice }

    /// Whether its two axes can be linked, so editing one changes the other
    /// in proportion.
    var isLinkable: Bool { linksByDefault || self == .shapeSize || self == .patternSize || self == .cellSize || definition.isLinkable }

    /// Whether a new control's axes are linked: a scale's are, a shape's or
    /// a mask's size, whose width is usually set on its own, isn't.
    var linksByDefault: Bool { self == .scale || self == .contentsScale || self == .offsetScale || self == .maskScale }

    /// Whether the control is a color: red, green, blue and alpha, 0...1,
    /// as the timeline's encoded values (as a transition's dip color is).
    var isColor: Bool { definition.isColor }

    /// Whether it is a tone curve, edited on its effect's graph (see
    /// `ToneCurve`), not as numbers.
    var isCurve: Bool { definition.isCurve }

    /// Whether it is a free path (`FreePath`), drawn with the pen, not
    /// typed.
    var isPath: Bool { definition.isPath }

    /// The color a curve's line is drawn in.
    var curveTint: CurveTint { definition.curveTint }

    /// Whether it is a position in the frame that the viewer shows a
    /// handle for (`PointControlHandles`): a package's `point` that
    /// doesn't opt out.
    var hasViewerHandle: Bool {
        let definition = definition
        return definition.isPoint && definition.showsViewerHandle
    }

    /// The names of its components, for a graph's legend; none for a
    /// curve, whose numbers are its points, not values to graph.
    var componentNames: [String] { definition.legend }

    /// What the control holds while it changes nothing.
    var defaultValues: [Double] { definition.defaultValues }

    var unit: String { definition.unit }

    /// How far one point of dragging a value moves it: a pixel, a percent,
    /// a degree, a tenth of a stop.
    var dragStep: Double { definition.dragStep }

    /// What a component is limited to, if anything.
    var range: ClosedRange<Double>? { definition.range }

    /// Whether the control counts something, so it holds whole numbers.
    var isWhole: Bool { definition.isWhole }

    /// A component limited to what the control allows; a count is whole.
    func clamped(_ component: Double) -> Double {
        Self.clamped(component, definition)
    }

    private static func clamped(_ component: Double, _ definition: ControlDefinition) -> Double {
        ControlClamp(definition)(component)
    }

    /// A shown value with its unit.
    func label(_ shown: Double) -> String {
        let definition = definition
        return NumericExpression.format(shown, maxFractionDigits: definition.dragStep < 1 ? 2 : 1) + definition.unit
    }

    // MARK: Components

    /// Whether a new control of this kind is on: an EQ's bands start off,
    /// to be switched on as they're needed, and so does a Text Animator's
    /// Fill, which would otherwise recolor the letters it selects.
    /// A pattern clip's Size does too: until it is set, it is the frame's.
    var startsEnabled: Bool { equalizerBand == nil && self != .animatorFill && self != .animatorStroke && self != .patternSize }

    /// The EQ band the control is, if it is one.
    var equalizerBand: EqualizerBand? { definition.equalizerBand }

    /// The unit of one component. Most controls' components share one; an
    /// EQ band's frequency, gain and Q each have their own.
    func unit(ofComponent index: Int) -> String {
        let definition = definition
        return definition.equalizerBand?.unit(ofComponent: index) ?? definition.unit
    }

    /// What one component is limited to, if anything.
    func range(ofComponent index: Int) -> ClosedRange<Double>? {
        let definition = definition
        return definition.equalizerBand?.range(ofComponent: index) ?? definition.range
    }

    /// How far one point of dragging one component moves it.
    func dragStep(ofComponent index: Int) -> Double {
        let definition = definition
        return definition.equalizerBand?.dragStep(ofComponent: index) ?? definition.dragStep
    }

    /// One component limited to what the control allows there.
    func clamped(_ component: Double, index: Int) -> Double {
        let definition = definition
        guard let band = definition.equalizerBand else { return Self.clamped(component, definition) }
        let range = band.range(ofComponent: index)
        return component.clamped(between: range.lowerBound, and: range.upperBound)
    }

    /// One component's shown value with its unit.
    func label(_ shown: Double, component index: Int) -> String {
        let definition = definition
        let band = definition.equalizerBand
        let step = band?.dragStep(ofComponent: index) ?? definition.dragStep
        let unit = band?.unit(ofComponent: index) ?? definition.unit
        return NumericExpression.format(shown, maxFractionDigits: step < 1 ? 2 : 1) + unit
    }
}

/// One control of an effect: a single value or keyframes (in the clip's
/// source time), or for a choice the option picked.
/// What a control's components are limited to, looked up once from its
/// definition, so the audio thread can clamp without reading the effect
/// registry (F129, code-review-notes.md).
struct ControlClamp: Sendable {
    let range: ClosedRange<Double>?
    /// Whether the control counts something, so it holds whole numbers.
    let whole: Bool

    init(_ kind: ControlKind) {
        self.init(kind.definition)
    }

    init(_ definition: ControlDefinition) {
        range = definition.range
        whole = definition.isWhole
    }

    /// `component` limited to what the control allows; a count is whole.
    func callAsFunction(_ component: Double) -> Double {
        let whole = self.whole ? component.rounded() : component
        guard let range else { return whole }
        return whole.clamped(between: range.lowerBound, and: range.upperBound)
    }
}

struct EffectControl: Identifiable, Equatable, Sendable {
    var id = UUID()
    var kind: ControlKind
    var enabled = true
    /// The control's numbers, keyframed or not. Unused by choices.
    var number: AnimatedValue<ComponentValue>
    /// The option picked, for a choice: a raw value of one of its
    /// `choiceOptions`.
    var choice: String?
    /// Whether editing one axis of a scale or a size changes the other in
    /// proportion.
    var linked = true
    /// For a rectangle's Corners: rounded with continuous curvature, the
    /// corner easing into the edge as an app icon's does, instead of a
    /// circular arc meeting it abruptly. Found in the control's menu.
    var squircle = false
    /// For a path: whether it is closed. Not keyframed; its keyframes that say
    /// which their points are say it too, for blending them.
    var closed = false {
        didSet {
            guard closed != oldValue, hasOwnPoints else { return }
            let closed = closed
            number.mapKeyframes { keyframe in
                var value = keyframe.value
                value.points?.closed = closed
                return value
            }
        }
    }
    /// For a Fill or Stroke color (`ControlKind.takesGradient`): how it
    /// paints a gradient, its numbers then the gradient's (`Gradient`);
    /// nil while it paints one color. Not keyframed. See docs/gradients.md.
    var paint: PaintStyle?
    /// For a path in a pattern: what holds some of its points to the layout,
    /// which has the last word on where they are, and the IDs those go by,
    /// one for each point while there are any (`PatternJoin`).
    var joins: [PatternJoin] = []
    var pointIDs: [UUID] = []
    /// For the Position of a pattern's art: what holds the whole of it to
    /// the layout, which has the last word too (`PatternHold`).
    var holds: [PatternHold] = []

    init(id: UUID = UUID(), kind: ControlKind, enabled: Bool = true) {
        self.id = id
        self.kind = kind
        self.enabled = enabled
        linked = kind.linksByDefault
        number = AnimatedValue(ComponentValue(values: kind.defaultValues))
        choice = kind.defaultChoice
    }

    var isAnimated: Bool { number.isAnimated }

    var blendMode: BlendMode {
        get { choice.flatMap(BlendMode.init(rawValue:)) ?? .normal }
        set { choice = newValue.rawValue }
    }

    var matteMode: MatteMode {
        get { choice.flatMap(MatteMode.init(rawValue:)) ?? .alpha }
        set { choice = newValue.rawValue }
    }

    /// True when the control changes nothing: it is off, or it holds its
    /// default throughout.
    var isNoOp: Bool {
        guard enabled else { return true }
        let definition = kind.definition
        guard definition.hasNeutralDefault else { return false }
        if let band = definition.equalizerBand {
            // A cut always cuts; a shelf or bell does nothing at 0 dB,
            // wherever it is.
            guard let gain = band.gainIndex else { return false }
            func flat(_ value: ComponentValue) -> Bool { !value.values.indices.contains(gain) || value.values[gain] == 0 }
            return number.isAnimated ? number.keyframes.allSatisfy { flat($0.value) } : flat(number.value)
        }
        if kind == .mode { return blendMode == .normal }
        if kind == .matteMode { return false }
        let defaults = definition.defaultValue
        if number.isAnimated { return number.keyframes.allSatisfy { $0.value == defaults } }
        return number.value == defaults
    }

    /// Whether it holds what a new control of its kind does: not animated,
    /// at its default value or option, and not a squircle. Whether it is on
    /// doesn't count.
    var isAtDefault: Bool {
        let definition = kind.definition
        return !number.isAnimated && number.value == definition.defaultValue && choice == definition.defaultChoice && !squircle && !closed
            && paint == nil
    }

    /// Whether it holds what `fresh`, a new control of its kind as its
    /// effect would make it (a shape's size fitted to the frame), does.
    func isAtDefault(like fresh: EffectControl) -> Bool {
        !number.isAnimated && number.value == fresh.number.value && choice == fresh.choice && !squircle && closed == fresh.closed
            && paint == fresh.paint
    }

    /// The control's components at `source time`.
    func values(at time: CMTime) -> [Double] {
        number.value(at: time).values
    }

    mutating func reset() {
        reset(to: EffectControl(id: id, kind: kind, enabled: enabled))
    }

    /// Back to what `fresh` holds, keeping its ID and whether it is on.
    mutating func reset(to fresh: EffectControl) {
        number = fresh.number
        choice = fresh.choice
        squircle = fresh.squircle
        closed = fresh.closed
        paint = fresh.paint
        joins = fresh.joins
        pointIDs = fresh.pointIDs
        holds = fresh.holds
    }

    /// Sets one component at `time` (a keyframe when animated). Linked
    /// scale keeps its proportion; limits apply.
    mutating func setComponent(_ index: Int, to newValue: Double, at time: CMTime) {
        guard newValue.isFinite, !kind.isChoice else { return }
        var values = number.value(at: time).values
        assert(
            kind.definition.isCurve || kind.definition.isPath || kind.definition.effectKind.definition.package == nil || values.count == kind.defaultValues.count,
            "\(kind.rawValue) holds \(values.count) numbers, not its package's \(kind.defaultValues.count): it wasn't fitted (Effect.fitToPackage)"
        )
        guard values.indices.contains(index) else { return }
        let old = values[index]
        values[index] = kind.clamped(newValue, index: index)
        if kind.isLinkable, linked, values.count == 2 {
            let other = 1 - index
            values[other] = old != 0 ? values[other] * newValue / old : newValue
        }
        number.set(ComponentValue(values: values), at: time)
    }

    /// The control's keyframe span, nil when not animated.
    var animatedRange: ClosedRange<CMTime>? { number.animatedRange }

    /// Where the control's value changes (`AnimatedValue.changingRanges`).
    var changingRanges: [ClosedRange<CMTime>] { number.changingRanges }
}

/// One effect in a clip's stack.
struct Effect: Identifiable, Equatable, Sendable {
    var id = UUID()
    var kind: EffectKind
    /// What the person renamed it to, or the number that tells it from
    /// others of its kind ("Transform 2"). Nil shows the kind's name.
    var name: String?
    var enabled = true
    /// Transform: whether Position moves the anchor along with the picture.
    var movesAnchor = true
    /// Blending: the effect whose input picture is blended with, or nil for
    /// the backdrop.
    var against: UUID?
    /// For an effect that takes one: the picture dropped on it.
    var input: EffectInput?
    /// For a Keyframing effect: what it writes to and how (nil for every
    /// other kind).
    var keyframing: KeyframingSetup?
    /// For a Text effect: its words and font (nil for every other kind).
    var text: TextContent?
    /// For an SVG effect: the drawing read from its file (nil for every
    /// other kind, and for one whose drawing was never read).
    var vector: VectorArt?
    /// For an Expression: its Python code (nil for every other kind), kept
    /// in the project file so undo, copying and presets carry it.
    var expression: String?
    /// For a Waveform: the sound it draws, as Audio Keys listens (nil for
    /// every other kind).
    var listensTo: AudioKeysSource?
    /// What pasting or applying a preset couldn't bring over, until each is
    /// marked resolved (see docs/effects.md, "Paste changes").
    var pasteChanges: [PasteChange] = []
    var controls: [EffectControl]
    /// For a Subject Mask: the person's clicks on its footage (empty for
    /// every other kind).
    var subjectFixes: [SubjectFix] = []
    /// For a mask, key or matte that is part of a Combined Mask: which, and
    /// how it joins the rest. The stack skips it.
    var part: MaskPart?
    /// For a shape in a group (docs/shape-designer.md, "Groups"): which.
    var shapeGroup: ShapeGroup?
    /// For a Combined Mask in a project made for the viewer alone
    /// (`EditingProject.viewingMask`): its cut, or the matte to judge it
    /// by. Never saved.
    var maskView = SubjectMaskView.result
    /// For an effect whose package isn't installed, of kind `.missing`:
    /// what it was saved as, kept to be written back.
    var missing: MissingEffect?
    /// For a package's effect: what fitting its controls to its package as
    /// it now is couldn't keep (`fitToPackage`).
    var packageChanges = PackageControlChanges()

    init(id: UUID = UUID(), kind: EffectKind, name: String? = nil, controls: [EffectControl]? = nil) {
        self.id = id
        self.kind = kind
        self.name = name
        self.controls = controls ?? kind.controlKinds.map { EffectControl(kind: $0, enabled: $0.startsEnabled) }
        keyframing = kind.isKeyframing ? KeyframingSetup() : nil
        if kind == .audioKeys { keyframing?.audioSource = .mix }
        if kind == .waveform { listensTo = .mix }
        text = kind == .text ? TextContent() : nil
        expression = kind == .expression ? "value" : nil
    }

    var displayName: String { missing?.name ?? name ?? kind.name }

    /// Makes `change` to this effect's control of `kind`, if it has one.
    mutating func changeControl(_ kind: ControlKind, _ change: (inout EffectControl) -> Void) {
        if let index = controls.firstIndex(where: { $0.kind == kind }) { change(&controls[index]) }
    }

    /// An effect whose package isn't installed, or is older than the one it
    /// was saved with, held as it was saved.
    static func missing(_ missing: MissingEffect, id: UUID, enabled: Bool) -> Effect {
        var effect = Effect(id: id, kind: .missing)
        effect.enabled = enabled
        effect.missing = missing
        return effect
    }

    /// The value of a choice control, or nil if the effect lacks it.
    func choice<Option: RawRepresentable>(_ kind: ControlKind, as type: Option.Type = Option.self) -> Option?
    where Option.RawValue == String {
        control(kind).flatMap { $0.choice }.flatMap(Option.init(rawValue:))
    }

    func control(_ kind: ControlKind) -> EffectControl? {
        controls.first { $0.kind == kind }
    }

    func controlIndex(_ id: UUID) -> Int? {
        controls.firstIndex(id: id)
    }

    /// True when nothing in the effect changes the picture, or for a
    /// sound effect the sound.
    var isNoOp: Bool {
        guard enabled, missing == nil else { return true }
        // It wrote its keyframes onto another control, which draws them.
        if kind.isKeyframing { return true }
        // A package's look that needs its pictures does nothing without them
        // (Displace, a map: an input, or the picture before an earlier step).
        let definition = kind.definition
        if let drawsWhen = definition.package?.drawsWhen,
           drawsWhen.number(PictureFlags(hasInput: input != nil, hasAgainst: against != nil)) == 0 {
            return true
        }
        // A look always changes the picture, unless it is mixed in at none.
        if definition.isLook {
            guard let amount = control(.amount), amount.enabled else { return false }
            return !amount.number.isAnimated && amount.number.value.values.first == 0
        }
        if kind == .pathMask {
            // Without a closed path, or at 0%, nothing is cut.
            guard let path = control(.path), path.enabled, FreePath(values: path.number.value.values, closed: path.closed).encloses
                    || path.number.keyframes.contains(where: { FreePath(values: $0.value.values, closed: path.closed).encloses })
            else { return true }
            guard let amount = control(.amount) else { return false }
            return amount.enabled && !amount.number.isAnimated && amount.number.value.values.first == 0
        }
        if kind == .subjectMask || kind == .combinedMask {
            // At 0% nothing is cut. Without a matte made yet, nothing is
            // either, but that is a moment's state, not the effect's.
            guard let amount = control(.amount) else { return false }
            return amount.enabled && !amount.number.isAnimated && amount.number.value.values.first == 0
        }
        if kind == .matte {
            // Without a picture to cut with, or at 0%, nothing changes.
            guard input != nil else { return true }
            guard let amount = control(.amount) else { return false }
            return amount.enabled && !amount.number.isAnimated && amount.number.value.values.first == 0
        }
        if kind == .blending {
            // Without a mode there is nothing to blend, and at 0% the blend
            // isn't applied.
            guard let mode = control(.mode), !mode.isNoOp else { return true }
            guard let amount = control(.amount) else { return false }
            return amount.enabled && !amount.number.isAnimated && amount.number.value.values.first == 0
        }
        return controls.allSatisfy(\.isNoOp)
    }

    /// The controls of the kind it doesn't list now, which were deleted.
    var missingControlKinds: [ControlKind] {
        kind.controlKinds.filter { control($0) == nil }
    }

    /// A new effect of `kind` named for the stack it joins: the first of its
    /// kind keeps the plain name, later ones are numbered.
    static func make(_ kind: EffectKind, among stack: [Effect]) -> Effect {
        var effect = Effect(kind: kind)
        let taken = Set(stack.filter { $0.kind == kind }.map(\.displayName))
        if taken.contains(kind.name) {
            var number = 2
            while taken.contains("\(kind.name) \(number)") { number += 1 }
            effect.name = "\(kind.name) \(number)"
        }
        return effect
    }

    /// Back to a new effect's controls, all at their defaults, keeping its
    /// ID and name, and a Text effect's words and font.
    mutating func reset(in frame: CGSize? = nil) {
        // A missing effect's settings can't be known, so they stay.
        guard missing == nil else { return }
        let setup = keyframing
        let content = text
        let heard = listensTo
        self = Effect(id: id, kind: kind, name: name)
        if let frame { sizeShape(to: frame) }
        keyframing = setup
        text = content
        listensTo = heard
    }

    /// The control of `kind` a new effect of this one's kind starts with,
    /// a shape's sized to `frame` as one added to a timeline is, which is
    /// what Reset goes back to.
    func freshControl(_ kind: ControlKind, in frame: CGSize?) -> EffectControl {
        var fresh = EffectControl(kind: kind, enabled: kind.startsEnabled)
        if let frame, self.kind.controlKinds.contains(kind),
           let values = Effect.shapeValues(of: kind, in: self.kind, sizedTo: frame) {
            fresh.number = AnimatedValue(ComponentValue(values: values))
        }
        return fresh
    }

    /// Deletes a control. Without it the effect does nothing for it.
    mutating func removeControl(_ id: UUID) {
        controls.removeAll { $0.id == id }
    }

    /// Moves a control to `index` among the effect's controls.
    mutating func moveControl(_ id: UUID, toIndex index: Int) {
        guard let from = controlIndex(id) else { return }
        let control = controls.remove(at: from)
        controls.insert(control, clampedAt: index)
    }

    /// Puts back a control that was deleted, at the end.
    mutating func addControl(_ kind: ControlKind) {
        guard self.kind.controlKinds.contains(kind), control(kind) == nil else { return }
        controls.append(EffectControl(kind: kind, enabled: kind.startsEnabled))
    }

    /// A copy with new IDs for the effect and its controls.
    func duplicated(named name: String? = nil) -> Effect {
        var copy = self
        copy.id = UUID()
        for index in copy.controls.indices { copy.controls[index].id = UUID() }
        copy.missing = missing?.withNewControlIDs()
        if let name { copy.name = name }
        return copy
    }

    /// Whether it changes over time by itself, without keyframes: a Hue
    /// Cycle that turns, a palette that cycles. Its clip is drawn afresh
    /// at every frame then.
    var changesOnItsOwn: Bool {
        // A Waveform moves with the sound.
        if kind == .waveform { return enabled }
        // A Text Behavior's pattern moves through the letters.
        if kind == .textBehavior { return enabled && moves(control(.behaviorSpeed)) }
        if kind == .patternRipple { return hasMovingWaves }
        // Otherwise only looks change by themselves, and every look is a
        // package's.
        guard enabled, !isNoOp, let package = kind.definition.package else { return false }
        return package.changesEveryFrame || package.rateControls.contains { moves(control($0)) }
    }

    /// Whether a speed is on and isn't 0 throughout.
    private func moves(_ speed: EffectControl?) -> Bool {
        guard let speed, speed.enabled else { return false }
        return speed.number.isAnimated ? speed.number.keyframes.contains { $0.value.values.first != 0 } : speed.number.value.values.first != 0
    }

    /// The earlier moments of the clip's footage the effect draws from, as
    /// how long before the moment drawn, for the composition to have
    /// frames there: a package look's (see `EffectPackage.momentDelays`).
    /// Taken at the most any keyframe asks.
    func momentDelays(frame: CMTime) -> [CMTime] {
        guard enabled, let package = kind.definition.package else { return [] }
        return package.momentDelays(of: self, frame: frame)
    }

    /// For a look reading the motion (Flow Smear): how many frames ahead
    /// in the footage it measures it to.
    var framesAhead: Int? {
        guard enabled, let package = kind.definition.package else { return nil }
        return package.framesAhead(of: self)
    }

    /// The span of time in which any enabled control, or a Text effect's
    /// styled run, is between keyframes.
    var animatedRanges: [ClosedRange<CMTime>] {
        guard enabled, !kind.isKeyframing else { return [] }
        return controls.compactMap { $0.enabled ? $0.animatedRange : nil } + (text?.animatedRanges ?? [])
    }

    /// The same narrowed to where a control's value changes; a Text
    /// effect's styled runs count throughout their keyframes.
    var changingRanges: [ClosedRange<CMTime>] {
        guard enabled, !kind.isKeyframing else { return [] }
        return controls.flatMap { $0.enabled ? $0.changingRanges : [] } + (text?.animatedRanges ?? [])
    }
}

extension Array where Element == Effect {
    func index(of id: UUID) -> Int? {
        firstIndex { $0.id == id }
    }

    /// The effects above `index`, which a Blending step there may blend
    /// against. Not a Combined Mask's parts, which aren't steps of it.
    func effectsAbove(_ index: Int) -> [Effect] {
        prefix(index).filter { $0.part == nil }
    }

    /// Whether the Blending effect at `index` can read the picture it is
    /// set to blend against: that effect is in the stack above it.
    func againstIsReachable(at index: Int) -> Bool {
        guard let target = self[index].against else { return true }
        return effectsAbove(index).contains { $0.id == target }
    }

    /// The Text Animators and Text Behaviors that animate the Text effect
    /// at `index`: those directly below it. Keyframing effects between don't count, since
    /// they draw nothing and the effects panel doesn't list them: the
    /// Keyframe Designer puts one just above the effect it drives.
    func textAnimators(ofTextAt index: Int) -> [Effect] {
        guard self[index].kind == .text else { return [] }
        return dropFirst(index + 1)
            .prefix { $0.kind.animatesText || $0.kind.isKeyframing }
            .filter(\.kind.animatesText)
    }

    /// Whether the Text Animator or Behavior at `index` has a Text effect to animate
    /// (see `textAnimators(ofTextAt:)`).
    func textAnimatorHasText(at index: Int) -> Bool {
        guard let text = prefix(index).lastIndex(where: { $0.kind == .text }) else { return false }
        return textAnimators(ofTextAt: text).contains { $0.id == self[index].id }
    }
}

// MARK: - Clips

extension TimelineClip {
    /// The list effects of `kind` go in: the picture's stack, or the
    /// sound's.
    static func stack(for kind: EffectKind) -> WritableKeyPath<TimelineClip, [Effect]> {
        kind.isAudio ? \.audioEffects : \.effects
    }

    /// The list holding the effect with ID `id`, if the clip has it.
    func stack(holding id: UUID) -> WritableKeyPath<TimelineClip, [Effect]>? {
        if effects.contains(where: { $0.id == id }) { return \.effects }
        if audioEffects.contains(where: { $0.id == id }) { return \.audioEffects }
        return nil
    }

    /// The list holding the effect with ID `id` and where it is in it, if
    /// the clip has it.
    func location(ofEffect id: UUID) -> (stack: WritableKeyPath<TimelineClip, [Effect]>, index: Int)? {
        if let index = effects.index(of: id) { return (\.effects, index) }
        if let index = audioEffects.index(of: id) { return (\.audioEffects, index) }
        return nil
    }

    /// The effect with ID `id`, in either list.
    func effect(id: UUID) -> Effect? {
        effects.first(id: id) ?? audioEffects.first(id: id)
    }

    /// The span of time in which something in the clip's stack, or its
    /// anchor point, is between keyframes, in the clip's source time.
    var animatedSourceRanges: [ClosedRange<CMTime>] {
        effects.flatMap(\.animatedRanges) + [anchorPoint.animatedRange].compactMap { $0 }
    }
}

// MARK: - Editing

extension EditingProject {
    /// Applies `change` to the clip with ID `clipID` in the timeline,
    /// wherever it sits.
    mutating func editClip(_ clipID: UUID, in timelineID: UUID, _ change: (inout TimelineClip) -> Void) {
        guard let tIndex = timelines.firstIndex(id: timelineID) else { return }
        for lIndex in timelines[tIndex].layers.indices {
            if let cIndex = timelines[tIndex].layers[lIndex].clips.firstIndex(id: clipID) {
                let placement = timelines[tIndex].layers[lIndex].clips[cIndex].patternPlacement
                change(&timelines[tIndex].layers[lIndex].clips[cIndex])
                timelines[tIndex].layers[lIndex].clips[cIndex].keepPatternGroup(placement)
                return
            }
        }
    }

    /// The clip with ID `clipID` in the timeline, and the layer it is on.
    func clipAndLayer(_ clipID: UUID, in timelineID: UUID) -> (clip: TimelineClip, layer: TimelineLayer)? {
        guard let timeline = timeline(id: timelineID) else { return nil }
        for layer in timeline.layers {
            if let clip = layer.clips.first(id: clipID) { return (clip, layer) }
        }
        return nil
    }

    /// Whether the clip has pictures, so it has an effect stack and an
    /// anchor point. Audio-only clips have neither.
    func hasEffectStack(_ clip: TimelineClip) -> Bool {
        playsVideo(clip)
    }
}

extension EditingProject {
    /// What a parameter's graph editor is titled: "Video 1 · Volume" or
    /// "Interview · Transform 2 · Position".
    func parameterTitle(of key: ParameterKey) -> String {
        if key.isBase { return "\(parameterTitle(of: ParameterKey(timelineID: key.timelineID, parameter: key.parameter))) Base" }
        guard let timeline = timeline(id: key.timelineID) else { return key.parameter.name }
        switch key.parameter {
        case .layerVolume(let layerID), .layerPan(let layerID):
            guard let layer = timeline.layer(id: layerID) else { return key.parameter.name }
            return "\(displayName(of: layer, in: timeline)) · \(key.parameter.name)"
        case .patternCell:
            return "\(timeline.name) · Cell · \(key.parameter.name)"
        case .patternRipple(_, let rippleID):
            let ripple = timeline.pattern?.ripples.first(id: rippleID)
            return [timeline.name, ripple?.displayName, key.parameter.name].compactMap { $0 }.joined(separator: " · ")
        case .clipVolume(let clipID), .clipPan(let clipID), .anchorPoint(let clipID), .speed(let clipID):
            return "\(clipName(clipID, in: key.timelineID)) · \(key.parameter.name)"
        case .control(_, let clipID, let effectID, _), .textVariation(_, let clipID, let effectID):
            let effect = clipAndLayer(clipID, in: key.timelineID)?.clip.effect(id: effectID)
            return [clipName(clipID, in: key.timelineID), effect?.displayName, key.parameter.name]
                .compactMap { $0 }.joined(separator: " · ")
        case .textRun(_, let start, let clipID, let effectID):
            let effect = clipAndLayer(clipID, in: key.timelineID)?.clip.effect(id: effectID)
            let letters = effect?.text.flatMap { text in text.runs.first { $0.start == start }.map { text.quotedLetters(of: $0) } }
            return [clipName(clipID, in: key.timelineID), effect?.displayName, letters, key.parameter.name]
                .compactMap { $0 }.joined(separator: " · ")
        }
    }

    /// The name of what a clip plays.
    func clipName(_ clipID: UUID, in timelineID: UUID) -> String {
        guard let clip = clipAndLayer(clipID, in: timelineID)?.clip else { return "Clip" }
        return resolvedInfo(for: clip)?.name ?? "Clip"
    }
}

// MARK: - Editing stacks

extension EditingProject {
    /// Adds a new effect of `kind` to a clip's stack, at `index` or at the
    /// end (a Keyframing effect at the top): a sound effect to its sound's.
    /// Clips with no pictures take no picture effects, and clips with no
    /// sound no sound effects; text and the shapes go only into a graphic
    /// clip (`stack(of:takes:)`). A Keyframing effect writes to the first
    /// control below it that no other one does. Returns the effect's ID.
    @discardableResult
    mutating func addEffect(_ kind: EffectKind, toClip clipID: UUID, in timelineID: UUID, at index: Int? = nil) -> UUID? {
        guard let clip = clipAndLayer(clipID, in: timelineID)?.clip,
              kind.isAudio ? playsAudio(clip) : hasEffectStack(clip),
              stack(of: clip, takes: kind)
        else { return nil }
        let stack = TimelineClip.stack(for: kind)
        var effect = Effect.make(kind, among: clip[keyPath: stack])
        if let frame = timeline(id: timelineID)?.frameSize { effect.sizeShape(to: frame) }
        let count = clip[keyPath: stack].count
        let at = (index ?? (kind.isKeyframing ? 0 : count)).clamped(between: 0, and: count)
        // It finds the lines where they are still whole: before the first
        // key, matte or mask above it.
        if kind == .restoreLines { effect.against = clip.effects.effectsAbove(at).first { $0.kind.cutsPicture }?.id }
        if kind.isKeyframing {
            var placed = clip
            placed[keyPath: stack].insert(effect, at: at)
            // The first that no other Keyframing effect writes to, since two
            // on one control would undo each other.
            let taken = Set(placed.effects.compactMap { $0.keyframing?.target })
            let targets = keyframingTargets(in: placed)
            effect.keyframing?.target = targets.first { !taken.contains($0) } ?? targets.first
        }
        editClip(clipID, in: timelineID) { clip in
            clip[keyPath: stack].insert(effect, at: at)
            clip[keyPath: stack].settleShapeGroups(of: [effect.id])
        }
        if kind.isKeyframing { regenerateKeyframes(ofEffect: effect.id, onClip: clipID, in: timelineID) }
        return effect.id
    }

    /// Applies `change` to one effect of a clip. A Keyframing effect then
    /// makes its keyframes again; one pointed somewhere else leaves what it
    /// wrote on its old target as plain keyframes.
    mutating func editEffect(_ effectID: UUID, ofClip clipID: UUID, in timelineID: UUID, _ change: (inout Effect) -> Void) {
        var changedKeyframing = false
        editClip(clipID, in: timelineID) { clip in
            guard let (stack, index) = clip.location(ofEffect: effectID) else { return }
            // Only a Keyframing effect is compared with how it was. Holding
            // a copy of any other would make the change copy its controls.
            let before = clip[keyPath: stack][index].keyframing == nil ? nil : clip[keyPath: stack][index]
            change(&clip[keyPath: stack][index])
            guard let before else { return }
            let after = clip[keyPath: stack][index]
            if let old = before.keyframing?.target, old != after.keyframing?.target {
                clip.releaseKeyframes(of: effectID, on: old)
            }
            changedKeyframing = after.kind.isKeyframing && after != before
        }
        if changedKeyframing {
            regenerateKeyframes(ofEffect: effectID, onClip: clipID, in: timelineID)
        }
        removeOrphanedKeyframing(onClip: clipID, in: timelineID)
    }

    /// Removes an effect. A Keyframing effect takes what it wrote with it,
    /// putting its target back as it was.
    mutating func removeEffect(_ effectID: UUID, fromClip clipID: UUID, in timelineID: UUID) {
        restoreKeyframingBase(ofEffect: effectID, onClip: clipID, in: timelineID)
        editClip(clipID, in: timelineID) { clip in
            guard let stack = clip.stack(holding: effectID) else { return }
            // A Combined Mask goes with its parts, a region with those in it.
            clip[keyPath: stack].removeAll { $0.id == effectID || $0.part?.mask == effectID || $0.part?.within == effectID }
        }
        removeOrphanedKeyframing(onClip: clipID, in: timelineID)
    }

    /// Takes away the clip's Keyframing effects that drive nothing: those
    /// whose control is gone with its effect, or was removed from it, and
    /// any pasted without one. They aren't shown in the stack, so nothing
    /// would ever point them anywhere else. The keyframes such an effect
    /// wrote went with the control.
    mutating func removeOrphanedKeyframing(onClip clipID: UUID, in timelineID: UUID) {
        guard let clip = clipAndLayer(clipID, in: timelineID)?.clip else { return }
        let orphans = Set(clip.effects.filter { effect in
            guard let setup = effect.keyframing else { return false }
            guard let target = setup.target else { return true }
            return clip.number(of: target) == nil
        }.map(\.id))
        guard !orphans.isEmpty else { return }
        editClip(clipID, in: timelineID) { $0.effects.removeAll { orphans.contains($0.id) } }
    }

    /// Moves an effect to `index` in its stack (0 is the top).
    mutating func moveEffect(_ effectID: UUID, ofClip clipID: UUID, in timelineID: UUID, toIndex index: Int) {
        editClip(clipID, in: timelineID) { clip in
            guard let (stack, from) = clip.location(ofEffect: effectID) else { return }
            let effect = clip[keyPath: stack].remove(at: from)
            clip[keyPath: stack].insert(effect, clampedAt: index)
            clip[keyPath: stack].settleMaskParts()
            clip[keyPath: stack].settleShapeGroups(of: [effectID])
        }
    }

    /// Puts a copy of an effect just below it, named for the stack.
    @discardableResult
    mutating func duplicateEffect(_ effectID: UUID, ofClip clipID: UUID, in timelineID: UUID) -> UUID? {
        var copyID: UUID?
        editClip(clipID, in: timelineID) { clip in
            guard let (stack, index) = clip.location(ofEffect: effectID) else { return }
            let original = clip[keyPath: stack][index]
            var copy = original.duplicated(named: Effect.make(original.kind, among: clip[keyPath: stack]).name)
            // Two effects writing to one control would undo each other.
            copy.keyframing?.target = nil
            // The methods driving its controls come along, driving the
            // copy's, and what they wrote there is marked as theirs.
            var drivers: [Effect] = []
            for driver in clip.effects where driver.kind.isKeyframing {
                guard case .control(let effectID, let controlID)? = driver.keyframing?.target, effectID == original.id,
                      let c = original.controlIndex(controlID)
                else { continue }
                var made = driver.duplicated()
                made.keyframing?.target = .control(effectID: copy.id, controlID: copy.controls[c].id)
                made.keyframing?.base = driver.keyframing?.base
                copy.controls[c].number = AnimatedValue(copy.controls[c].number.value, keyframes: copy.controls[c].number.keyframes.map { keyframe in
                    var marked = keyframe
                    if marked.generatedBy == driver.id { marked.generatedBy = made.id }
                    return marked
                })
                if let writtenPrint = driver.keyframing?.writtenPrint, writtenPrint == Self.fingerprint(of: original.controls[c].number) {
                    made.keyframing?.writtenPrint = Self.fingerprint(of: copy.controls[c].number)
                }
                drivers.append(made)
            }
            clip[keyPath: stack].insert(copy, at: index + 1)
            if !drivers.isEmpty, let at = clip.effects.index(of: copy.id) {
                clip.effects.insert(contentsOf: drivers, at: at)
            }
            copyID = copy.id
        }
        // A Combined Mask's copy has copies of its parts, and a region's of
        // those in it.
        guard let copyID, let clip = clipAndLayer(clipID, in: timelineID)?.clip, let original = clip.effect(id: effectID) else { return copyID }
        let parts: [Effect] = original.kind == .combinedMask ? clip.effects.maskParts(of: effectID)
            : original.part.map { clip.effects.maskParts(of: $0.mask, within: effectID) } ?? []
        // Last first: each copy goes above those made before it.
        for part in parts.reversed() {
            let inside = clip.effects.maskParts(of: part.part?.mask ?? effectID, within: part.id).map(\.id)
            guard let made = duplicateEffect(part.id, ofClip: clipID, in: timelineID) else { continue }
            editClip(clipID, in: timelineID) { clip in
                for index in clip.effects.indices {
                    let within = clip.effects[index].part?.within
                    if clip.effects[index].id == made {
                        if original.kind == .combinedMask { clip.effects[index].part?.mask = copyID } else { clip.effects[index].part?.within = copyID }
                    } else if original.kind == .combinedMask, within == made, !inside.contains(clip.effects[index].id) {
                        clip.effects[index].part?.mask = copyID
                    }
                }
            }
        }
        editClip(clipID, in: timelineID) { $0.effects.settleMaskParts() }
        return copyID
    }
}

// MARK: - Easing at the playhead

extension TimelineClip {
    /// Applies an ease to every keyframe the clip's anchor point, volume,
    /// pan and effect controls have at `time` in the timeline, for the F9 keys.
    /// Returns whether there was one.
    @discardableResult
    mutating func easeKeyframes(atTimelineTime time: CMTime, frame: CMTime, _ preset: KeyframeEase.Preset) -> Bool {
        let source = shownSourceTime(atTimelineTime: time, frame: frame)
        var eased = false
        if anchorPoint.keyframe(at: source) != nil {
            anchorPoint.applyEase(preset, at: source)
            eased = true
        }
        if volume.keyframe(at: source) != nil {
            volume.applyEase(preset, at: source)
            eased = true
        }
        if pan.keyframe(at: source) != nil {
            pan.applyEase(preset, at: source)
            eased = true
        }
        let inSpeed = speedTime(source)
        if self.time.speed.keyframe(at: inSpeed) != nil {
            self.time.speed.applyEase(preset, at: inSpeed)
            eased = true
        }
        for stack in [\TimelineClip.effects, \.audioEffects] {
            for e in self[keyPath: stack].indices {
                for c in self[keyPath: stack][e].controls.indices
                where self[keyPath: stack][e].controls[c].number.isAnimated && self[keyPath: stack][e].controls[c].number.keyframe(at: source) != nil {
                    self[keyPath: stack][e].controls[c].number.applyEase(preset, at: source)
                    eased = true
                }
                if self[keyPath: stack][e].text?.applyEase(preset, at: source) == true { eased = true }
            }
        }
        return eased
    }
}
