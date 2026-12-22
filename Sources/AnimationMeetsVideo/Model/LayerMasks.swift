import CoreMedia
import Foundation

// Layer masks (see docs/layer-masks.md): a video layer cut by the finished
// picture of another in its timeline.

/// What cuts a video layer.
struct LayerMask: Equatable, Sendable {
    enum Source: Equatable, Sendable {
        /// The nearest video layer above, whichever that is now.
        case above
        /// One layer, wherever it is moved to.
        case layer(UUID)
    }

    var source = Source.above
    var mode = MatteMode.alpha
}

extension Timeline {
    /// The layer that masks the one at `index`: nil when it has no mask, or
    /// its mask names no video layer.
    private func maskIndex(at index: Int) -> Int? {
        guard layers[index].kind == .video, let mask = layers[index].mask else { return nil }
        switch mask.source {
        case .above:
            return nearestAbove(index)
        case .layer(let id):
            guard let found = layers.firstIndex(id: id), layers[found].kind == .video else { return nil }
            return found
        }
    }

    private func nearestAbove(_ index: Int) -> Int? {
        layers[..<index].lastIndex { $0.kind == .video }
    }

    /// The nearest video layer above `layerID`, which Layer Above means.
    func videoLayer(above layerID: UUID) -> TimelineLayer? {
        layers.firstIndex(id: layerID).flatMap(nearestAbove).map { layers[$0] }
    }

    /// The layer set to mask `layerID`, hidden or not; nil when none is.
    func maskLayer(of layerID: UUID) -> TimelineLayer? {
        layers.firstIndex(id: layerID).flatMap(maskIndex).map { layers[$0] }
    }

    /// The layers `layerID` is set to mask, top first.
    func layersMasked(by layerID: UUID) -> [TimelineLayer] {
        layers.indices.filter { maskIndex(at: $0).map { layers[$0].id } == layerID }.map { layers[$0] }
    }

    /// The video layers set to mask others, hidden or not.
    var maskLayerIDs: Set<UUID> {
        guard layers.contains(where: { $0.mask != nil }) else { return [] }
        return Set(layers.indices.compactMap(maskIndex).map { layers[$0].id })
    }

    /// Whether `layer` only masks others, and isn't drawn in its own place.
    func isOnlyMask(_ layer: TimelineLayer) -> Bool {
        !layer.showsAsMask && maskLayerIDs.contains(layer.id)
    }

    /// Whether masking `layerID` by `maskID` would have it, through the
    /// masks of masks, mask itself.
    func wouldMaskItself(_ layerID: UUID, by maskID: UUID) -> Bool {
        var seen: Set<UUID> = []
        var next: UUID? = maskID
        while let id = next, seen.insert(id).inserted {
            if id == layerID { return true }
            next = maskLayer(of: id)?.id
        }
        return false
    }

    /// The first layer that masks itself through the masks of masks, as
    /// only a hand edit of the file makes.
    var layerMaskingItself: TimelineLayer? {
        guard layers.contains(where: { $0.mask != nil }) else { return nil }
        return layers.first { layer in
            maskLayer(of: layer.id).map { wouldMaskItself(layer.id, by: $0.id) } ?? false
        }
    }

    /// The video layers `layerID` can be masked by, by name: every other
    /// that wouldn't put it in a circle.
    func maskOptions(for layerID: UUID) -> [TimelineLayer] {
        layers.filter { $0.kind == .video && $0.id != layerID && !wouldMaskItself(layerID, by: $0.id) }
    }

    /// The layer Layer Above would mask `layerID` by, when it can.
    func maskAbove(_ layerID: UUID) -> TimelineLayer? {
        videoLayer(above: layerID).flatMap { wouldMaskItself(layerID, by: $0.id) ? nil : $0 }
    }

    /// Changes the layers' order or number with `change`, keeping the masks
    /// out of circles. Layer Above can come to mean a layer that is itself
    /// masked by this one: such a mask stays with the layer it had, by
    /// name, or goes when that one is gone.
    mutating func rearrangeLayers(_ change: (inout Timeline) -> Void) {
        let before = layers.contains { $0.mask?.source == .above } ? self : nil
        change(&self)
        guard let before else { return }
        while let index = layers.indices.first(where: { index in
            layers[index].mask?.source == .above
                && maskIndex(at: index).map { wouldMaskItself(layers[index].id, by: layers[$0].id) } == true
        }) {
            let old = before.maskLayer(of: layers[index].id)
            if let old, layers.contains(where: { $0.id == old.id }) {
                layers[index].mask?.source = .layer(old.id)
            } else {
                layers[index].mask = nil
            }
        }
    }

