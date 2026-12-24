import CoreGraphics
import CoreImage
import CoreMedia
import Foundation

// Effects inside a pattern (docs/pattern-designer.md, "Effects inside a
// pattern"). A layer is instanced just before the first effect of its stack
// that reads more than its own pixel's art; from there on its effects work
// on the instanced picture, so what they read past a cell's edge is the
// neighbor as it is.

/// What a pattern's layers are drawn on: whole pixels, and where the
/// pattern is on them.
final class PatternCanvas {
    let group: GroupDraw
    let pattern: PatternDraw
    let geometry: PatternGeometry
    let time: CMTime
    let raster: PatternRaster
    /// From the pattern's pixels, measured from the Center, to Core Image's
    /// space.
    let placement: CGAffineTransform
    /// How many of its pixels one of the pattern's is.
    let size: Double
    /// Set where it lies as the pattern's own frame does, at `size`: what
    /// has a place in the frame can be drawn on it for the home instance.
    let home: PatternHome?
    /// For the average of a period, which reading around a pixel leaves as
    /// it is: such effects are left out.
    let isFlat: Bool
    /// The pictures of layers that mask several.
    var masks: [UUID: CIImage] = [:]

    init(
        _ group: GroupDraw, _ pattern: PatternDraw, _ geometry: PatternGeometry, at time: CMTime, on rect: CGRect, placement: CGAffineTransform,
        home: PatternHome? = nil, isFlat: Bool = false
    ) {
        self.group = group
        self.pattern = pattern
        self.geometry = geometry
        self.time = time
        raster = PatternRaster(rect: rect)
        self.placement = placement
        size = abs(Double(placement.a * placement.d - placement.b * placement.c)).squareRoot()
        self.home = home
        self.isFlat = isFlat
    }

    /// Whether the pattern is only moved and scaled on it, so that a blur's
    /// radius and a direction mean on it what they do in the pattern.
    var isUpright: Bool { Self.isUpright(placement) }

    static func isUpright(_ placement: CGAffineTransform) -> Bool {
        let near = 1e-6 * max(abs(placement.a), 1e-12)
        return placement.a > 0 && abs(placement.b) <= near && abs(placement.c) <= near && abs(placement.a + placement.d) <= near
    }
}

/// How a canvas lies on the pattern's own frame.
struct PatternHome {
    /// Its pixels to one of the frame's.
    var detail: Double
    /// How far past the frame pictures are kept, in parts of it.
    var margin: Double
}

/// Part of a clip's stack, for the steps of a pattern's art drawn apart
/// from the rest.
struct PartialStack: Sendable {
    var steps: Range<Int>
    /// A transition's move, after them.
    var move = CGAffineTransform.identity
}

/// The steps a clip is drawn with from where its layer is instanced.
private struct PatternStack {
    var clip: DrawClip
    var steps: [ResolvedStep]
    /// The first step that works on the instanced picture.
    var line: Int
    /// The instances before it, on a canvas.
    var base: (PatternCanvas) -> CIImage?
    /// The clip's art up to a step, drawn once; nil for an adjustment,
    /// which has none.
    var art: ((Int) -> DrawClip)?
    var isCut: Bool
    /// What is under the clip, on a canvas.
    var below: (PatternCanvas) -> CIImage
}

extension ResolvedStep {
    /// Whether it makes a pattern's layer be instanced before it: it reads
    /// around a pixel, or what is below. Those that draw from other moments
    /// work on each instance's own art.
    var readsPastItsPixel: Bool {
        switch self {
        case .look(let look): look.kind.worksOnInstances
        case .blend(_, _, let against): against == nil
        default: false
        }
    }

    /// Whether it has a place in the clip's frame, a center say, which every
    /// instance then has as its own.
    fileprivate func isPlaced(in clip: DrawClip) -> Bool {
        switch self {
        case .pathMask, .subjectMask, .combinedMask, .matte: true
        case .look(let look): look.kind.definition.package?.isPlacedInFrame == true || clip.inputs[look.effectID] != nil
        default: false
        }
    }

