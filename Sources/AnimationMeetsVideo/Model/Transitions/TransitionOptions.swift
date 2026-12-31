import CoreGraphics
import Foundation

/// Which way a transition moves. For a wipe, the way its edge travels; for
/// a slide or push, the way the pictures travel.
enum TransitionDirection: String, CaseIterable, Identifiable, Sendable {
    case left, right, up, down

    var id: Self { self }

    var name: String {
        switch self {
        case .left: "Left"
        case .right: "Right"
        case .up: "Up"
        case .down: "Down"
        }
    }

    var systemImage: String {
        switch self {
        case .left: "arrow.left"
        case .right: "arrow.right"
        case .up: "arrow.up"
        case .down: "arrow.down"
        }
    }

    var isHorizontal: Bool { self == .left || self == .right }

    /// A unit step in the frame of a timeline, which measures y downward.
    var step: CGVector {
        switch self {
        case .left: CGVector(dx: -1, dy: 0)
        case .right: CGVector(dx: 1, dy: 0)
        case .up: CGVector(dx: 0, dy: -1)
        case .down: CGVector(dx: 0, dy: 1)
        }
    }
}

/// A color a transition draws with, in the timeline's encoded values.
struct TransitionColor: Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    static let black = TransitionColor(red: 0, green: 0, blue: 0)
    static let white = TransitionColor(red: 1, green: 1, blue: 1)

    var clamped: TransitionColor {
        TransitionColor(
            red: red.clamped(between: 0, and: 1), green: green.clamped(between: 0, and: 1), blue: blue.clamped(between: 0, and: 1)
        )
    }
}

/// The shape an iris opens in.
enum IrisShape: String, CaseIterable, Identifiable, Sendable {
    case circle, diamond, box, hexagon, star, heart

    var id: Self { self }

    var name: String {
        switch self {
        case .circle: "Circle"
        case .diamond: "Diamond"
        case .box: "Box"
        case .hexagon: "Hexagon"
        case .star: "Star"
        case .heart: "Heart"
        }
    }
}

/// The order a grid's cells turn over in.
enum GridOrder: String, CaseIterable, Identifiable, Sendable {
    case random, diagonal, center

    var id: Self { self }

    var name: String {
        switch self {
        case .random: "Random"
        case .diagonal: "Diagonal"
        case .center: "Center Out"
        }
    }
}

/// Which way a cross zoom's two pictures travel.
enum ZoomMotion: String, CaseIterable, Identifiable, Sendable {
    /// The picture before rushes toward the camera, and the one after
    /// settles back out of the same rush.
    case inAndOut
    /// The camera goes on forward through the cut: the picture before
    /// grows, and the one after grows into place from small.
    case forward
    /// The camera goes on backward: the picture before shrinks away, and
    /// the one after shrinks into place from large.
    case back

    var id: Self { self }

    var name: String {
        switch self {
        case .inAndOut: "In & Out"
        case .forward: "Forward"
        case .back: "Back"
        }
    }
}

/// What a transition's lines are filled with.
enum TransitionFill: String, CaseIterable, Identifiable, Sendable {
    case color
    /// From its color to its second (`GradientRun`).
    case gradient
    /// The picture the lines aren't over: the one after until the cut, the
    /// one before from then on, both moving.
    case otherPicture
    /// A video of the project, playing (`ClipTransition.fillFootage`).
    case footage

    var id: Self { self }

    var name: String {
        switch self {
        case .color: "Color"
        case .gradient: "Gradient"
        case .otherPicture: "Other Clip"
        case .footage: "Footage"
        }
    }
}

/// Which way a transition's gradient runs.
enum GradientRun: String, CaseIterable, Identifiable, Sendable {
    /// Out from the center, along the lines.
    case outward
    /// Across the frame, at an angle (`TransitionNumber.gradientAngle`).
    case across

    var id: Self { self }

    var name: String {
        switch self {
        case .outward: "Along Lines"
        case .across: "Across Frame"
        }
    }
}

