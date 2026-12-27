import CoreMedia
import Foundation

/// A clip of shapes or text already on a timeline of the project, which the
/// browser's Generators tab lists so that a copy of it can go anywhere else:
/// into a pattern above all, which starts with none of the project's art
/// (docs/browser.md, "Generators").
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
}

extension EditingProject {
    /// Every clip of shapes, text or a drawing on the project's timelines,
    /// those of the timeline `timelineID` last. One alike another listed
    /// already, a copy left as it was, is left out.
    func placedShapes(activeIn timelineID: UUID) -> [PlacedShape] {
        var found: [PlacedShape] = [], named: [String: [Int]] = [:]
        let ordered = timelines.filter { $0.id != timelineID } + timelines.filter { $0.id == timelineID }
        for timeline in ordered {
            for clip in timeline.layers.flatMap(\.clips) where clip.source == .graphic {
                let drawn = clip.effects.filter(\.kind.drawsShape)
                guard !drawn.isEmpty else { continue }
                let shape = PlacedShape(
                    timelineID: timeline.id, clipID: clip.id, name: drawn.reversed().map(\.displayName).joined(separator: ", "),
                    timelineName: timeline.name, effects: clip.effects, time: clip.trimStart
                )
                guard named[shape.name]?.contains(where: { found[$0].looksLike(shape) }) != true else { continue }
                named[shape.name, default: []].append(found.count)
                found.append(shape)
            }
        }
        return found
    }

    /// Puts a copy of `shape`, as it is now, at `start` in a timeline, where
    /// a new shape would go and as long as one lasts there (all of a
    /// pattern).
    @discardableResult
    mutating func addCopy(
        of shape: PlacedShape, to timelineID: UUID, from start: CMTime, beside clipID: UUID?, onLayer layerID: UUID? = nil, leastSeconds: Double = 0
    ) -> NewObject? {
        guard let original = clipAndLayer(shape.clipID, in: shape.timelineID)?.clip,
              let bundle = bundle(ofEffects: nil, fromClip: shape.clipID, in: shape.timelineID),
              let made = addNewObject(.rectangle, to: timelineID, from: start, beside: clipID, onLayer: layerID, leastSeconds: leastSeconds)
        else { return nil }
        paste(bundle, ontoClip: made.clipID, in: timelineID, replacingStack: true)
        editClip(made.clipID, in: timelineID) { clip in
            clip.anchorPoint = original.anchorPoint
            clip.color = original.color
        }
        return made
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
