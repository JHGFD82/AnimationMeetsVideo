import CoreGraphics
import CoreImage
import CoreMedia
import Foundation

/// Keeps the art's edges that lie on its cell's from being smoothed where
/// it is drawn as a picture first, by going on past them: smoothed, they
/// would let through what is behind between two instances.
struct PatternCarry: @unchecked Sendable {
    /// The cell, in the output pixels of the picture.
    var cell: CGPath
    /// Its corners there.
    var corners: [CGPoint]
    /// How far past, in those pixels.
    var reach: Double
    /// Where the clip's moves put its picture in the end.
    var moves = CGAffineTransform.identity

    /// The carry for a picture whose moves so far are `moved`.
    private func cell(after moved: CGAffineTransform) -> (path: CGPath, corners: [CGPoint])? {
        guard abs(moved.a * moved.d - moved.b * moved.c) > 1e-12 else { return nil }
        let rest = moved.inverted().concatenating(moves)
        guard abs(rest.a * rest.d - rest.b * rest.c) > 1e-12 else { return nil }
        var back = rest.inverted()
        guard let path = cell.copy(using: &back) else { return nil }
        return (path, corners.map { $0.applying(back) })
    }

    func carried(_ paint: ShapeRendering.Paint, after moved: CGAffineTransform) -> ShapeRendering.Paint {
        var place = paint.transform
        guard abs(place.a * place.d - place.b * place.c) > 1e-12, let cell = cell(after: moved),
              let area = paint.area.copy(using: &place)?.normalized(using: .winding)
        else { return paint }
        let inside = area.intersection(cell.path, using: .winding)
        guard !inside.isEmpty else { return paint }
        let past = inside.copy(strokingWithWidth: reach * 2, lineCap: .butt, lineJoin: .miter, miterLimit: 4).subtracting(cell.path, using: .winding)
        var back = place.inverted(), carried = paint
        guard let grown = area.union(past, using: .winding).copy(using: &back) else { return paint }
        carried.area = grown
        return carried
    }

    /// `image`, which `matrix` puts into the output, with the sides that
    /// end on the cell's going on.
    func carried(_ image: CIImage, placedBy matrix: CGAffineTransform) -> CIImage {
        let extent = image.extent, scale = hypot(Double(matrix.a), Double(matrix.b))
        guard !extent.isInfinite, scale > 1e-9, let cell = cell(after: .identity) else { return image }
        let corners = [
            CGPoint(x: extent.minX, y: extent.minY), CGPoint(x: extent.maxX, y: extent.minY),
            CGPoint(x: extent.maxX, y: extent.maxY), CGPoint(x: extent.minX, y: extent.maxY),
        ].map { $0.applying(matrix) }
        let sides = PatternPicture.sidesOnCell(corners, cell.corners)
        guard sides.contains(true) else { return image }
        let more = (reach / scale).rounded(.up)
        let (bottom, right, top, left) = (sides[0] ? more : 0, sides[1] ? more : 0, sides[2] ? more : 0, sides[3] ? more : 0)
        return image.clampedToExtent().cropped(to: CGRect(
            x: extent.minX - left, y: extent.minY - bottom, width: extent.width + left + right, height: extent.height + bottom + top
        ))
    }
}

extension Drawing {
    /// The narrowest a cell is drawn at in full, in pixels of the timeline
    /// at full size: from here down it fades into its period's average.
    static let patternFadesFrom = 8.0
    /// And from here down it is that alone.
    static let patternIsFlatBelow = 4.0

