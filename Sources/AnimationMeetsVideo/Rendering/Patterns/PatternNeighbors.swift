import CoreGraphics
import CoreImage
import CoreMedia
import Foundation

// Art with Neighbors (docs/pattern-designer.md, "The designer"): the pattern
// as it is, with each pixel dimmed by the share of it that isn't the home
// instance's. The picture's own alpha is left alone, so dimming can't open a
// seam. The shares are found by drawing the layers again in their order,
// white where the home instance is and black where the others are; what
// changes only their colors, or spreads past them, is left out.

/// Which of the instances of a clip are drawn.
enum PatternShare {
    case all
    case home
    /// Those under the home instance, and those over it.
    case before, after

    func of(_ instances: [PlacedInstance]) -> [PlacedInstance] {
        if case .all = self { return instances }
        guard let home = instances.firstIndex(where: \.isHome) else {
            // Out of sight, all of them are the others.
            if case .after = self { return instances }
            return []
        }
        return switch self {
        case .all: instances
        case .home: [instances[home]]
        case .before: Array(instances[..<home])
        case .after: Array(instances[(home + 1)...])
        }
    }
}

extension Drawing {
    /// How bright the instances around the home one are.
    static let neighborsShow = 0.35

    @inline(never)
    func dimmingNeighbors(_ picture: CIImage, of clips: [DrawClip], on canvas: PatternCanvas) -> CIImage {
        let rect = canvas.raster.rect
        let shares = neighborShares(clips, on: canvas).composited(over: CIImage(color: .clear).cropped(to: rect))
        let shown = CGFloat(Self.neighborsShow)
        // Of what is there, whatever its alpha.
        let light = shares.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 1 - shown, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 1 - shown, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 1 - shown, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: shown, y: shown, z: shown, w: 1),
        ])
        return picture.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: light]).cropped(to: rect)
    }

    /// The layers, top first, in white for the home instance and black for
    /// the others.
    private func neighborShares(_ clips: [DrawClip], on canvas: PatternCanvas) -> CIImage {
        clips.reversed().reduce(CIImage.empty()) { below, clip in
            switch clip.content {
            case .adjustment(let adjustment): neighborShares(adjustment.reached, on: canvas).composited(over: below)
            case .masked(let masked): neighborShares(masked, over: below, on: canvas)
            case .media, .graphic, .group: neighborShares(clip, on: canvas).map { $0.composited(over: below) } ?? below
            }
        }
    }

    @inline(never)
    private func neighborShares(_ masked: MaskedDraw, over below: CIImage, on canvas: PatternCanvas) -> CIImage {
        let rect = canvas.raster.rect, clear = CIImage(color: .clear).cropped(to: rect)
        let under = neighborShares(masked.under, on: canvas).composited(over: below).composited(over: clear)
        let mask = patternLayers(masked.mask, over: { _ in .empty() }, on: canvas)
        return neighborShares(masked.clips, on: canvas).composited(over: under).applyingFilter("CIBlendWithAlphaMask", parameters: [
            kCIInputBackgroundImageKey: under, kCIInputMaskImageKey: coverage(of: mask, mode: masked.mode, amount: 1, over: rect),
        ]).cropped(to: rect)
    }

    @inline(never)
    private func neighborShares(_ whole: DrawClip, on canvas: PatternCanvas) -> CIImage? {
        // Its art, before what works on the instances together.
        let resolved = whole.stack.resolve(atRoot: canvas.time)
        let clip = resolved.steps.instancingStep.map { whole.partial(0..<$0, then: resolved.transition?.transform ?? .identity) } ?? whole
        let rect = canvas.raster.rect
        if canvas.pattern.cutLayers.contains(clip.layerID) {
            guard let all = patternInstances([clip], on: canvas) else { return nil }
            let toOutput = canvas.placement
            let cell = ShapeRendering.draw([ShapeRendering.Paint(area: canvas.geometry.cellPath, color: [1, 1, 1, 1], transform: toOutput)], within: rect)
            return Self.flattened(all, to: 1).applyingFilter("CIBlendWithAlphaMask", parameters: [
                kCIInputBackgroundImageKey: Self.flattened(all, to: 0), kCIInputMaskImageKey: cell ?? .empty(),
            ]).cropped(to: rect)
        }
        let parts: [CIImage] = [(PatternShare.after, 0.0), (.home, 1), (.before, 0)].compactMap { share, light in
            patternInstances([clip], on: canvas, among: share).map { Self.flattened($0, to: light) }
        }
        guard let top = parts.first else { return nil }
        return parts.dropFirst().reduce(top) { $0.composited(over: $1) }
    }

    /// `picture` in one gray, with the alpha it has.
    private static func flattened(_ picture: CIImage, to light: Double) -> CIImage {
        let none = CIVector(x: 0, y: 0, z: 0, w: 0), light = CGFloat(light)
        return picture.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": none, "inputGVector": none, "inputBVector": none, "inputBiasVector": CIVector(x: light, y: light, z: light, w: 0),
        ])
    }
}
