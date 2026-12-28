import CoreMedia
import SwiftUI

/// A part of a clip the Trim tool drags on its own: at a cut it rolls, and
/// just inside that, or at an edge with nothing beside it, it ripples. The
/// middle, which is left to the block, slips.
struct TrimPart: Equatable, Identifiable {
    var edit: TrimEdit
    /// Where it starts, from the clip's start, and how wide it is.
    var x: CGFloat
    var width: CGFloat

    var id: TrimEdit { edit }

    /// How far into the clip the parts at one edge reach.
    static let reach: CGFloat = 12
    /// How much of that is the roll's, nearest the cut. The clip beside has
    /// as much, so the cut is twice this wide.
    static let rollReach: CGFloat = 5
    /// How far outside the clip an edge that meets nothing can be pressed.
    static let outside: CGFloat = 4

    /// The parts of a clip `width` points wide. On a narrow clip they keep
    /// to a quarter of it at each edge, so the middle still slips.
    static func parts(ofClipWidth width: CGFloat, cuts: ClipCuts) -> [TrimPart] {
        let inside = min(reach, width / 4)
        let roll = inside * rollReach / reach
        return (cuts.leading ? [
            TrimPart(edit: .roll(.leading), x: 0, width: roll),
            TrimPart(edit: .ripple(.leading), x: roll, width: inside - roll),
        ] : [TrimPart(edit: .ripple(.leading), x: -outside, width: outside + inside)])
            + (cuts.trailing ? [
                TrimPart(edit: .ripple(.trailing), x: width - inside, width: inside - roll),
                TrimPart(edit: .roll(.trailing), x: width - roll, width: roll),
            ] : [TrimPart(edit: .ripple(.trailing), x: width - inside, width: outside + inside)])
    }
}

/// The Trim tool's drags of a clip, but for the slip (`slipChanged`).
extension ClipBlockView {
    @ViewBuilder
    func trimParts(liveX: CGFloat, liveWidth: CGFloat) -> some View {
        ForEach(TrimPart.parts(ofClipWidth: liveWidth, cuts: model.cuts)) { part in
            Color.clear
                .frame(width: part.width, height: model.height)
                .contentShape(Rectangle())
                .timelinePointer(.trim(.init(part.edit)), .edge)
                .offset(x: liveX + part.x)
                .gesture(
                    // From no distance, so that a click picks the edit
                    // point; a drag begins past three points.
                    DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .onChanged { value in
                            guard drag.kind != nil || hypot(value.translation.width, value.translation.height) >= 3 else { return }
                            if drag.kind == nil { drag.begin(.trimEdit(part.edit)) { cancelDrag() } }
                            guard !drag.isCancelledDrag else { return }
                            trimEditChanged(part.edit, translation: value.translation.width, pointer: value.location)
                        }
                        .onEnded { _ in
                            defer { drag.finish() }
                            guard !drag.isCancelledDrag else { return }
                            if drag.kind == nil { return clickedTrimPart(part.edit) }
                            trimEditEnded(part.edit)
                        }
                )
        }
    }

    private func clickedTrimPart(_ edit: TrimEdit) {
        if SelectClick.current == .only { handlers.onPickEditPoint(edit) } else { clicked() }
    }

    /// A drag that makes `edit` moved `translation` sideways: previews it,
    /// here and in the row, and again as the timeline scrolls under it.
    func trimEditChanged(_ edit: TrimEdit, translation: CGFloat, pointer: CGPoint) {
        if let reason = handlers.trimEditRefusal(edit) { return RefusalNotice.shared.tell(reason) }
        if !isTrimming {
            isTrimming = true
            handlers.onDragging(true)
            // A ripple of the start leaves it where it is, with nothing to
            // scroll to.
            if edit != .ripple(.leading) { autoScroll?.begin() }
        }
        previewTrimEdit(edit, translation: translation, pointer: pointer)
        guard edit != .ripple(.leading) else { return }
        autoScroll?.track(pointerX: pointer.x) {
            if !drag.isCancelledDrag { previewTrimEdit(edit, translation: translation, pointer: pointer) }
        }
    }