    /// Every mask naming its layer, so layers can be taken out of the
    /// timeline without Layer Above coming to mean another.
    func namingMasks() -> Timeline {
        var copy = self
        for index in layers.indices where layers[index].mask != nil {
            if let mask = maskIndex(at: index) {
                copy.layers[index].mask?.source = .layer(layers[mask].id)
            } else {
                copy.layers[index].mask = nil
            }
        }
        return copy
    }

    /// `kept`, layers of this timeline, with the masks that cut them, and
    /// those masks' own, above them: drawn as they are here without the
    /// layers between.
    func withMasks(of kept: [TimelineLayer]) -> [TimelineLayer] {
        let named = namingMasks()
        let ids = Set(kept.map(\.id))
        var wanted = kept.map(\.id), masks: [TimelineLayer] = [], seen = ids
        while let id = wanted.popLast() {
            guard var mask = named.maskLayer(of: id), seen.insert(mask.id).inserted else { continue }
            wanted.append(mask.id)
            mask.showsAsMask = false
            masks.append(mask)
        }
        return masks + kept.map { layer in
            var layer = layer
            layer.mask = named.layer(id: layer.id)?.mask
            return layer
        }
    }

    /// The stretches of `layer`'s clips where the layer masking it has
    /// none that plays, so it is gone there, or whole when inverted.
    /// Empty when nothing masks it.
    func maskGaps(of layer: TimelineLayer) -> [CMTimeRange] {
        guard let mask = maskLayer(of: layer.id), !mask.isHidden else { return [] }
        func ranges(_ layer: TimelineLayer) -> [CMTimeRange] {
            layer.clips.filter { $0.enabled && $0.streams != .audio }
                .map { CMTimeRange(start: $0.startOffset, end: $0.endOffset) }.merged()
        }
        let covered = ranges(mask)
        return ranges(layer).flatMap { clip in
            var gaps: [CMTimeRange] = [], start = clip.start
            for cover in covered where cover.end > clip.start && cover.start < clip.end {
                if cover.start > start { gaps.append(CMTimeRange(start: start, end: cover.start)) }
                start = CMTimeMaximum(start, cover.end)
            }
            if start < clip.end { gaps.append(CMTimeRange(start: start, end: clip.end)) }
            return gaps
        }
    }
}

extension TimelineLayer {
    /// Whether every clip on the layer is plainly opaque over all of a
    /// frame of `frameSize`, by its settings alone: a Solid with no other
    /// effect. Its alpha would then cut nothing.
    func isPlainlyOpaque(in frameSize: CGSize) -> Bool {
        !clips.isEmpty && clips.allSatisfy { clip in
            guard clip.source == .graphic, clip.transitionIn == nil, clip.transitionOut == nil else { return false }
            let effects = clip.effects.filter(\.enabled)
            guard effects.count == 1, effects[0].kind == .solid else { return false }
            return effects[0].coversFrame(frameSize)
        }
    }

    /// Whether a clip on it has a Blending effect, which has nothing to
    /// read when the layer masks another.
    var blendsOrAdjusts: Bool {
        isAdjustment || clips.contains { $0.enabled && $0.effects.contains { $0.enabled && $0.kind == .blending } }
    }
}

extension EditingProject {
    /// Masks a video layer by another, or by none with nil. Left as it is
    /// when it can't be: no layer to mask it by, or a circle.
    mutating func setMask(_ mask: LayerMask?, ofLayer layerID: UUID, in timelineID: UUID) {
        guard let timeline = timeline(id: timelineID), timeline.layer(id: layerID)?.kind == .video else { return }
        switch mask?.source {
        case .above?: guard timeline.maskAbove(layerID) != nil else { return }
        case .layer(let id)?: guard timeline.maskOptions(for: layerID).contains(where: { $0.id == id }) else { return }
        case nil: break
        }
        updateLayer(layerID, in: timelineID) { $0.mask = mask }
    }

    /// Masks a layer by `source`, in the mode it has, or else the one that
    /// cuts something: Luma for a mask that is plainly opaque, or Alpha.
    mutating func setMaskSource(_ source: LayerMask.Source, ofLayer layerID: UUID, in timelineID: UUID) {
        guard let timeline = timeline(id: timelineID), let layer = timeline.layer(id: layerID) else { return }
        let mask: TimelineLayer? = switch source {
        case .above: timeline.maskAbove(layerID)
        case .layer(let id): timeline.layer(id: id)
        }
        guard let mask else { return }
        let mode = layer.mask?.mode ?? (mask.isPlainlyOpaque(in: timeline.frameSize) ? .luma : .alpha)
        setMask(LayerMask(source: source, mode: mode), ofLayer: layerID, in: timelineID)
    }

    /// Whether a layer that masks others is drawn in its own place too.
    mutating func setShowsAsMask(_ shows: Bool, ofLayer layerID: UUID, in timelineID: UUID) {
        updateLayer(layerID, in: timelineID) { layer in
            guard layer.kind == .video else { return }
            layer.showsAsMask = shows
        }
    }
}
