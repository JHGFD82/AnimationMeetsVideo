import CoreGraphics
import CoreImage
import CoreMedia
import Foundation

/// The outline of one clip's art in a pattern, in the pixels of the
/// pattern's frame, from its top left: what the cell is fitted to and a
/// tile is made of (docs/pattern-designer.md, "Sizing the cell to the art").
struct ArtOutline: @unchecked Sendable {
    /// Nil for a masked layer's, whose clips are cut together.
    var clipID: UUID?
    var layerID: UUID
    var path: CGPath
    /// Whether its edge is more than smoothed: feathered or blurred, so that
    /// what is behind shows through it.
    var isSoft = false
    /// Whether a Join holds some of it to the layout's lines, which a cell
    /// sized to it would move under it.
    var isJoined = false

    /// The corners of the art a cell is sized to: that of the layers that
    /// overhang it, or where all stop at it, of those. Joined art is left
    /// out.
    static func sizing(_ art: [ArtOutline], cutLayers: Set<UUID>) -> [CGPoint] {
        let art = art.filter { !$0.isJoined }
        let overhanging = art.filter { !cutLayers.contains($0.layerID) }
        return (overhanging.isEmpty ? art : overhanging).flatMap { $0.path.corners() }
    }
}

extension Drawing {
    /// The outlines of `clips`, a pattern's, at the drawing's time: of paths
    /// for shapes, text and pictures without transparency, and for the rest
    /// from where alpha is a half or more.
    @inline(never)
    func artOutlines(_ clips: [DrawClip], frame: CGSize) -> [ArtOutline] {
        followingArt(clips, frame: frame).flatMap { clip -> [ArtOutline] in
            // What an adjustment does to colors is no matter here.
            if case .adjustment(let adjustment) = clip.content { return artOutlines(adjustment.reached, frame: frame) }
            var layer = clip.layerID, clipID = clip.stack.clipID
            if case .masked(let masked) = clip.content { (layer, clipID) = (masked.clips.first?.layerID ?? layer, nil) }
            if let path = pathOutline(of: clip, frame: frame) {
                return path.isEmpty ? [] : [ArtOutline(clipID: clipID, layerID: layer, path: path, isJoined: clip.hasJoins)]
            }
            guard let (path, isSoft) = pictureOutline(of: clip, frame: frame), !path.isEmpty else { return [] }
            return [ArtOutline(clipID: clipID, layerID: layer, path: path, isSoft: isSoft, isJoined: clip.hasJoins)]
        }
    }

    /// The cell of a pattern that follows its art, at `time`.
    @inline(never)
    func followedCell(_ pattern: ResolvedPattern, _ group: GroupDraw, at time: CMTime) -> PatternCell {
        // What is joined follows the cell, and not the other way round.
        let art = group.children.filter { !$0.hasJoins }
        return pattern.followed(at(time).artOutlines(art, frame: group.frameSize), cutLayers: group.pattern?.still.cutLayers ?? [])
    }

    /// `clips`, those of one timeline, with the Joins of a pattern that
    /// follows its art held to the cell of this frame.
    @inline(never)
    func followingArt(_ clips: [DrawClip], frame: CGSize) -> [DrawClip] {
        guard let stack = clips.lazy.flatMap(\.ownClips).first(where: { $0.stack.hasJoins && $0.stack.lattice?.followsArt == true })?.stack,
              let lattice = stack.lattice, lattice.followed == nil
        else { return clips }
        let pattern = lattice.pattern(at: stack.localTime(atRoot: time))
        let cell = pattern.followed(artOutlines(clips.filter { !$0.hasJoins }, frame: frame), cutLayers: lattice.cutLayers)
        return clips.map { $0.joined(to: cell) }
    }

