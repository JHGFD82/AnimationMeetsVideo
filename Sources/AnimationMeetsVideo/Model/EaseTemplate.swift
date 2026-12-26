import CoreGraphics
import CoreMedia
import Foundation

/// A ready-made way from one keyframe to the next (docs/ease-templates.md):
/// how the value leaves the first and arrives at the second. A
/// `KeyframeEase.Preset` is about one keyframe and whichever sides it has;
/// a template is about the whole stretch between two, so it can say things
/// neither end says alone: quick, slow in the middle, quick again.
///
/// Each is a single bezier, so putting one on adds no keyframes and leaves
/// two ordinary eases, to be shaped further by their handles.
struct EaseTemplate: Identifiable, Equatable, Sendable {
    /// The rows of the browser: the usual curves from the gentlest to the
    /// steepest, each in every `Shape`, then those with a name of their own.
    enum Family: String, CaseIterable, Identifiable, Sendable {
        case sine, quad, cubic, quart, quint, expo, circ, back
        case character

        var id: Self { self }

        var name: String { rawValue.capitalized }
    }

    /// Which end of the stretch is slow. Said in words, since "ease in" is
    /// the start of a move to the web's designers and the end of one in
    /// After Effects and in the rest of this app.
    enum Shape: String, CaseIterable, Identifiable, Sendable {
        case speedUp = "Speed Up"
        case slowDown = "Slow Down"
        case both = "Both"

        var id: Self { self }
    }

    let family: Family
    /// Nil for one of the `character` family.
    let shape: Shape?
    let name: String
    /// What it looks like, in a line.
    let detail: String
    let leaving: KeyframeEase
    let arriving: KeyframeEase

    var id: String { name }

    /// From a cubic bezier's inner points, as CSS and most animation tools
    /// write one: time across and progress up.
    private init(_ family: Family, _ shape: Shape?, _ name: String, _ detail: String, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        self.family = family
        self.shape = shape
        self.name = name
        self.detail = detail
        leaving = .outgoing(handleAt: CGPoint(x: x1, y: y1))
        arriving = .incoming(handleAt: CGPoint(x: x2, y: y2))
    }

    /// How far the value has got when `fraction` of the time has passed: a
    /// keyframe's own math, so a picture of it can't disagree with it.
    func progress(_ fraction: Double) -> Double {
        KeyframeEase.progress(fraction, leaving: leaving, arriving: arriving)
    }

    /// Whether the value stays between the two keyframes', as a clip's
    /// footage has to, which can't run backwards.
    var staysBetween: Bool {
        [KeyframeEase.outgoingHandle(leaving), KeyframeEase.incomingHandle(arriving)].allSatisfy { (-1e-9...1 + 1e-9).contains($0.y) }
    }

    // MARK: The templates

    static let all: [EaseTemplate] = curves + characters

    /// Those that never leave the two keyframes' values.
    static let between: [EaseTemplate] = all.filter(\.staysBetween)

    static func named(_ name: String) -> EaseTemplate? { all.first { $0.name == name } }

    private static func curve(
        _ family: Family, _ shape: Shape, _ detail: String, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double
    ) -> EaseTemplate {
        EaseTemplate(family, shape, "\(family.name), \(shape.rawValue)", detail, x1, y1, x2, y2)
    }