    fileprivate var drawsShape: Bool {
        switch self {
        case .shape, .waveform: true
        default: false
        }
    }
}

extension Array where Element == ResolvedStep {
    /// Where a pattern's layer with these steps is instanced: before this
    /// one; nil for after them all.
    var instancingStep: Int? {
        let after = lastIndex { if case .look(let look) = $0 { look.kind.readsOtherMoments } else { false } } ?? -1
        return indices.first { $0 > after && self[$0].readsPastItsPixel }
    }
}

extension Drawing {
    // MARK: Layers

    /// `clips`, a pattern's layers' (top first), over `below`.
    @inline(never)
    func patternLayers(_ clips: [DrawClip], over below: @escaping (PatternCanvas) -> CIImage, on canvas: PatternCanvas) -> CIImage {
        var picture = below(canvas)
        var index = clips.count - 1
        while index >= 0 {
            let clip = clips[index], under = index + 1
            // A transition drawn from two pictures takes the layer's others.
            var together = [clip]
            if clip.stack.transitionFrame(atRoot: canvas.time) != nil
                || (index > 0 && clips[index - 1].isInTwoPictureTransition(with: clip, atRoot: canvas.time)) {
                while index > 0, clips[index - 1].layerID == clip.layerID {
                    index -= 1
                    together.insert(clips[index], at: 0)
                }
            }
            index -= 1
            let current = picture
            picture = patternLayer(together, over: { other in
                other === canvas ? current : self.patternLayers(Array(clips[under...]), over: below, on: other)
            }, on: canvas)
        }
        return picture
    }

    @inline(never)
    private func patternLayer(_ clips: [DrawClip], over below: @escaping (PatternCanvas) -> CIImage, on canvas: PatternCanvas) -> CIImage {
        if clips.count == 1 {
            switch clips[0].content {
            case .adjustment(let adjustment): return patternAdjustment(clips[0], adjustment, over: below, on: canvas)
            case .masked(let masked): return patternMasked(masked, over: below, on: canvas)
            case .media, .graphic, .group:
                if let drawn = patternStacked(clips[0], over: below, on: canvas) { return drawn }
            }
        }
        return patternInstances(clips, on: canvas).map { $0.composited(over: below(canvas)) } ?? below(canvas)
    }

    func patternInstances(_ clips: [DrawClip], on canvas: PatternCanvas, among share: PatternShare = .all) -> CIImage? {
        instanced(
            clips, of: canvas.group, canvas.pattern, canvas.geometry, at: canvas.time, on: canvas.raster,
            placement: canvas.placement.concatenating(canvas.raster.fromImage), among: share
        )
    }

    /// A clip whose effects reach past its own pixels; nil for one that is
    /// instanced after its whole stack.
    @inline(never)
    private func patternStacked(_ clip: DrawClip, over below: @escaping (PatternCanvas) -> CIImage, on canvas: PatternCanvas) -> CIImage? {
        let resolved = clip.stack.resolve(atRoot: canvas.time), transition = resolved.transition
        guard let line = resolved.steps.instancingStep, transition?.visibleRect == nil, transition?.lumaReveal == nil else { return nil }
        let move = transition?.transform ?? .identity
        let art = { (count: Int) in clip.partial(0..<count, then: move) }
        let stack = PatternStack(
            clip: clip, steps: resolved.steps, line: line, base: { self.patternInstances([art(line)], on: $0) }, art: art,
            isCut: canvas.pattern.cutLayers.contains(clip.layerID), below: below
        )
        guard let drawn = patternPicture(of: stack, upTo: stack.steps.count, on: canvas) else { return below(canvas) }
        return Self.faded(drawn, by: transition?.opacity ?? 1).composited(over: below(canvas))
    }

