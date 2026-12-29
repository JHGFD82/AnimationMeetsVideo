import CoreGraphics
import CoreMedia
import Foundation

extension EffectKind {
    /// What the browser's Generators tab lists, in its order: text, then
    /// the shapes. Each makes a clip of its own on the timeline (a graphic
    /// clip holding it) rather than going into another clip's stack, so
    /// none of them is in the Effects Library.
    static var generators: [EffectKind] {
        let shapes = all.filter(\.offeredAsGenerator)
        return shapes.filter { $0 == .text } + shapes.filter { $0 != .text }
    }

    /// Whether a new one can be made from nothing, as a generator or a
    /// new shape layer: every shape but SVG, whose drawing comes from a
    /// file.
    var offeredAsGenerator: Bool { drawsShape && self != .svg }
}

extension Effect {
    /// Sizes a new shape to a frame `frame` big: a solid all of it, a rectangle half its width
    /// and height, an ellipse a circle half its height, a polygon or star
    /// as tall (its inner points halfway in), and text a ninth of its
    /// height (120 pixels in HD).
    mutating func sizeShape(to frame: CGSize) {
        for index in controls.indices {
            if let values = Self.shapeValues(of: controls[index].kind, in: kind, sizedTo: frame) {
                controls[index].number = AnimatedValue(ComponentValue(values: values))
            }
        }
    }

    /// Whether it can be made the frame's size again (`fitToFrame`): a
    /// Solid, which is sized for the frame it is made in and keeps that
    /// size when the timeline's frame changes.
    var fitsToFrame: Bool { kind == .solid }

    /// Sets a Solid's Size to the frame's, at `time` when it is keyframed.
    mutating func fitToFrame(_ frame: CGSize, at time: CMTime) {
        guard fitsToFrame, let values = Self.shapeValues(of: .shapeSize, in: kind, sizedTo: frame) else { return }
        if control(.shapeSize) == nil { addControl(.shapeSize) }
        changeControl(.shapeSize) { control in
            control.enabled = true
            control.number.set(ComponentValue(values: values), at: time)
        }
    }

    /// Whether it is a Solid that covers a frame of this size with an opaque
    /// color throughout, by its values alone.
    func coversFrame(_ frame: CGSize) -> Bool {
        guard kind == .solid, let color = control(.solidColor), let size = control(.shapeSize),
              controls.allSatisfy({ $0.enabled && !$0.number.isAnimated })
        else { return false }
        let sides = size.values(at: .zero), channels = color.values(at: .zero)
        return sides.count == 2 && sides[0] >= frame.width && sides[1] >= frame.height && channels.count == 4 && channels[3] >= 1
    }

    /// What `sizeShape` sets a control of `control` kind to in an effect of
    /// `kind`; nil for one it leaves alone.
    static func shapeValues(of control: ControlKind, in kind: EffectKind, sizedTo frame: CGSize) -> [Double]? {
        let side = Double(frame.height / 2).rounded()
        switch (kind, control) {
        case (.solid, .shapeSize), (.patternClip, .patternSize): return [Double(frame.width), Double(frame.height)]
        case (.patternCell, .cellSize): return [Double(frame.width) / 4, Double(frame.height) / 4]
        case (.patternCell, .cellSide): return [Double(min(frame.width, frame.height)) / 4]
        case (.rectangle, .shapeSize): return [Double(frame.width / 2).rounded(), side]
        case (.ellipse, .shapeSize): return [side, side]
        case (.polygon, .radius), (.star, .radius): return [side / 2]
        case (.polygon, .innerRadius), (.star, .innerRadius): return [(side / 4).rounded()]
        case (.text, .fontSize): return [max(1, Double(frame.height / 9).rounded())]
        // A Waveform across the middle two thirds, white lines a sixth of
        // the frame high, a ring a quarter of it out.
        case (.waveform, .waveStart): return [-Double(frame.width / 3).rounded(), 0]
        case (.waveform, .waveEnd): return [Double(frame.width / 3).rounded(), 0]
        case (.waveform, .waveRadius): return [Double(frame.height / 4).rounded()]
        case (.waveform, .waveHeight): return [Double(frame.height / 6).rounded()]
        case (.waveform, .stroke): return [1, 1, 1, 1]
        case (.waveform, .strokeWidth): return [3]
        // A Stroke effect wide enough to see as it is added.
        case (.stroke, .strokeWidth): return [4]
        default: return nil
        }
    }
}

