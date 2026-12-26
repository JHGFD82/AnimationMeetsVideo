import CoreMedia
import Foundation

/// What a press in the viewer that hits no handle does, as `TimelineTool`
/// says for the tracks; the viewer's rail picks one (`ViewerToolPicker`).
enum ViewerTool: String, CaseIterable, Identifiable, Sendable {
    /// Drags handles. A press on nothing does nothing: the viewer never
    /// selects.
    case arrow
    /// Draws paths: a press adds a point (see docs/pen-tool.md).
    case pen
    /// Draws a Rectangle, Ellipse, Polygon or Star by dragging
    /// (docs/shape-designer.md, "Drawing shapes").
    case shape
    /// Follows a drawing's outline from a rough drag along it, and masks
    /// what is within it (see docs/mask-designer.md, "Tracing an outline").
    case trace
    /// Masks what a rectangle or an ellipse dragged out covers
    /// (docs/mask-designer.md, "Drawing on the picture").
    case marquee
    /// Masks what a freehand loop goes round.
    case lasso
    /// Paints a Subject Mask's fixes over the picture: what a stroke
    /// covers is added to the subject, or taken away with ⊖ or Option (see
    /// docs/subject-mask.md, "The brush").
    case brush
    /// Shows the Tape Scrubber's dial in the viewer's rail; the picture
    /// takes the arrow's drags meanwhile (see docs/audio.md, "Tape
    /// scrubbing").
    case tape
    // Later: text, with a key of its own.

    var id: Self { self }

    var name: String {
        switch self {
        case .arrow: "Arrow"
        case .pen: "Pen"
        case .shape: "Shape"
        case .trace: "Trace"
        case .marquee: "Marquee"
        case .lasso: "Lasso"
        case .brush: "Brush"
        case .tape: "Tape Scrubber"
        }
    }

    /// The key that picks it, with Shift or without, and puts it down again;
    /// nil for one with none.
    var key: (letter: Character, shift: Bool)? {
        switch self {
        case .pen: ("p", false)
        case .shape: ("s", true)
        case .trace: ("p", true)
        case .marquee: ("m", true)
        case .lasso: ("o", true)
        case .arrow, .brush, .tape: nil
        }
    }

    var systemImage: String {
        switch self {
        case .arrow: "cursorarrow"
        case .pen: "pencil.tip"
        case .shape: "square.on.circle"
        case .trace: "lasso.badge.sparkles"
        case .marquee: "rectangle.dashed"
        case .lasso: "lasso"
        case .brush: "paintbrush.pointed"
        case .tape: "dial.medium"
        }
    }

    var help: String {
        switch self {
        case .arrow: "Arrow: drag the handles of the clip selected in the timeline"
        case .pen: "Pen (P): click to add points, drag to curve them"
        case .shape: "Shape (⇧S): drag to draw a rectangle, ellipse, polygon or star; Shift keeps it square, Option draws from the middle"
        case .trace: "Trace (⇧P): drag roughly along a drawn outline to mask everything within it"
        case .marquee: "Marquee (⇧M): drag out a rectangle or an ellipse to mask; Shift adds to the mask, Option takes away, both intersect"
        case .lasso: "Lasso (⇧O): drag round something freehand to mask it; Shift adds to the mask, Option takes away, both intersect"
        case .brush: "Brush: paint a Subject Mask's fixes, adding to the mask or, with Option or ⊖, removing from it; [ and ] change its size"
        case .tape: "Tape Scrubber: a dial that plays the Main timeline's sound like tape"
        }
    }
}

/// Which handle sets the viewer shows for a clip, decided in one place.
enum ViewerHandleSets {
    /// A gradient's, while the Fill or Stroke that paints it is the control
    /// highlighted (`selectedControlID`), and nothing else's then. Else the
    /// effect selected in the effects panel's own handles when it has any (a path's points, a shape's or a text block's, its point
    /// controls, and those its package declares), on any clip, an
    /// adjustment clip's included; otherwise Transform handles, for a clip
    /// with pictures that isn't an adjustment clip. The pen draws its own
    /// path's handles (`PenOverlay`).
    static func active(
        for clip: TimelineClip, on layer: TimelineLayer, in project: EditingProject, selectedEffectID: UUID?, selectedControlID: UUID? = nil,
        at time: CMTime? = nil,
        followedCell: PatternCell? = nil
    ) -> [any ViewerHandleSet] {
        if let selectedEffectID, let effect = clip.effects.first(id: selectedEffectID) {
            if let selectedControlID, GradientHandles.applies(to: effect, control: selectedControlID) {
                return [GradientHandles(effectID: effect.id, controlID: selectedControlID)]
            }
            // A pattern clip's Pattern group: its Contents.
            if effect.kind == .patternClip, let timeline = project.timelines.first(where: { $0.layers.contains { $0.id == layer.id } }),
               let contents = project.contentsHandles(
                   of: clip, in: timeline, at: time.map { clip.shownSourceTime(atTimelineTime: $0, frame: timeline.frameDuration) } ?? clip.trimStart,
                   followedCell: followedCell
               ) { return [contents] }
            var own: [any ViewerHandleSet] = []
            if PathHandles.applies(to: effect) {
                // A path's Position stays in the panel: its points are what
                // the viewer shows.
                own.append(PathHandles(effectID: effect.id))
                own.append(PathPointBoxHandles(effectID: effect.id))
            } else if ShapeHandles.applies(to: effect) {
                own.append(ShapeHandles(effectID: effect.id))
            }
            // A Subject Mask: its Fix Point, with the fixes as VoiceOver's
            // actions on it, and a click anywhere else a fix.
            let fixing = SubjectFixHandles.applies(to: effect)
                ? project.timelines.first { $0.layers.contains { $0.id == layer.id } }
                    .map { SubjectFixHandles(effectID: effect.id, project: project, timelineID: $0.id) }
                : nil
            if PointControlHandles.applies(to: effect) {
                var points = PointControlHandles(effectID: effect.id)
                if let fixing { points.actions = fixing.actions }
                own.append(points)
            }
            if let fixing { own.insert(fixing, at: 0) }
            if TextRangeHandles.applies(to: effect) { own.append(TextRangeHandles(effectID: effect.id)) }
            if AnchoredShapeHandles.applies(to: effect) { own.append(AnchoredShapeHandles(effectID: effect.id)) }
            // Drawn over the points, so asked first for a press.
            if DeclaredHandles.applies(to: effect) { own.append(DeclaredHandles(effectID: effect.id)) }
            if !own.isEmpty { return own }
        }
        guard project.hasEffectStack(clip), clip.source != .adjustment, !layer.isAdjustment else { return [] }
        return [TransformHandles()]
    }
}