    /// An adjustment clip: the instanced layers it reaches with its stack
    /// run on them, as `drawAdjustment` does.
    @inline(never)
    private func patternAdjustment(
        _ clip: DrawClip, _ adjustment: AdjustmentDraw, over below: @escaping (PatternCanvas) -> CIImage, on canvas: PatternCanvas
    ) -> CIImage {
        let resolved = clip.stack.resolve(atRoot: canvas.time)
        let output = below(canvas), with = patternLayers(adjustment.reached, over: below, on: canvas)
        let stack = PatternStack(
            clip: clip, steps: resolved.steps, line: 0, base: { other in
                other === canvas ? with : self.patternLayers(adjustment.reached, over: below, on: other)
            }, art: nil, isCut: true, below: { other in
                other === canvas ? with : self.patternLayers(adjustment.reached, over: below, on: other)
            }
        )
        guard !resolved.steps.isEmpty || resolved.transition != nil,
              let adjusted = patternPicture(of: stack, upTo: resolved.steps.count, on: canvas)
        else { return with }
        var under = output, reached = adjustment.reached
        if !adjustment.reachesAll {
            let inReach = { (layer: UUID) in adjustment.reachedLayerIDs.contains(layer) }
            let past = DrawClip.limited(adjustment.reached, to: { !inReach($0) })
            if !past.isEmpty {
                under = patternLayers(past, over: below, on: canvas)
                reached = DrawClip.limited(adjustment.reached, to: inReach)
            }
        }
        let coverage = adjustment.reachesAll
            ? CIImage(color: .white).cropped(to: canvas.raster.rect) : patternLayers(reached, over: { _ in .empty() }, on: canvas)
        return adjusted.applyingFilter("CIBlendWithAlphaMask", parameters: [
            kCIInputBackgroundImageKey: under, kCIInputMaskImageKey: Self.faded(coverage, by: resolved.transition?.opacity ?? 1),
        ]).cropped(to: canvas.raster.rect)
    }

    /// A masked layer, cut with the mask layer's instances, as `drawMasked`
    /// cuts one with its picture.
    @inline(never)
    private func patternMasked(_ masked: MaskedDraw, over below: @escaping (PatternCanvas) -> CIImage, on canvas: PatternCanvas) -> CIImage {
        let under = masked.under.isEmpty ? below : { self.patternLayers(masked.under, over: below, on: $0) }
        let with = patternLayers(masked.clips, over: under, on: canvas)
        let mask = canvas.masks[masked.maskID] ?? patternLayers(masked.mask, over: { _ in .empty() }, on: canvas)
        if masked.isShared { canvas.masks[masked.maskID] = mask }
        let rect = canvas.raster.rect
        return with.composited(over: CIImage(color: .clear).cropped(to: rect)).cropped(to: rect)
            .applyingFilter("CIBlendWithAlphaMask", parameters: [
                kCIInputBackgroundImageKey: under(canvas), kCIInputMaskImageKey: coverage(of: mask, mode: masked.mode, amount: 1, over: rect),
            ]).cropped(to: rect)
    }