extension Effect {
    /// An SVG effect drawing `art`, as large as fits a frame `frame` big,
    /// centered, its aspect kept, as a still is fitted.
    static func svg(_ art: VectorArt, fittedTo frame: CGSize) -> Effect {
        var effect = Effect(kind: .svg)
        effect.name = art.name
        effect.vector = art
        let fit = min(frame.width / max(art.size.width, 1e-9), frame.height / max(art.size.height, 1e-9))
        let size = [Double(art.size.width * fit), Double(art.size.height * fit)]
        effect.changeControl(.shapeSize) { control in
            control.number = AnimatedValue(ComponentValue(values: size))
            control.linked = true
        }
        return effect
    }
}

extension EditingProject {
    /// Whether `kind` can go into `clip`'s stack. Text and the shapes are
    /// generators, not effects: they only go into a graphic clip, the clip
    /// a generator makes, where another one drawn below can follow it (text
    /// on the path of the shape above). A Waveform goes into any stack.
    /// Everything else goes by `addEffect`'s own rules.
    func stack(of clip: TimelineClip, takes kind: EffectKind) -> Bool {
        // A Waveform is a generator and an effect alike: it draws over
        // whatever picture it is handed.
        kind.category != .pattern && (!kind.drawsShape || clip.source == .graphic || kind == .waveform)
    }

    /// A graphic clip from `start` lasting `duration` (at least a frame),
    /// holding one generator of `kind` sized to the frame.
    private func generatorClip(_ kind: EffectKind, in timeline: Timeline, from start: CMTime, duration: CMTime) -> TimelineClip {
        var shape = Effect(kind: kind)
        shape.sizeShape(to: timeline.frameSize)
        return graphicClip(holding: shape, in: timeline, from: start, duration: duration)
    }

    /// A graphic clip from `start` lasting `duration` (at least a frame),
    /// holding `shape`.
    private func graphicClip(holding shape: Effect, in timeline: Timeline, from start: CMTime, duration: CMTime) -> TimelineClip {
        let length = CMTimeMaximum(timeline.frameDuration, timeline.frameAligned(duration, .down))
        var clip = TimelineClip(
            source: .graphic, startOffset: timeline.frameAligned(start, .nearest),
            trimStart: .zero, trimEnd: length, streams: .video
        )
        clip.effects = [shape]
        return clip
    }

    /// Puts a video layer at `index` (the top by default) holding a clip
    /// of the generator `kind` (text or a shape) from `start`, sized to the
    /// frame (see `Effect.sizeShape`). Lasts `duration`, five seconds
    /// unless given.
    @discardableResult
    mutating func addShapeLayer(
        _ kind: EffectKind = .rectangle,
        to timelineID: UUID,
        at index: Int = 0,
        from start: CMTime = .zero,
        duration: CMTime = MediaClip.stillLength
    ) -> (layerID: UUID, clipID: UUID)? {
        guard kind.offeredAsGenerator, let tIndex = timelines.firstIndex(id: timelineID) else { return nil }
        return insertGraphicLayer(generatorClip(kind, in: timelines[tIndex], from: start, duration: duration), at: index, in: tIndex)
    }

    /// Puts a new video layer at `index` (the top by default) holding a
    /// clip that draws `art` from an SVG file, fitted to the frame, from
    /// `start`, as long as a still (see docs/graphic-layers.md, "SVG").
    mutating func addVectorLayer(
        _ art: VectorArt, to timelineID: UUID, at index: Int = 0, from start: CMTime = .zero, duration: CMTime = MediaClip.stillLength
    ) -> (layerID: UUID, clipID: UUID)? {
        guard !art.isEmpty, let tIndex = timelines.firstIndex(id: timelineID) else { return nil }
        let timeline = timelines[tIndex]
        let clip = graphicClip(holding: .svg(art, fittedTo: timeline.frameSize), in: timeline, from: start, duration: duration)
        return insertGraphicLayer(clip, at: index, in: tIndex)
    }