    /// The outline of art that is known without drawing it; nil for any
    /// other. An empty one for art that doesn't show.
    private func pathOutline(of clip: DrawClip, frame: CGSize) -> CGPath? {
        var clip = clip
        clip.stack.shutter = ClipShutter()
        switch clip.content {
        case .graphic:
            guard let art = patternArt(of: clip, at: time, frame: frame, then: .identity) else { return nil }
            return art.parts.flatMap(\.paints).reduce(CGMutablePath() as CGPath) { $0.isEmpty ? $1.area : $0.union($1.area, using: .winding) }
        case .media(let media):
            guard let size = media.opaqueSize, media.still == nil else { return nil }
            let resolved = clip.stack.resolve(atRoot: time)
            guard let steps = Self.withTransition(resolved) else { return nil }
            var place = media.base
            var area: CGPath = CGPath(rect: CGRect(origin: .zero, size: size), transform: &place)
            for step in steps {
                switch step {
                case .place(var matrix, let opacity):
                    guard opacity > 0, let moved = area.copy(using: &matrix) else { return CGMutablePath() }
                    area = moved
                case .pathMask(let mask) where mask.amount == 1:
                    area = mask.keepsOutside ? area.subtracting(mask.area, using: .winding) : area.intersection(mask.area, using: .winding)
                case .color, .mark: continue
                default: return nil
                }
            }
            return area
        case .group, .masked, .adjustment:
            return nil
        }
    }

    /// The longest side of the picture an outline is found in.
    private static let outlineSide = 1536.0
    /// How far past the frame art is looked for, in frames.
    private static let outlineMargin = 1.0

    /// The outline of anything else, from its picture. The picture is no
    /// larger than it needs to be to put an edge within a tenth of a pixel or
    /// so: between two pixels the edge is where alpha would be a half.
    private func pictureOutline(of clip: DrawClip, frame: CGSize) -> (path: CGPath, isSoft: Bool)? {
        var clip = clip
        clip.stack.shutter = ClipShutter()
        func drawn(_ detail: Double) -> CIImage {
            var drawing = self
            drawing.scale = CGSize(width: detail, height: detail)
            drawing.canvasMargin = Self.outlineMargin
            drawing.carry = nil
            let picture = drawing.draw([clip], frame: frame, over: .empty(), outer: .identity)
            return picture.cropped(to: drawing.canvasRect(of: frame))
        }
        let extent = drawn(1).extent
        guard !extent.isNull, !extent.isInfinite, extent.width > 0, extent.height > 0 else { return nil }
        let detail = min(1, Self.outlineSide / Double(max(extent.width, extent.height)))
        let picture = drawn(detail), part = picture.extent.integral
        let width = Int(part.width), height = Int(part.height)
        guard width > 0, height > 0, width <= 4096, height <= 4096 else { return nil }
        var pixels = [UInt8](repeating: 0, count: 4 * width * height)
        let path = CGMutablePath()
        var length = 0.0, faint = 0
        pixels.withUnsafeMutableBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            Self.outlineContext.render(picture, toBitmap: base, rowBytes: 4 * width, bounds: part, format: .RGBA8, colorSpace: nil)
            let alpha = UnsafeBufferPointer(rebasing: UnsafeBufferPointer(bytes.bindMemory(to: UInt8.self))[3...])
            for ring in AlphaOutline.rings(alpha, step: 4, width: width, height: height) {
                path.addLines(between: ring)
                path.closeSubpath()
                length += ring.indices.reduce(0) { $0 + Double((ring[($1 + 1) % ring.count] - ring[$1]).length) }
            }
            for index in 0..<width * height where alpha[4 * index] > 25 && alpha[4 * index] < 230 { faint += 1 }
        }
        // From rows down from the picture's top to the frame's.
        var toFrame = CGAffineTransform(translationX: part.minX, y: Double(frame.height) * detail - part.maxY)
            .concatenating(CGAffineTransform(scaleX: 1 / detail, y: 1 / detail))
        return path.copy(using: &toFrame).map { ($0.normalized(using: .winding), Double(faint) > 3 * length) }
    }

    private static let outlineContext: CIContext = {
        let options: [CIContextOption: Any] = [.cacheIntermediates: false, .workingColorSpace: NSNull(), .outputColorSpace: NSNull()]
        return MetalDevice.shared.map { CIContext(mtlDevice: $0, options: options) } ?? CIContext(options: options)
    }()
}
