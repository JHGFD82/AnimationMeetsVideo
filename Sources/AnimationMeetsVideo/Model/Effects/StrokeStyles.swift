import CoreGraphics
import Foundation

/// Which side of an outline a stroke is drawn on (see
/// docs/graphic-layers.md, "Strokes").
enum StrokeEdge: String, CaseIterable, Identifiable, Sendable {
    /// Straddling the outline, half its width each side.
    case center
    /// Inside the outline, so the shape keeps its size.
    case inside
    /// Outside the outline, so it never covers the shape.
    case outside

    var id: Self { self }

    var name: String {
        switch self {
        case .center: "Center"
        case .inside: "Inside"
        case .outside: "Outside"
        }
    }
}

/// How a stroke turns a corner.
enum StrokeJoin: String, CaseIterable, Identifiable, Sendable {
    case miter, round, bevel

    var id: Self { self }

    var name: String {
        switch self {
        case .miter: "Miter"
        case .round: "Round"
        case .bevel: "Bevel"
        }
    }

    var cgJoin: CGLineJoin {
        switch self {
        case .miter: .miter
        case .round: .round
        case .bevel: .bevel
        }
    }
}

/// How a stroke's dashes end.
enum StrokeCap: String, CaseIterable, Identifiable, Sendable {
    case butt, round, square

    var id: Self { self }

    var name: String {
        switch self {
        case .butt: "Flat"
        case .round: "Round"
        case .square: "Square"
        }
    }

    var cgCap: CGLineCap {
        switch self {
        case .butt: .butt
        case .round: .round
        case .square: .square
        }
    }
}

/// Which of the clips of footage an adjustment clip reaches at a moment
/// its Subject Mask follows, counted from the top: for an adjustment over
/// more than one character's shot.
enum SubjectFollows: String, CaseIterable, Sendable {
    case top, second, third, bottom

    var name: String {
        switch self {
        case .top: "Top Footage"
        case .second: "Second Footage"
        case .third: "Third Footage"
        case .bottom: "Bottom Footage"
        }
    }

    /// Its pick of `reached`, top first; nil when there are too few.
    func pick<Item>(_ reached: [Item]) -> Item? {
        switch self {
        case .top: reached.first
        case .second: reached.count > 1 ? reached[1] : nil
        case .third: reached.count > 2 ? reached[2] : nil
        case .bottom: reached.last
        }
    }
}

/// What a Subject Mask shows: its cut, or the matte it cuts with, to
/// judge it by.
enum SubjectMaskView: String, CaseIterable, Sendable {
    case result, matte, overlay

    var name: String {
        switch self {
        case .result: "Result"
        case .matte: "Matte"
        case .overlay: "Matte Over Picture"
        }
    }
}

/// Whether a Subject Mask's edges snap to the footage's ink outlines.
enum SubjectSnap: String, CaseIterable, Sendable {
    case on, off

    var name: String {
        switch self {
        case .on: "On"
        case .off: "Off"
        }
    }
}

/// Which side of a mask's path a Path Mask keeps.
enum MaskKeep: String, CaseIterable, Sendable {
    case inside, outside

    var name: String {
        switch self {
        case .inside: "Inside"
        case .outside: "Outside"
        }
    }
}