    /// Puts a clip drawing `art` on the layer `layerID` at `start`, as
    /// `addGenerator` puts a shape: a layer that can't take it gets a new
    /// video layer above it instead.
    @discardableResult
    mutating func addVectorArt(_ art: VectorArt, to timelineID: UUID, onLayer layerID: UUID, at start: CMTime) -> (layerID: UUID, clipID: UUID)? {
        guard !art.isEmpty, let tIndex = timelines.firstIndex(id: timelineID),
              let lIndex = timelines[tIndex].layers.firstIndex(id: layerID)
        else { return nil }
        let timeline = timelines[tIndex]
        let clip = graphicClip(holding: .svg(art, fittedTo: timeline.frameSize), in: timeline, from: start, duration: MediaClip.stillLength)
        return place(clip, onLayerAt: lIndex, in: tIndex, at: start) ?? insertGraphicLayer(clip, at: lIndex, in: tIndex)
    }

    private mutating func insertGraphicLayer(_ clip: TimelineClip, at index: Int, in tIndex: Int) -> (layerID: UUID, clipID: UUID) {
        var layer = TimelineLayer(customName: nil, kind: .video, clips: [throughoutPattern(clip, in: timelines[tIndex])])
        // A background ends where the next instance's begins.
        if timelines[tIndex].isPattern, clip.effects.contains(where: { $0.kind == .solid }) { layer.cellReach = .cutToCell }
        if let empty = emptyLayer(for: layer, at: index, in: timelines[tIndex]) {
            timelines[tIndex].layers[empty].clips = layer.clips
            return (timelines[tIndex].layers[empty].id, clip.id)
        }
        timelines[tIndex].layers.insert(layer, clampedAt: index)
        return (layer.id, clip.id)
    }

    /// Puts a clip of the generator `kind` on the layer `layerID` at
    /// `start`, landing as a clip moved there would (see `insertion`):
    /// inside a clip it goes to the nearer edge and the clips after it move
    /// right to make room. A layer that can't take it (audio, adjustment)
    /// gets a new video layer above it instead. Lasts five seconds.
    @discardableResult
    mutating func addGenerator(
        _ kind: EffectKind, to timelineID: UUID, onLayer layerID: UUID, at start: CMTime
    ) -> (layerID: UUID, clipID: UUID)? {
        guard kind.offeredAsGenerator, let tIndex = timelines.firstIndex(id: timelineID),
              let lIndex = timelines[tIndex].layers.firstIndex(id: layerID)
        else { return nil }
        let clip = generatorClip(kind, in: timelines[tIndex], from: start, duration: MediaClip.stillLength)
        return place(clip, onLayerAt: lIndex, in: tIndex, at: start) ?? addShapeLayer(kind, to: timelineID, at: lIndex, from: start)
    }

    /// Puts a graphic clip on the layer at `lIndex`, landing as a clip
    /// moved there would; nil when the layer can't take it, or has no room
    /// there.
    private mutating func place(_ clip: TimelineClip, onLayerAt lIndex: Int, in tIndex: Int, at start: CMTime) -> (layerID: UUID, clipID: UUID)? {
        var clip = clip
        let timeline = timelines[tIndex]
        let layer = timeline.layers[lIndex]
        guard self.layer(layer, accepts: clip) else { return nil }
        if layer.clips.isEmpty { clip = throughoutPattern(clip, in: timeline) }
        var others = layer.clips
        guard let move = insertion(
            lasting: clip.placedDuration, frameLocked: isFrameLocked(clip), among: others, in: timeline, at: others.isEmpty && timeline.isPattern ? .zero : start
        ) else { return nil }
        others.makeRoom(for: move)
        clip.startOffset = move.start
        others.append(clip)
        timelines[tIndex].layers[lIndex].clips = others.sorted { $0.startOffset < $1.startOffset }
        return (layer.id, clip.id)
    }
}

// Where an object made from nothing goes (docs/graphic-layers.md, "Where a
// new one goes").
extension EditingProject {
    /// A clip just made of a new object, and whether its layer is new too.
    struct NewObject: Equatable {
        var layerID: UUID
        var clipID: UUID
        var isOnNewLayer: Bool
    }