    private static func faded(_ picture: CIImage, by opacity: Double) -> CIImage {
        opacity == 1 ? picture : picture.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(opacity))])
    }

    // MARK: Stacks

    /// The first `count` steps of `stack` drawn on `canvas`: the instances,
    /// then the steps from the line on. One with a place in the frame is
    /// drawn for the home instance and shared out, so what comes before it
    /// needn't be drawn on `canvas`.
    @inline(never)
    private func patternPicture(of stack: PatternStack, upTo count: Int, on canvas: PatternCanvas) -> CIImage? {
        guard count > stack.line else {
            return stack.art.map { patternInstances([$0(count)], on: canvas) } ?? stack.base(canvas)
        }
        let placed = canvas.isFlat ? nil : (stack.line..<count).last { stack.steps[$0].isPlaced(in: stack.clip) }
        var kept: [UUID: CIImage] = [:]
        // Pictures an effect compares with that were kept before what is
        // drawn here.
        for index in ((placed ?? stack.line - 1) + 1)..<count {
            guard let id = stack.steps[index].against, let mark = stack.steps.firstIndex(of: .mark(id)), mark <= placed ?? stack.line - 1 else { continue }
            kept[id] = patternPicture(of: stack, upTo: mark, on: canvas)
        }
        guard var picture = placed.map({ sharedOut($0, of: stack, on: canvas) }) ?? stack.base(canvas) else { return nil }
        var index = (placed ?? stack.line - 1) + 1
        while index < count {
            let step = stack.steps[index]
            index += 1
            switch step {
            case .mark(let id): kept[id] = picture
            case .place(_, let opacity):
                // A move has no meaning for the picture of them all.
                picture = Self.faded(picture, by: opacity)
            case .shape, .waveform:
                // Each instance's own, over what is there.
                let from = index - 1
                while index < count, stack.steps[index].drawsShape || stack.steps[index].isOutlineStroke { index += 1 }
                var shapes = stack.clip.partial(from..<index)
                shapes.content = .graphic
                if let drawn = patternInstances([shapes], on: canvas) { picture = drawn.composited(over: picture) }
            default:
                if canvas.isFlat, !step.worksOnItsPixel(in: stack.clip) { continue }
                picture = run(step, of: stack, on: picture, keeping: kept, canvas: canvas)
            }
        }
        return picture
    }

    /// One step run on a canvas.
    @inline(never)
    private func run(_ step: ResolvedStep, of stack: PatternStack, on picture: CIImage, keeping kept: [UUID: CIImage], canvas: PatternCanvas) -> CIImage {
        var drawing = at(canvas.time)
        drawing.scale = CGSize(width: canvas.size, height: canvas.size)
        if let home = canvas.home { drawing.canvasMargin = home.margin }
        drawing.canvasLimit = canvas.raster.rect
        drawing.carry = nil
        var whole = 1.0
        return drawing.runStack(
            [step], on: picture, at: canvas.time, opacity: &whole, backdrop: step.readsBelow ? stack.below(canvas) : .empty(), clip: stack.clip,
            frame: canvas.group.frameSize, start: .identity, inOutput: { $0 }, placed: { $0 }, keeping: kept
        ).cropped(to: canvas.raster.rect)
    }

    /// The picture of `stack` up to and with step `index`, which has a place
    /// in the frame: drawn round the home instance among its neighbors, then
    /// given to every instance.
    @inline(never)
    private func sharedOut(_ index: Int, of stack: PatternStack, on canvas: PatternCanvas) -> CIImage? {
        let frame = canvas.group.frameSize, geometry = canvas.geometry, center = canvas.pattern.center
        // As the ripples have it, unless its layer isn't in them.
        let shown = canvas.pattern.holding(stack.clip.layerID)
        guard frame.width > 0, frame.height > 0 else { return nil }
        let margin = patternMargin(frame, geometry, center: center)
        let home = canvas.home ?? PatternHome(
            detail: patternDetail(frame, margin: margin, size: canvas.size * shown.sizes.upperBound), margin: margin
        )
        guard home.detail > 1e-6 else { return nil }
        let toPicture = CGAffineTransform(translationX: center.x, y: center.y)
            .concatenating(Self.flip(height: frame.height)).concatenating(CGAffineTransform(scaleX: home.detail, y: home.detail))
        let edges = CGRect(origin: .zero, size: frame).insetBy(dx: -frame.width * margin, dy: -frame.height * margin)
            .applying(CGAffineTransform(scaleX: home.detail, y: home.detail))

        // Where the home instance's own art is, for the instance drawn last
        // to have a pixel that several reach.
        var own: CIImage?
        var box = geometry.cellBox.applying(toPicture)
        if let art = stack.art, !stack.isCut {
            var drawing = at(canvas.time)
            drawing.scale = CGSize(width: home.detail, height: home.detail)
            drawing.canvasMargin = margin
            let drawn = drawing.draw([art(stack.line)], frame: frame, over: .empty(), outer: .identity)
            if !drawn.extent.isEmpty {
                own = drawn
                box = box.union(drawn.extent.intersection(edges))
            }
        }
        // Smaller instances are read from farther past their edges.
        let past = 4 / max(shown.sizes.lowerBound, 0.1)
        let part = box.insetBy(dx: -past, dy: -past).intersection(edges).integral
        guard part.width >= 1, part.height >= 1 else { return nil }
        let room = patternRoom([stack.steps[index]], in: stack.clip, frame: frame, scale: home.detail, margin: margin)
            + patternRoom(Array(stack.steps[stack.line..<index]), in: stack.clip, frame: frame, scale: home.detail, margin: margin)
        let limit = canvasMargin * max(frame.width, frame.height) * home.detail
        let grown = part.insetBy(dx: -min(room, limit), dy: -min(room, limit)).intersection(edges.union(part)).integral
        let toRaster = canvas.placement.concatenating(canvas.raster.fromImage), clear = CIImage(color: .clear).cropped(to: part)
        let toRows = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -part.minX, ty: part.maxY)
        let place = toPicture.concatenating(toRows).inverted()
        let ownOver = own.map { $0.composited(over: clear).cropped(to: part) }
        let count = canvas.pattern.colorings.count
        // What is around an instance has colorings of its own, which the
        // step reads, so each is drawn among its neighbors as they are.
        var all: CIImage?
        for coloring in 0..<count {
            var pattern = canvas.pattern
            pattern.firstColoring = (canvas.pattern.firstColoring + coloring) % count
            // No two instances have the same waves around them, so the step
            // works on the pattern at rest, and what the ripples make of each
            // comes as it is given to it.
            pattern.ripples = []
            let inner = PatternCanvas(canvas.group, pattern, geometry, at: canvas.time, on: grown, placement: toPicture, home: home)
            guard let before = patternPicture(of: stack, upTo: index, on: inner) else { return nil }
            var kept: [UUID: CIImage] = [:]
            if let id = stack.steps[index].against, let mark = stack.steps.firstIndex(of: .mark(id)) { kept[id] = patternPicture(of: stack, upTo: mark, on: inner) }
            let drawn = run(stack.steps[index], of: stack, on: before, keeping: kept, canvas: inner).composited(over: clear).cropped(to: part)
            let picture = PatternPicture(image: drawn, place: place, carries: false)
            let instances = shown.instances(
                of: stack.clip.layerID, own == nil ? geometry.cellBox : picture.box, on: canvas.raster, by: toRaster, holding: pattern.firstColoring
            )
            guard let shared = PatternPictures.image(
                picture, of: geometry, for: instances.placed, colorings: instances.colorings, isCut: true, own: ownOver, overlaps: shown.moves,
                on: canvas.raster
            ) else { return nil }
            all = all.map { shared.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: $0]) } ?? shared
        }
        return all
    }

    // MARK: Room

    /// How far from a pixel `clips`' effects read once they are instanced,
    /// in pixels at `scale` of the pattern's: what their pictures need
    /// around them.
    func patternRoom(_ clips: [DrawClip], at time: CMTime, frame: CGSize, scale: Double, margin: Double) -> Double {
        clips.map { clip in
            switch clip.content {
            case .adjustment(let adjustment):
                return patternRoom(adjustment.reached, at: time, frame: frame, scale: scale, margin: margin)
                    + patternRoom(clip.stack.resolve(atRoot: time).steps, in: clip, frame: frame, scale: scale, margin: margin)
            case .masked(let masked):
                return patternRoom(masked.clips + masked.mask + masked.under, at: time, frame: frame, scale: scale, margin: margin)
            case .media, .graphic, .group:
                let steps = clip.stack.resolve(atRoot: time).steps
                return patternRoom(steps.instancingStep.map { Array(steps[$0...]) } ?? [], in: clip, frame: frame, scale: scale, margin: margin)
            }
        }.max() ?? 0
    }

    /// The same for one stack's steps, added up: what one gives, the next
    /// reads. Asked of Core Image, which knows what each filter reads.
    private func patternRoom(_ steps: [ResolvedStep], in clip: DrawClip, frame: CGSize, scale: Double, margin: Double) -> Double {
        let whole = Double(max(frame.width, frame.height)) * scale * margin
        return min(whole, steps.reduce(0) { room, step in
            guard case .look(let look) = step, look.kind.readsBesidePixels, !look.kind.readsOtherMoments else { return room }
            let probe = CIImage(color: .gray).cropped(to: CGRect(x: -whole, y: -whole, width: frame.width * scale + 2 * whole, height: frame.height * scale + 2 * whole))
            guard look.kind.definition.package?.repeats == nil else { return whole }
            let bounds = CGRect(x: 0, y: 0, width: frame.width * scale, height: frame.height * scale)
            let drawn = LookRenderer.apply(look, to: probe, over: probe.extent, canvas: probe.extent, frame: bounds, scale: scale, space: clip.stack.colorSpace)
            let spot = CGRect(x: bounds.midX.rounded(), y: bounds.midY.rounded(), width: 1, height: 1)
            let read = drawn.regionOfInterest(for: probe, in: spot)
            guard !read.isNull, !read.isEmpty else { return whole }
            return room + Double(max(spot.minX - read.minX, read.maxX - spot.maxX, spot.minY - read.minY, read.maxY - spot.maxY, 0)) + 2
        })
    }

    /// Whether any of `clips` has an effect, once instanced, that depends on
    /// which way the pattern lies and how large it is.
    func readsAround(_ clips: [DrawClip], at time: CMTime) -> Bool {
        clips.contains { clip in
            func reads(_ steps: ArraySlice<ResolvedStep>) -> Bool {
                steps.contains { step in
                    if case .look(let look) = step { look.kind.worksOnInstances && !step.isPlaced(in: clip) } else { false }
                }
            }
            switch clip.content {
            case .adjustment(let adjustment): return reads(clip.stack.resolve(atRoot: time).steps[...]) || readsAround(adjustment.reached, at: time)
            case .masked(let masked): return readsAround(masked.clips + masked.mask + masked.under, at: time)
            case .media, .graphic, .group:
                let steps = clip.stack.resolve(atRoot: time).steps
                return steps.instancingStep.map { reads(steps[$0...]) } ?? false
            }
        }
    }
}

private extension ResolvedStep {
    var against: UUID? {
        switch self {
        case .blend(_, _, let against): against
        case .look(let look): look.against
        default: nil
        }
    }

    var readsBelow: Bool { if case .blend(_, _, nil) = self { true } else { false } }

    var isOutlineStroke: Bool { if case .outlineStroke = self { true } else { false } }

    /// Whether it works on each pixel by itself, wherever it is.
    func worksOnItsPixel(in clip: DrawClip) -> Bool {
        switch self {
        case .color, .blend: true
        case .look(let look): !look.kind.readsBesidePixels && !isPlaced(in: clip)
        default: false
        }
    }
}

extension DrawClip {
    /// Whether it, over `below` on one layer, is in a transition drawn from
    /// both.
    func isInTwoPictureTransition(with below: DrawClip, atRoot time: CMTime) -> Bool {
        layerID == below.layerID && stack.transitionFrame(atRoot: time) != nil
    }

    /// The clip with only `steps` of its stack, and `move` in place of its
    /// transitions.
    func partial(_ steps: Range<Int>, then move: CGAffineTransform = .identity) -> DrawClip {
        var copy = self
        copy.stack.partial = PartialStack(steps: steps, move: move)
        copy.stack.edges = nil
        return copy
    }
}