    private static let curves: [EaseTemplate] = [
        curve(.sine, .speedUp, "Barely eased: starts a little slowly", 0.12, 0, 0.39, 0),
        curve(.sine, .slowDown, "Barely eased: ends a little slowly", 0.61, 1, 0.88, 1),
        curve(.sine, .both, "Barely eased at both ends", 0.37, 0, 0.63, 1),
        curve(.quad, .speedUp, "Gathers speed evenly, as something falling", 0.11, 0, 0.5, 0),
        curve(.quad, .slowDown, "Loses speed evenly, as something braking", 0.5, 1, 0.89, 1),
        curve(.quad, .both, "Gathers speed to the middle, then loses it", 0.45, 0, 0.55, 1),
        curve(.cubic, .speedUp, "Starts slowly, and is quick by the end", 0.32, 0, 0.67, 0),
        curve(.cubic, .slowDown, "Starts quickly, and settles", 0.33, 1, 0.68, 1),
        curve(.cubic, .both, "Slow at both ends, quick between", 0.65, 0, 0.35, 1),
        curve(.quart, .speedUp, "Holds back, then goes", 0.5, 0, 0.75, 0),
        curve(.quart, .slowDown, "Nearly there by halfway, then settles", 0.25, 1, 0.5, 1),
        curve(.quart, .both, "A firm push through the middle", 0.76, 0, 0.24, 1),
        curve(.quint, .speedUp, "Holds back for most of it", 0.64, 0, 0.78, 0),
        curve(.quint, .slowDown, "Darts off, then settles for most of it", 0.22, 1, 0.36, 1),
        curve(.quint, .both, "Nearly all of it in the middle", 0.83, 0, 0.17, 1),
        curve(.expo, .speedUp, "Hardly moves, then shoots", 0.7, 0, 0.84, 0),
        curve(.expo, .slowDown, "Shoots off, then hardly moves", 0.16, 1, 0.3, 1),
        curve(.expo, .both, "Still, a whip through the middle, and still", 0.87, 0, 0.13, 1),
        // A handle with no reach has no speed to say, so these two stop a
        // twentieth short of the frame's side.
        curve(.circ, .speedUp, "Slow for long, with a sudden end", 0.55, 0, 0.945, 0.45),
        curve(.circ, .slowDown, "A sudden start, slow for long", 0.055, 0.55, 0.45, 1),
        curve(.circ, .both, "Slow for long at both ends, sudden between", 0.85, 0, 0.15, 1),
        curve(.back, .speedUp, "Draws back first, then goes", 0.36, 0, 0.66, -0.56),
        curve(.back, .slowDown, "Goes a little past, and comes back", 0.34, 1.56, 0.64, 1),
        curve(.back, .both, "Draws back first, goes past, and comes back", 0.68, -0.6, 0.32, 1.6),
    ]

    private static let characters: [EaseTemplate] = [
        EaseTemplate(.character, nil, "Swift", "Gets going at once and lands softly", 0.4, 0, 0.2, 1),
        EaseTemplate(.character, nil, "Glide", "A short push, then a very long settle", 0.2, 0, 0, 1),
        EaseTemplate(.character, nil, "Linger", "Quick, slow in the middle, and quick again", 0.15, 0.6, 0.85, 0.4),
        EaseTemplate(.character, nil, "Nudge", "The least bit past, and back", 0.3, 1.25, 0.5, 1),
        EaseTemplate(.character, nil, "Pop", "Well past, and back", 0.2, 1.9, 0.4, 1),
        EaseTemplate(.character, nil, "Wind Up", "Draws well back, then goes and lands softly", 0.5, -0.8, 0.7, 1),
    ]
}

/// Which stretch a template picked for one keyframe goes on.
enum EaseSide: Hashable, Sendable {
    /// From it to the next one.
    case after
    /// From the one before to it.
    case before

    /// The stretches a template goes on, each named by the place of its
    /// first keyframe among `count`: those between keyframes picked next to
    /// each other, or with none so, this side of each one picked, or its
    /// other side where there is nothing on this one.
    func stretches(picked: [Int], count: Int) -> [Int] {
        let picked = Set(picked.filter { (0..<count).contains($0) })
        guard count > 1 else { return [] }
        let between = picked.filter { picked.contains($0 + 1) }
        guard between.isEmpty else { return between.sorted() }
        return Set(picked.map { index in
            self == .after ? min(index, count - 2) : max(index - 1, 0)
        }).sorted()
    }
}

/// What an ease menu picks: a preset for the keyframes, or a template for
/// the stretches between them.
enum EaseChoice: Equatable, Sendable {
    case preset(KeyframeEase.Preset)
    case template(EaseTemplate, EaseSide)

    /// What the edit is called, for Undo.
    var name: String {
        switch self {
        case .preset(let preset): preset.name
        case .template(let template, _): template.name
        }
    }
}

extension TransitionCurve {
    /// A template as a transition's curve. All of a template's sides have
    /// handles, so none has to be stood in for.
    init(_ template: EaseTemplate) {
        let out = KeyframeEase.outgoingHandle(template.leaving), into = KeyframeEase.incomingHandle(template.arriving)
        self = TransitionCurve(points: [
            Point(time: 0, value: 0, outHandle: CGVector(dx: out.x, dy: out.y)),
            Point(time: 1, value: 1, inHandle: CGVector(dx: into.x - 1, dy: into.y - 1)),
        ]) ?? .linear
    }
}