/// A stretch of a video a transition's lines are filled with: which, and
/// from how many seconds into it.
struct FillFootage: Hashable, Sendable {
    var asset: UUID
    var start: Double
}

/// The video a transition draws with: for a matte wipe its map, a frame of
/// a video or generated noise; for lines filled with footage the video,
/// noise standing for none picked.
enum MatteSource: Hashable, Sendable {
    case noise
    case clip(UUID)
}

extension ClipTransition {
    /// The video a matte wipe reads its map from, or lines are filled with;
    /// nil for noise, and for any other kind, which keeps the setting
    /// without using it.
    var matteAsset: UUID? {
        if let fillFootage { return fillFootage.asset }
        guard kind == .matteWipe, case .clip(let id) = options.matte else { return nil }
        return id
    }

    /// The footage its lines are filled with, if that is what fills them.
    var fillFootage: FillFootage? { options.fillFootage(on: kind) }
}

extension TransitionOptions {
    func fillFootage(on kind: TransitionKind) -> FillFootage? {
        guard fill == .footage, kind.settings.contains(.fill), case .clip(let id) = matte else { return nil }
        return FillFootage(asset: id, start: value(.footageStart, on: kind))
    }
}

extension TimelineClip {
    /// The clip's way in and way out, those it has, each with its end.
    var transitions: [(edge: TransitionEdge, transition: ClipTransition)] {
        [(.leading, transitionIn), (.trailing, transitionOut)].compactMap { edge, transition in transition.map { (edge, $0) } }
    }
}

/// One thing about a transition a person can set besides its length and
/// curve. Each kind offers some of them (`TransitionKind.settings`).
enum TransitionSetting: Hashable, Sendable {
    case direction
    case color
    case center
    case shape
    case count
    case order
    case amount
    case matte
    case zoomMotion
    case fringing
    case bulge
    /// What its lines are filled with, and what that takes: a gradient's
    /// second color and way, or a video.
    case fill
}

/// A transition's settings. Every kind has the same fields; each uses only
/// those listed in its `settings`, and only those are saved.
struct TransitionOptions: Equatable, Sendable {
    var direction: TransitionDirection = .right
    var color: TransitionColor = .black
    /// Where it centers, as fractions of the frame from its top left.
    var center = CGPoint(x: 0.5, y: 0.5)
    var shape: IrisShape = .circle
    /// How many strips or columns.
    var count = 8
    var order: GridOrder = .random
    /// How strong it is, from 0 to 1.
    var amount = 0.5
    var matte: MatteSource = .noise
    var zoomMotion: ZoomMotion = .inAndOut
    /// How far the colors part around the center, from 0 to 1.
    var fringing = 0.0
    /// How much the middle swells, as through a lens, from 0 to 1.
    var bulge = 0.0
    var fill: TransitionFill = .color
    /// What a gradient goes to from `color`.
    var secondColor: TransitionColor = .white
    var gradientRun: GradientRun = .outward
    /// The numbers set to something else than their kind's default
    /// (`TransitionNumber`).
    var numbers: [TransitionNumber: Double] = [:]

    static let countRange = 2...32

    /// Clamped to what each field allows.
    var clamped: TransitionOptions {
        var options = self
        options.color = color.clamped
        options.secondColor = secondColor.clamped
        options.center = CGPoint(x: center.x.clamped(between: 0, and: 1), y: center.y.clamped(between: 0, and: 1))
        options.count = count.clamped(between: Self.countRange.lowerBound, and: Self.countRange.upperBound)
        options.amount = amount.clamped(between: 0, and: 1)
        options.fringing = fringing.clamped(between: 0, and: 1)
        options.bulge = bulge.clamped(between: 0, and: 1)
        if !numbers.isEmpty {
            options.numbers = numbers.reduce(into: [:]) { held, entry in held[entry.key] = entry.key.clamped(entry.value) }
        }
        return options
    }
}
