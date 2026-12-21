import CoreImage
import Foundation

/// How a Combined Mask's parts are put together (see docs/mask-designer.md,
/// "Combining"): each part's coverage is an opaque gray picture, white
/// where it covers, and so is what they make.
enum MaskCoverage {
    /// `picture`'s alpha as such a picture.
    static func alpha(of picture: CIImage, over canvas: CGRect) -> CIImage {
        let alpha = CIVector(x: 0, y: 0, z: 0, w: 1)
        return picture.composited(over: CIImage(color: .clear).cropped(to: canvas)).applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": alpha, "inputGVector": alpha, "inputBVector": alpha,
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": alpha,
        ]).cropped(to: canvas)
    }

    /// What `parts` keep together, in order; `coverage` draws one's own
    /// step, nil while it has nothing to say, which leaves it out. Nil when
    /// every part is.
    static func combined(_ parts: [CombinedMaskStep.Part], over canvas: CGRect, of coverage: (ResolvedStep) -> CIImage?) -> CIImage? {
        var kept: CIImage?
        for part in parts {
            guard var own = coverage(part.step) else { continue }
            if !part.inside.isEmpty, let inside = combined(part.inside, over: canvas, of: coverage) { own = least(own, inside) }
            let before = kept ?? CIImage(color: part.mode.startsEmpty ? .black : .white).cropped(to: canvas)
            let after = switch part.mode {
            case .add: greatest(before, own)
            case .subtract: least(before, inverted(own))
            case .intersect: least(before, own)
            case .difference: own.applyingFilter("CIDifferenceBlendMode", parameters: [kCIInputBackgroundImageKey: before])
            }
            kept = (part.amount < 1 ? mixed(before, after, by: part.amount) : after).cropped(to: canvas)
        }
        return kept
    }

    private static func greatest(_ a: CIImage, _ b: CIImage) -> CIImage {
        a.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: b])
    }

    private static func least(_ a: CIImage, _ b: CIImage) -> CIImage {
        a.applyingFilter("CIMinimumCompositing", parameters: [kCIInputBackgroundImageKey: b])
    }

    private static func inverted(_ a: CIImage) -> CIImage {
        a.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: -1, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: -1, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: -1, w: 0), "inputBiasVector": CIVector(x: 1, y: 1, z: 1, w: 0),
        ])
    }

    private static func mixed(_ a: CIImage, _ b: CIImage, by amount: Double) -> CIImage {
        a.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: b, kCIInputTimeKey: amount])
    }
}
