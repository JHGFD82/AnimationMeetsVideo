import Foundation

extension [Effect] {
    /// Where a new shape goes to draw over those there are: below the last,
    /// and below the Text Animators and Behaviors of one that is text; at
    /// the top with none.
    var indexInFrontOfShapes: Int {
        guard let last = lastIndex(where: { $0.kind.drawsShape }) else { return 0 }
        var at = last + 1
        while at < count, self[at].kind.animatesText { at += 1 }
        return at
    }
}

extension TimelineClip {
    /// The effects that are this clip's drawing: on a shape or text clip
    /// (`ClipSource.graphic`), the shapes and text in its stack, in stack
    /// order. The effects panel shows them as the clip's own content,
    /// pinned at the top, rather than as effects that can be moved, turned
    /// off or deleted (see docs/graphic-layers.md). Empty for any other
    /// clip. This is the one place that says where a clip's drawing is
    /// kept; if it moves out of the stack, only this changes.
    var drawingEffects: [Effect] {
        // A pattern clip's Pattern group is no effect either.
        if case .timeline = source { return patternPlacement.map { [$0] } ?? [] }
        guard source == .graphic else { return [] }
        return effects.filter { $0.kind.drawsShape }
    }

    /// Whether `effectID` is one of the clip's `drawingEffects`.
    func isDrawing(_ effectID: UUID) -> Bool {
        drawingEffects.contains { $0.id == effectID }
    }

    /// The clip's picture effects other than its drawing and its
    /// Keyframing effects: its stack, as the effects panel lists it. A
    /// Keyframing effect shows instead as a badge on the control it drives,
    /// and is made and changed in the Keyframe Designer
    /// (docs/keyframing-effects.md). A Combined Mask's parts are listed
    /// under it.
    var stackEffects: [Effect] {
        let drawing = Set(drawingEffects.map(\.id))
        return effects.filter { !drawing.contains($0.id) && !$0.kind.isKeyframing && $0.part == nil }
    }
}