    /// A pattern clip's contents within its bounds, in output pixels, moved
    /// by `matrix` in the pixels of the frame it is in (`frameSize`): drawn
    /// once, at the size and angle it ends up.
    @inline(never)
    func patternPicture(
        _ group: GroupDraw, _ pattern: PatternDraw, at time: CMTime, frame frameSize: CGSize, movedBy matrix: CGAffineTransform
    ) -> CIImage? {
        let toOutput = matrix.concatenating(Self.flip(height: frameSize.height)).concatenating(CGAffineTransform(scaleX: scale.width, y: scale.height))
        let toFrame = pattern.toFrame(frameSize)
        let placement = toFrame.concatenating(toOutput)
        guard abs(placement.a * placement.d - placement.b * placement.c) > 1e-9 else { return nil }
        let bounds = pattern.bounds(in: frameSize)
        let area = bounds.applying(toOutput).intersection(canvasRect(of: frameSize))
        guard !area.isNull, area.width > 1e-3, area.height > 1e-3 else { return nil }
        // The whole pixels it touches; one it only grazes by rounding is
        // left out.
        let region = CGRect(
            x: (area.minX + 1e-4).rounded(.down), y: (area.minY + 1e-4).rounded(.down), width: 0, height: 0
        ).union(CGRect(x: (area.maxX - 1e-4).rounded(.up), y: (area.maxY - 1e-4).rounded(.up), width: 0, height: 0))
        guard region.width >= 1, region.height >= 1 else { return nil }

        let geometry = pattern.geometry
        // By the timeline's own pixels, so it is the same at every quality.
        let narrowest = PatternGeometry.narrowest(geometry.corners.map { $0.applying(toFrame.concatenating(matrix)) })
        var picture: CIImage?
        if narrowest >= Self.patternIsFlatBelow {
            picture = patternLayers(group, pattern, geometry, at: time, on: region, placement: placement)
        }
        if narrowest < Self.patternFadesFrom {
            // Its waves are far larger than its cells, and still show.
            let toPlace = placement.inverted().concatenating(pattern.offset)
                .concatenating(CGAffineTransform(translationX: pattern.rippleCenter.x, y: pattern.rippleCenter.y))
            let flat = patternAverage(group, pattern, geometry, at: time, in: region).flatMap {
                PatternAverage.rippled($0, by: pattern.ripples, over: region, toPlace: toPlace)
            }
            let share = ((Self.patternFadesFrom - narrowest) / (Self.patternFadesFrom - Self.patternIsFlatBelow)).clamped(between: 0, and: 1)
            picture = share == 1 ? flat : flat.flatMap { PatternAverage.fade(picture ?? .empty(), into: $0, by: share, over: region) }
        }
        if pattern.dimsNeighbors, let whole = picture {
            picture = dimmingNeighbors(whole, of: group.children, on: PatternCanvas(group, pattern, geometry, at: time, on: region, placement: placement))
        }
        return picture.map { limited($0, to: bounds, by: toOutput, in: region) }
    }

    /// The pattern's layers over the whole pixels of `region`. Where an
    /// effect reads around its pixels there is room for it around them; and
    /// where the pattern is turned or squeezed too, so that a blur's radius
    /// wouldn't mean the same, it is drawn upright first and turned after,
    /// as a nested timeline with one is.
    private func patternLayers(
        _ group: GroupDraw, _ pattern: PatternDraw, _ geometry: PatternGeometry, at time: CMTime, on region: CGRect, placement: CGAffineTransform
    ) -> CIImage {
        let nothing = { (_: PatternCanvas) in CIImage.empty() }
        func canvas(_ rect: CGRect, _ placement: CGAffineTransform) -> PatternCanvas {
            PatternCanvas(group, pattern, geometry, at: time, on: rect, placement: placement)
        }
        let plain = canvas(region, placement)
        guard readsAround(group.children, at: time) else { return patternLayers(group.children, over: nothing, on: plain) }
        func room(_ size: Double) -> Double {
            patternRoom(group.children, at: time, frame: group.frameSize, scale: size, margin: canvasMargin).rounded(.up)
        }
        if plain.isUpright {
            let more = room(plain.size)
            return patternLayers(group.children, over: nothing, on: canvas(region.insetBy(dx: -more, dy: -more), placement)).cropped(to: region)
        }
        let back = placement.inverted(), needed = region.insetBy(dx: -2, dy: -2).applying(back)
        let longest = Double(max(needed.width, needed.height)) * plain.size
        let detail = plain.size * (longest > 0 ? min(2, max(1, 4096 / longest)) : 1)
        let upright = CGAffineTransform(scaleX: detail, y: -detail), more = room(detail)
        let drawn = patternLayers(
            group.children, over: nothing, on: canvas(needed.applying(upright).insetBy(dx: -more - 2, dy: -more - 2).integral, upright)
        )
        return drawn.transformed(by: upright.inverted().concatenating(placement), highQualityDownsample: false).cropped(to: region)
    }

