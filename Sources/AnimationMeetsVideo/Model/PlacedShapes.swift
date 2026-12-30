import CoreMedia
import Foundation

/// A clip of shapes or text on a timeline of the project, which the
/// browser's Assets tab lists so that a copy of it can go anywhere else: on
/// another timeline, in a pattern or in a design (docs/browser.md, "Shapes").
struct PlacedShape: Identifiable, Equatable {
    var timelineID: UUID
    var clipID: UUID
    /// It, or the pieces it was cut into.
    var family: ShapeFamily
    /// Its shapes' names, front to back.
    var name: String
    var timelineName: String
    /// The whole stack, to draw it with, at the clip's start.
    var effects: [Effect]
    var time: CMTime

    var id: UUID { clipID }

    /// Whether any of it can be worked on in the Shape Designer.
    var hasDesignedShapes: Bool { effects.contains { EffectKind.combinableShapes.contains($0.kind) } }

    /// The heading it is listed under.
    var type: ShapeAssetType { .of(effects) }
}

/// What a clip of shapes is, for the browser to list each type apart.
enum ShapeAssetType: CaseIterable, Identifiable {
    case shapes, text, waveforms, drawings

    var id: Self { self }

    var title: String {
        switch self {
        case .shapes: "Shapes"
        case .text: "Text"
        case .waveforms: "Waveforms"
        case .drawings: "Drawings"
        }
    }

    /// One of them, in the question before deleting it.
    var noun: String {
        switch self {
        case .shapes: "shape"
        case .text: "text"
        case .waveforms: "waveform"
        case .drawings: "drawing"
        }
    }

    /// The type of what `effects` draws. Text beside a shape is part of the
    /// shape's design, and a drawing is one whatever is drawn over it.
    static func of(_ effects: [Effect]) -> ShapeAssetType {
        let kinds = Set(effects.map(\.kind).filter(\.drawsShape))
        if kinds.contains(.svg) { return .drawings }
        if kinds.contains(.waveform) { return .waveforms }
        return kinds == [.text] ? .text : .shapes
    }
}

/// A shape, or the pieces one was cut into, which the browser lists as one:
/// by the clip they were, and what text among them says, since text that
/// says something else is listed apart. A copy is a shape of its own.
struct ShapeFamily: Hashable {
    var original: UUID
    var says: [String]
}

extension TimelineClip {
    /// The family of a clip of shapes; nil for any other clip.
    var shapeFamily: ShapeFamily? {
        guard source == .graphic else { return nil }
        let drawn = effects.filter(\.kind.drawsShape)
        return drawn.isEmpty ? nil : ShapeFamily(original: splitFrom ?? id, says: drawn.compactMap(\.text?.string))
    }

    /// The shapes as listed, on `timeline`.
    fileprivate func placedShape(on timeline: Timeline) -> PlacedShape? {
        shapeFamily.map { family in
            PlacedShape(
                timelineID: timeline.id, clipID: id, family: family,
                name: effects.filter(\.kind.drawsShape).reversed().map(\.displayName).joined(separator: ", "),
                timelineName: timeline.name, effects: effects, time: trimStart
            )
        }
    }
}

extension EditingProject {
    /// The shapes, text and drawings on the project's timelines, those of
    /// the timeline `timelineID` last. Every copy is listed, whatever it is
    /// like; the pieces a shape was cut into are listed once.
    func placedShapes(activeIn timelineID: UUID) -> [PlacedShape] {
        var found: [PlacedShape] = [], families: [ShapeFamily: Int] = [:]
        let ordered = timelines.filter { $0.id != timelineID } + timelines.filter { $0.id == timelineID }
        for timeline in ordered {
            for clip in timeline.layers.flatMap(\.clips) {
                guard let shape = clip.placedShape(on: timeline) else { continue }
                if let known = families[shape.family] {
                    if clip.id == shape.family.original { found[known] = shape }
                    continue
                }
                families[shape.family] = found.count
                found.append(shape)
            }
        }
        return found
    }

    /// The project with the clip `clipID` drawn by itself, where and when it
    /// is on its timeline, for skimming a shape; nil without the clip. The
    /// other layers are left with their sound around it, which the shape can
    /// follow and a waveform draws.
    func showingAlone(_ clipID: UUID, in timelineID: UUID) -> EditingProject? {
        guard let found = clipAndLayer(clipID, in: timelineID) else { return nil }
        var clip = found.clip
        clip.enabled = true
        // They take the next clip's picture, or bring this one in.
        clip.transitionIn = nil
        clip.transitionOut = nil
        let margin = CMTime(value: 2, timescale: 1)
        let heard = CMTimeRange(start: CMTimeSubtract(clip.startOffset, margin), end: CMTimeAdd(clip.endOffset, margin))
        var alone = self
        alone.updateTimeline(timelineID) { timeline in
            // Its art, not the pattern made of it.
            timeline.pattern = nil
            timeline.sections = []
            for index in timeline.layers.indices {
                timeline.layers[index].mask = nil
                if timeline.layers[index].id == found.layer.id {
                    timeline.layers[index].isHidden = false
                    timeline.layers[index].clips = [clip]
                    continue
                }
                timeline.layers[index].clips = timeline.layers[index].clips.compactMap { other in
                    guard playsAudio(other), other.startOffset < heard.end, other.endOffset > heard.start else { return nil }
                    var other = other
                    other.streams = .audio
                    return other
                }
            }
        }
        return alone
    }

    /// The clips listed as the one shape: it, or the pieces it was cut into.
    func clips(ofShape family: ShapeFamily) -> Set<UUID> {
        Set(timelines.flatMap(\.layers).flatMap(\.clips).filter { $0.shapeFamily == family }.map(\.id))
    }

    /// Puts a copy of the shapes of the clip `shapesID` at `start` in a
    /// timeline, where a new shape would go, for as long as the original
    /// where one can last that long there (all of a pattern). It is a shape
    /// of its own, and nothing done to either changes the other.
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
        let isArt = timeline(id: timelineID)?.isPattern == true
        editClip(made.clipID, in: timelineID) { clip in
            clip.anchorPoint = original.anchorPoint
            clip.color = original.color
            if !isArt, original.placedDuration < clip.placedDuration { clip.trimEnd = CMTimeAdd(clip.trimStart, original.placedDuration) }
        }
        return made
    }

    /// Whether two clips of a timeline start together on layers of their own,
    /// where a copy hides what it is a copy of.
    func isRightOver(_ clipID: UUID, _ otherID: UUID, in timelineID: UUID) -> Bool {
        guard timeline(id: timelineID)?.isPattern != true, clipID != otherID,
              let clip = clipAndLayer(clipID, in: timelineID)?.clip, let other = clipAndLayer(otherID, in: timelineID)?.clip
        else { return false }
        return clip.startOffset == other.startOffset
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