    private func previewTrimEdit(_ edit: TrimEdit, translation: CGFloat, pointer: CGPoint) {
        let clip = model.clip
        let delta = timeDelta(translation + (edit == .ripple(.leading) ? 0 : autoScroll?.scrolled ?? 0))
        let snapped = snappedTrimEdit(edit, by: delta)
        sendSnapIndicator(snapped?.target)
        guard let result = handlers.resolveTrimEdit(edit, snapped?.delta ?? delta) else { return }
        let shown = result.clip(clip.id) ?? clip
        drag.trimMoved = result.moved
        showPreview(shown)
        sendTrimEditDraft(result, of: .trimEdit(edit))
        let stop = Self.footageStop(in: result, of: clip.id)
        if footageStop != stop { footageStop = stop }
        switch edit {
        // Its edge stays put: only the footage moves.
        case .ripple(.leading): readout?.showSlip(result.moved, pointer: pointer)
        case .ripple(.trailing), .roll(.trailing): readout?.show(CMTimeAdd(clip.endOffset, result.moved), from: clip.endOffset, pointer: pointer)
        case .roll(.leading), .slide: readout?.show(CMTimeAdd(clip.startOffset, result.moved), from: clip.startOffset, pointer: pointer)
        }
    }

    /// Where a drag of `edit` by `delta` snaps, if it does: the edge or cut
    /// it moves, or either end of a clip it slides. Where that already was
    /// isn't a place to snap to, as the edges beside it are there too.
    private func snappedTrimEdit(_ edit: TrimEdit, by delta: CMTime) -> (delta: CMTime, target: CMTime)? {
        let clip = model.clip
        let snapped: (delta: CMTime, target: CMTime)?
        switch edit {
        case .ripple(.leading):
            return nil
        case .slide:
            snapped = handlers.snapSpan(CMTimeAdd(clip.startOffset, delta), clip.placedDuration)
                .map { (CMTimeSubtract($0.start, clip.startOffset), $0.target) }
        case .ripple(.trailing), .roll:
            let origin = edit == .roll(.leading) ? clip.startOffset : clip.endOffset
            snapped = handlers.snapTime(CMTimeAdd(origin, delta)).map { (CMTimeSubtract($0, origin), $0) }
        }
        guard let snapped, CMTimeAbsoluteValue(snapped.delta) >= Timeline.abutmentTolerance else { return nil }
        return snapped
    }

    /// The end of this clip where an edit has run out of footage, its own
    /// or, across the cut there, the clip beside it's.
    static func footageStop(in result: TrimEditResult, of clipID: UUID) -> ClipEdge? {
        guard result.moved != .zero else { return nil }
        if let own = result.atFootageEnd.first(where: { $0.clipID == clipID }) { return own.edge }
        return result.atFootageEnd.first.map { $0.edge == .leading ? .trailing : .leading }
    }

    /// The button came up: makes the edit.
    func trimEditEnded(_ edit: TrimEdit) {
        autoScroll?.end()
        readout?.hide()
        sendSnapIndicator(nil)
        footageStop = nil
        if let moved = drag.trimMoved, moved != .zero {
            handlers.onTrimPreview(nil, .both)
            commitDrop {
                let made = handlers.onTrimEdit(edit, moved)
                // Refused, the clips beside it go back too. Made, the row
                // draws them as they were let go until the edit arrives.
                if !made { sendTrimEditDraft(nil, of: .trimEdit(edit)) }
                return made
            }
            drag.trimDraft = LastSent(nil)
        } else {
            sendTrimEditDraft(nil, of: .trimEdit(edit))
            endDrop()
        }
        drag.trimMoved = nil
        if isTrimming {
            isTrimming = false
            handlers.onDragging(false)
        }
    }

    /// Tells the row what the drag comes to, or that it was dropped.
    func sendTrimEditDraft(_ result: TrimEditResult?, of kind: ClipDragBook.Kind?) {
        guard case .trimEdit(let edit)? = kind else { return }
        if drag.trimDraft.changes(to: result.map { ClipDragBook.TrimToolDraft(edit: edit, moved: $0.moved) }) {
            handlers.onTrimEditDraft(edit, result)
        }
    }
}
