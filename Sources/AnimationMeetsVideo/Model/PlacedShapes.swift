import CoreMedia
import Foundation

/// A clip of shapes or text on a timeline of the project, which the
/// browser's Assets tab lists so that a copy of it can go anywhere else: on
/// another timeline, in a pattern or in a design (docs/browser.md, "Shapes").
struct PlacedShape: Identifiable, Equatable {
    var timelineID: UUID
    var clipID: UUID
    /// Its shapes' names, front to back.
    var name: String
    var timelineName: String
    /// The whole stack, to draw it with, at the clip's start.
    var effects: [Effect]
    var time: CMTime

    var id: UUID { clipID }

    /// Whether any of it can be worked on in the Shape Designer.
    var hasDesignedShapes: Bool { effects.contains { EffectKind.combinableShapes.contains($0.kind) } }
}

extension EditingProject {
    /// The shapes, text and drawings on the project's timelines, those of
    /// the timeline `timelineID` last. A shape and its copies, however they
    /// were changed since, are listed once, by the original while it is
    /// there; text that says something else is listed apart. So is one alike
    /// another left out, for copies made before clips knew they were.
    func placedShapes(activeIn timelineID: UUID) -> [PlacedShape] {
        struct Family: Hashable {
            var original: UUID
            var says: [String]
        }
        var found: [PlacedShape] = [], named: [String: [Int]] = [:], families: [Family: Int] = [:]
        let ordered = timelines.filter { $0.id != timelineID } + timelines.filter { $0.id == timelineID }
        for timeline in ordered {
            for clip in timeline.layers.flatMap(\.clips) where clip.source == .graphic {
                let drawn = clip.effects.filter(\.kind.drawsShape)
                guard !drawn.isEmpty else { continue }
                let shape = PlacedShape(
                    timelineID: timeline.id, clipID: clip.id, name: drawn.reversed().map(\.displayName).joined(separator: ", "),
                    timelineName: timeline.name, effects: clip.effects, time: clip.trimStart
                )
                let family = Family(original: clip.copyOf ?? clip.id, says: drawn.compactMap(\.text?.string))
                if let known = families[family] {
                    if clip.id == family.original { found[known] = shape }
                    continue
                }
                // A duplicate is meant to be there twice, alike or not.
                if clip.copyOf != clip.id {
                    guard named[shape.name]?.contains(where: { found[$0].looksLike(shape) }) != true else { continue }
                    named[shape.name, default: []].append(found.count)
                }
                families[family] = found.count
                found.append(shape)
            }
        }
        return found
    }

    /// Duplicates a clip of shapes as a shape of its own: on a new layer
    /// over it for as long as it lasts, so nothing on the timeline moves,
    /// and listed in the browser beside it. Copies are listed as one with
    /// what they came from.
    @discardableResult
    mutating func duplicateShapes(_ clipID: UUID, in timelineID: UUID) -> (layerID: UUID, clipID: UUID)? {
        guard let bundle = clipBundle(clipID, in: timelineID), bundle.clip.source == .graphic, let tIndex = timelines.firstIndex(id: timelineID),
              let made = paste(bundle, in: timelineID, newLayer: bundle.layerKind, at: bundle.clip.startOffset)
        else { return nil }
        if let from = timelines[tIndex].layers.firstIndex(id: made.layerID) {
            let layer = timelines[tIndex].layers.remove(at: from)
            timelines[tIndex].layers.insert(layer, at: timelines[tIndex].layers.firstIndex(id: bundle.layerID) ?? 0)
        }
        editClip(made.clipID, in: timelineID) { $0.copyOf = $0.id }
        return made
    }

    /// Puts a copy of the shapes of the clip `shapesID` at `start` in a timeline, where
    /// a new shape would go and as long as one lasts there (all of a
    /// pattern).
    @discardableResult
    mutating func addCopy(
        ofShapes shapesID: UUID, in sourceID: UUID, to timelineID: UUID, from start: CMTime, beside clipID: UUID?, onLayer layerID: UUID? = nil,
        leastSeconds: Double = 0
    ) -> NewObject? {
        guard let original = clipAndLayer(shapesID, in: sourceID)?.clip,
              let bundle = bundle(ofEffects: nil, fromClip: shapesID, in: sourceID),
              let made = addNewObject(.rectangle, to: timelineID, from: start, beside: clipID, onLayer: layerID, leastSeconds: leastSeconds)
        else { return nil }
        paste(bundle, ontoClip: made.clipID, in: timelineID, replacingStack: true)
        editClip(made.clipID, in: timelineID) { clip in
            clip.copyOf = original.copyOf ?? original.id
            clip.anchorPoint = original.anchorPoint
            clip.color = original.color
        }
        return made
    }

    /// Puts a copy of the clip of shapes `shapesID` where it was dropped: on
    /// the layer `layerID`, or on a new one at `end`. In a pattern, whose art
    /// lasts all of it, on a layer of its own.
    @discardableResult
    mutating func dropCopy(
        ofShapes shapesID: UUID, in sourceID: UUID, to timelineID: UUID, onLayer layerID: UUID?, end: LayerEnd = .top, at start: CMTime
    ) -> (layerID: UUID, clipID: UUID)? {
        guard timeline(id: timelineID)?.isPattern != true else {
            return addCopy(ofShapes: shapesID, in: sourceID, to: timelineID, from: start, beside: nil).map { ($0.layerID, $0.clipID) }
        }
        guard let bundle = clipBundle(shapesID, in: sourceID) else { return nil }
        if let layerID { return paste(bundle, in: timelineID, onto: layerID, at: start) }
        return paste(bundle, in: timelineID, newLayer: bundle.layerKind, end: end, at: start)
    }
}

private extension PlacedShape {
    /// Whether it draws just what `other` does.
    func looksLike(_ other: PlacedShape) -> Bool {
        guard name == other.name, effects.count == other.effects.count else { return false }
        return zip(effects, other.effects).allSatisfy { a, b in
            a.kind == b.kind && a.enabled == b.enabled && a.text == b.text && a.controls.count == b.controls.count
                && zip(a.controls, b.controls).allSatisfy { mine, theirs in
                    var same = theirs
                    same.id = mine.id
                    return mine == same
                }
        }
    }
}