    /// `picture` kept to `bounds`, whose edges are smoothed where they
    /// aren't the pixels'.
    private func limited(_ picture: CIImage, to bounds: CGRect, by matrix: CGAffineTransform, in region: CGRect) -> CIImage {
        let drawn = bounds.applying(matrix)
        func isWhole(_ value: CGFloat, _ edge: CGFloat, outside: Bool) -> Bool { outside || abs(value - edge) < 1e-4 }
        let isUpright = (abs(matrix.b) < 1e-9 && abs(matrix.c) < 1e-9) || (abs(matrix.a) < 1e-9 && abs(matrix.d) < 1e-9)
        if isUpright, isWhole(drawn.minX, region.minX, outside: drawn.minX < region.minX), isWhole(drawn.maxX, region.maxX, outside: drawn.maxX > region.maxX),
           isWhole(drawn.minY, region.minY, outside: drawn.minY < region.minY), isWhole(drawn.maxY, region.maxY, outside: drawn.maxY > region.maxY) {
            return picture.cropped(to: region)
        }
        let area = CGPath(rect: bounds, transform: nil)
        guard let mask = ShapeRendering.draw([ShapeRendering.Paint(area: area, color: [1, 1, 1, 1], transform: matrix)], within: region) else { return .empty() }
        return picture.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: mask]).cropped(to: region)
    }

    /// The average of one period, everywhere in `region`: the period drawn
    /// by the same rules, squared off into a small picture.
    private func patternAverage(
        _ group: GroupDraw, _ pattern: PatternDraw, _ geometry: PatternGeometry, at time: CMTime, in region: CGRect
    ) -> CIImage? {
        let side = 64.0
        // What ripples do comes after: it isn't the same in every period.
        var pattern = pattern
        pattern.ripples = []
        let (first, second) = geometry.strides(keeping: pattern.coloring)
        let toStrides = CGAffineTransform(a: first.dx, b: first.dy, c: second.dx, d: second.dy, tx: 0, ty: 0).inverted()
        let square = CGRect(x: 0, y: 0, width: side, height: side)
        let picture = patternLayers(group.children, over: { _ in .empty() }, on: PatternCanvas(
            group, pattern, geometry, at: time, on: square, placement: toStrides.concatenating(CGAffineTransform(scaleX: side, y: side)), isFlat: true
        ))
        return PatternAverage.flat(picture, over: square, in: region)
    }

    /// One clip's instances, or a transition's two clips'. `placement` is
    /// to the raster's rows.
    @inline(never)
    func instanced(
        _ clips: [DrawClip], of group: GroupDraw, _ pattern: PatternDraw, _ geometry: PatternGeometry, at time: CMTime, on raster: PatternRaster,
        placement: CGAffineTransform, among share: PatternShare = .all
    ) -> CIImage? {
        let pattern = pattern.holding(clips.first?.layerID)
        let isCut = clips.first.map { pattern.cutLayers.contains($0.layerID) } ?? false
        let layer = clips.first?.layerID, recolors = pattern.recolors(layer)
        let toLocal = CGAffineTransform(translationX: -pattern.center.x, y: -pattern.center.y)
        let margin = patternMargin(group.frameSize, geometry, center: pattern.center)
        let canvas = CGRect(origin: .zero, size: group.frameSize)
            .insetBy(dx: -group.frameSize.width * margin, dy: -group.frameSize.height * margin).applying(toLocal)

        if clips.count == 1, var art = patternArt(of: clips[0], at: time, frame: group.frameSize, then: toLocal),
           // A grade comes before an instance's coloring, so it can't wait for
           // the finished picture.
           !recolors || art.parts.allSatisfy(\.grades.isEmpty),
           // Parts are filled one over another, and would show through each
           // other where an instance is to fade as a whole.
           !pattern.fades || art.parts.count == 1 {
            art.limit(to: canvas)
            var picture: CIImage?
            for part in art.parts {
                guard let paths = PatternPaths(part, in: geometry, isCut: isCut) else { continue }
                let instances = pattern.instances(of: layer, paths.box, on: raster, by: placement)
                // Moved, even cut instances may overlap, and are laid one over
                // another.
                guard let filled = PatternFill.image(
                    paths, of: part, for: share.of(instances.placed), colorings: instances.colorings, added: isCut && !pattern.moves,
                    resting: pattern.onlySwells ? paths.wholeCell(of: geometry) : nil, on: raster
                ) else { continue }
                let graded = Self.graded(filled, by: part.grades, in: clips[0].stack.colorSpace, over: raster.rect)
                picture = picture.map { graded.composited(over: $0) } ?? graded
            }
            return picture
        }
        guard var picture = (clips.count == 1 ? patternFootage(of: clips[0], at: time, then: toLocal) : nil)
            ?? patternRaster(of: clips, in: group, geometry, at: time, margin: margin, isCut: isCut, center: pattern.center, placement: placement, sizes: pattern.sizes)
        else { return nil }
        let box = isCut ? geometry.cellBox : picture.box.insetBy(dx: -1, dy: -1)
        guard isCut || picture.box.intersects(canvas) else { return nil }
        if recolors, !picture.grades.isEmpty {
            picture.image = Self.graded(picture.image, by: picture.grades, in: clips[0].stack.colorSpace, over: picture.image.extent)
            picture.grades = []
        }
        let instances = pattern.instances(of: layer, box, on: raster, by: placement)
        guard let drawn = PatternPictures.image(picture, of: geometry, for: share.of(instances.placed), colorings: instances.colorings, isCut: isCut, overlaps: pattern.moves, on: raster) else { return nil }
        return Self.graded(drawn, by: picture.grades, in: clips[0].stack.colorSpace, over: raster.rect)
    }

    private static func graded(_ picture: CIImage, by grades: [[ColorOp]], in space: ProjectColorSpace, over region: CGRect) -> CIImage {
        grades.reduce(picture) { ColorProcessor.grade($0, $1, in: space, over: region) ?? $0 }
    }

    /// How far past the pattern's frame its art is kept: the usual margin,
    /// or more where the cell with that margin reaches past it.
    func patternMargin(_ frame: CGSize, _ geometry: PatternGeometry, center: CGPoint) -> Double {
        guard frame.width > 0, frame.height > 0 else { return canvasMargin }
        let cell = geometry.cellBox.offsetBy(dx: center.x, dy: center.y)
        let kept = cell.insetBy(dx: -cell.width * canvasMargin, dy: -cell.height * canvasMargin)
        return max(
            canvasMargin, Double(max(-kept.minX, kept.maxX - frame.width) / frame.width), Double(max(-kept.minY, kept.maxY - frame.height) / frame.height)
        )
    }

    /// A shape clip's art as paths, where nothing it does takes pixels.
    func patternArt(of clip: DrawClip, at time: CMTime, frame: CGSize, then move: CGAffineTransform) -> PatternArt? {
        guard case .graphic = clip.content, clip.stack.shutter.motionBlur == nil else { return nil }
        let resolved = clip.stack.resolve(atRoot: time)
        guard let steps = Self.withTransition(resolved) else { return nil }
        return PatternArt(steps, frame: frame, then: move, sounds: clip.stack.sounds)
    }

    /// The stack's steps with its transition's fade or slide as one more;
    /// nil for a transition that cuts the picture.
    static func withTransition(_ resolved: ResolvedClip) -> [ResolvedStep]? {
        guard let transition = resolved.transition else { return resolved.steps }
        guard transition.visibleRect == nil, transition.lumaReveal == nil else { return nil }
        return resolved.steps + [.place(matrix: transition.transform, opacity: transition.opacity)]
    }

    /// Footage or a still that is only moved, faded and graded, read from
    /// its own pixels; nil for one that has to be drawn first.
    private func patternFootage(of clip: DrawClip, at time: CMTime, then move: CGAffineTransform) -> PatternPicture? {
        guard case .media(let media) = clip.content, clip.stack.shutter.motionBlur == nil, media.trails.isEmpty,
              let steps = Self.withTransition(clip.stack.resolve(atRoot: time))
        else { return nil }
        var place = media.base, opacity = 1.0, grades: [[ColorOp]] = []
        for step in steps {
            switch step {
            case .place(let matrix, let factor):
                place = place.concatenating(matrix)
                opacity *= factor
            case .color(let ops): grades.append(ops)
            case .mark: continue
            default: return nil
            }
        }
        guard opacity > 0, let image = sourcePicture(of: media, clip: clip, at: time, trail: nil), !image.extent.isInfinite else { return nil }
        return PatternPicture(image: image, place: place.concatenating(move), opacity: opacity, grades: grades)
    }

    /// How large a picture of the pattern's frame is drawn, to one of the
    /// frame's pixels, for instances `size` times theirs.
    func patternDetail(_ frame: CGSize, margin: Double, size: Double) -> Double {
        let longest = Double(max(frame.width, frame.height)) * (1 + 2 * margin)
        return min(size * 2, max(size, 4096 / longest), 8192 / longest)
    }

    /// Anything else, drawn as one instance's picture in the pattern's own
    /// frame, at twice the size of an instance where that isn't too large,
    /// since it is sampled once more. `sizes` is how small and large ripples
    /// may make an instance.
    @inline(never)
    private func patternRaster(
        of clips: [DrawClip], in group: GroupDraw, _ geometry: PatternGeometry, at time: CMTime, margin: Double, isCut: Bool, center: CGPoint,
        placement: CGAffineTransform, sizes: ClosedRange<Double>
    ) -> PatternPicture? {
        let frame = group.frameSize
        let size = max(hypot(Double(placement.a), Double(placement.b)), hypot(Double(placement.c), Double(placement.d)))
        let detail = patternDetail(frame, margin: margin, size: size * sizes.upperBound)
        guard detail > 1e-6 else { return nil }
        var drawing = at(time)
        drawing.scale = CGSize(width: detail, height: detail)
        drawing.canvasMargin = margin
        let toPicture = CGAffineTransform(translationX: center.x, y: center.y)
            .concatenating(Self.flip(height: frame.height)).concatenating(CGAffineTransform(scaleX: detail, y: detail))
        var move = toPicture
        // Two and a half of the output's pixels, which is as far past as a
        // smaller size of it is read.
        let reach = max(2, 2.5 * detail / (size * max(sizes.lowerBound, 0.1)))
        if let cell = geometry.cellPath.copy(using: &move) {
            drawing.carry = PatternCarry(cell: cell, corners: geometry.corners.map { $0.applying(toPicture) }, reach: isCut ? 4 * reach : reach)
        }
        let drawn = drawing.draw(clips, frame: frame, over: .empty(), outer: .identity)
        let canvas = drawing.canvasRect(of: frame)
        let wanted = isCut ? geometry.cellBox.applying(toPicture).insetBy(dx: -4 * reach, dy: -4 * reach).intersection(canvas) : canvas
        let part = drawn.extent.insetBy(dx: -1, dy: -1).intersection(wanted).integral
        guard !part.isNull, part.width >= 1, part.height >= 1 else { return nil }
        let picture = drawn.composited(over: CIImage(color: .clear).cropped(to: part)).cropped(to: part)
        let toRows = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -part.minX, ty: part.maxY)
        return PatternPicture(image: picture, place: toPicture.concatenating(toRows).inverted(), carries: false)
    }
}
