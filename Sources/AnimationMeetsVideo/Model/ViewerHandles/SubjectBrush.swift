import Foundation

/// The brush a Subject Mask's fixes are painted with (docs/subject-mask.md,
/// "The brush"): its size, the width of its stroke in the timeline frame's
/// pixels, which the person keeps between launches.
enum SubjectBrush {
    static let sizes: ClosedRange<Double> = 2...400
    static let defaultSize = 40.0

    /// The size kept, held to `sizes`.
    static var size: Double {
        get { held(UserDefaults.standard.object(forKey: Preferences.subjectBrushSize) as? Double ?? defaultSize) }
        set { UserDefaults.standard.set(held(newValue), forKey: Preferences.subjectBrushSize) }
    }

    /// `size` held to `sizes`, whole pixels.
    static func held(_ size: Double) -> Double {
        guard size.isFinite else { return defaultSize }
        return min(max(size.rounded(), sizes.lowerBound), sizes.upperBound)
    }

    /// The next size up, as ] makes it: a quarter larger, and at least a
    /// pixel, so small brushes still grow.
    static func larger(than size: Double) -> Double {
        held(max(size + 1, size * 1.25))
    }

    /// The next size down, as [ makes it: undoes `larger`.
    static func smaller(than size: Double) -> Double {
        held(min(size - 1, size / 1.25))
    }
}