    /// Makes a clip of the generator `kind` at `start`: on the current
    /// layer, that of `clipID`, the clip selected, or `layerID`, a layer
    /// selected by its name, unless `start` is on a clip there; cut short
    /// by the next clip if need be, though to no less than `leastSeconds`.
    /// Without that much room there it goes on the next layer up that has
    /// it, and on a new layer at the top if none does, or nothing is
    /// selected. Lasts five seconds where there is room.
    @discardableResult
    mutating func addNewObject(
        _ kind: EffectKind, to timelineID: UUID, from start: CMTime, beside clipID: UUID?, onLayer layerID: UUID? = nil, leastSeconds: Double = 0
    ) -> NewObject? {
        guard kind.offeredAsGenerator, let tIndex = timelines.firstIndex(id: timelineID) else { return nil }
        let clip = generatorClip(kind, in: timelines[tIndex], from: start, duration: MediaClip.stillLength)
        return addNewObject(clip, in: tIndex, beside: clipID, onLayer: layerID, leastSeconds: leastSeconds)
    }

    /// The same for a clip drawing `art` from an SVG file.
    @discardableResult
    mutating func addNewObject(
        drawing art: VectorArt, to timelineID: UUID, from start: CMTime, beside clipID: UUID?, onLayer layerID: UUID? = nil, leastSeconds: Double = 0
    ) -> NewObject? {
        guard !art.isEmpty, let tIndex = timelines.firstIndex(id: timelineID) else { return nil }
        let timeline = timelines[tIndex]
        let clip = graphicClip(holding: .svg(art, fittedTo: timeline.frameSize), in: timeline, from: start, duration: MediaClip.stillLength)
        return addNewObject(clip, in: tIndex, beside: clipID, onLayer: layerID, leastSeconds: leastSeconds)
    }

    private mutating func addNewObject(
        _ clip: TimelineClip, in tIndex: Int, beside clipID: UUID?, onLayer layerID: UUID?, leastSeconds: Double
    ) -> NewObject {
        if let place = place(forNew: clip, in: timelines[tIndex], beside: clipID, onLayer: layerID, leastSeconds: leastSeconds) {
            var clip = clip
            clip.trimEnd = place.length
            timelines[tIndex].layers[place.layer].clips.append(clip)
            timelines[tIndex].layers[place.layer].clips.sort { $0.startOffset < $1.startOffset }
            return NewObject(layerID: timelines[tIndex].layers[place.layer].id, clipID: clip.id, isOnNewLayer: false)
        }
        let added = insertGraphicLayer(clip, at: 0, in: tIndex)
        return NewObject(layerID: added.layerID, clipID: added.clipID, isOnNewLayer: true)
    }

    /// The layer with room for a new object, looking from the current one
    /// upward, and how long the object lasts there. Of the layers above,
    /// none that would leave it out of sight or cut: hidden ones, those
    /// that only mask others, and those masked themselves.
    private func place(
        forNew clip: TimelineClip, in timeline: Timeline, beside clipID: UUID?, onLayer layerID: UUID?, leastSeconds: Double
    ) -> (layer: Int, length: CMTime)? {
        let selected = clipID.flatMap { id in timeline.layers.firstIndex { $0.clips.contains { $0.id == id } } }
        guard let current = selected ?? layerID.flatMap({ timeline.layers.firstIndex(id: $0) }) else { return nil }
        for index in (0...current).reversed() {
            let layer = timeline.layers[index]
            if index != current, layer.isHidden || layer.mask != nil || timeline.isOnlyMask(layer) { continue }
            if let length = room(for: clip, on: layer, in: timeline), length.seconds >= leastSeconds - 1e-6 { return (index, length) }
        }
        return nil
    }

    /// How long `clip` can last on `layer` where it starts, up to its own
    /// length, before the next clip there; nil when it starts on a clip or
    /// the layer can't take it. Never in a pattern, whose art lasts it all.
    private func room(for clip: TimelineClip, on layer: TimelineLayer, in timeline: Timeline) -> CMTime? {
        guard !timeline.isPattern, self.layer(layer, accepts: clip),
              !layer.clips.contains(where: { $0.startOffset <= clip.startOffset && clip.startOffset < $0.endOffset })
        else { return nil }
        guard let next = layer.clips.map(\.startOffset).filter({ $0 > clip.startOffset }).min() else { return clip.placedDuration }
        let length = timeline.frameAligned(CMTimeMinimum(clip.placedDuration, CMTimeSubtract(next, clip.startOffset)), .down)
        return length >= timeline.frameDuration ? length : nil
    }
}
