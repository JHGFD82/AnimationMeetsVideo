import CoreMedia
import Foundation

/// Hands a trim or retime drag from one clip block to its neighbour on the
/// same row.
///
/// Where two clips meet (or nearly), the trailing handle of the one and
/// the leading handle of the next lie over each other, and the press goes
/// to whichever block is on top: always the later clip. The press can't
/// say which clip was meant, so the drag's first sideways move does: a
/// move toward the neighbour hands it the drag, and it trims or retimes
/// its own facing edge from then on, with its own preview, snapping and
/// Escape, as if it had been pressed itself. The block pressed only
/// passes the moves and the release along.
@MainActor
final class EdgeDragRelay {
    /// What the block pressed passes to the neighbour it handed the drag to.
    enum Event {
        /// The pointer moved: `translation` sideways from the press, now
        /// at `location` in window coordinates.
        case changed(translation: CGFloat, location: CGPoint)
        /// The button came up.
        case ended
        /// The block pressed went away mid-drag, so no release will come.
        case abandoned
    }

    /// Takes a handed drag of an edge, answering whether it did: a locked
    /// clip, or one under a tool with no edge drags, refuses.
    typealias Receiver = (ClipEdge, Event) -> Bool

    private var receivers: [UUID: Receiver] = [:]
    /// The clip whose block was pressed for a drag it has handed on, until
    /// the drag ends. Its row keeps drawing it wherever it is: its gesture
    /// still feeds the drag, and is lost if the block is culled.
    private(set) var pressedClipID: UUID?

    /// The block of `clipID` takes drags handed to it with `receiver`, in
    /// place of any it gave before.
    func register(_ clipID: UUID, _ receiver: @escaping Receiver) {
        receivers[clipID] = receiver
    }

    func unregister(_ clipID: UUID) {
        receivers[clipID] = nil
    }

    /// Passes `event` for its `edge` from the block of `pressedID` to the
    /// block of `clipID`; false when there is none on the row (culled out
    /// of view) or it refused.
    @discardableResult
    func send(_ event: Event, edge: ClipEdge, from pressedID: UUID, to clipID: UUID) -> Bool {
        let taken = receivers[clipID]?(edge, event) ?? false
        switch event {
        case .changed: if taken { pressedClipID = pressedID }
        case .ended, .abandoned: if pressedClipID == pressedID { pressedClipID = nil }
        }
        return taken
    }

    /// The clip among `clips` whose facing edge shares the trim handle at
    /// `edge` of `clip`: one meeting it, or with a gap narrower than a
    /// handle at `pixelsPerSecond`. The nearest, if several.
    static func adjoining(
        _ clip: TimelineClip, at edge: ClipEdge, among clips: [TimelineClip],
        pixelsPerSecond: CGFloat, handleWidth: CGFloat = ClipBlockView.trimHandleWidth
    ) -> UUID? {
        let gaps: [(id: UUID, gap: Double)] = clips.compactMap { other -> (id: UUID, gap: Double)? in
            guard other.id != clip.id else { return nil }
            let gap = switch edge {
            case .leading: CMTimeSubtract(clip.startOffset, other.endOffset).seconds
            case .trailing: CMTimeSubtract(other.startOffset, clip.endOffset).seconds
            }
            return gap >= 0 && CGFloat(gap) * pixelsPerSecond < handleWidth ? (other.id, gap) : nil
        }
        return gaps.min { $0.gap < $1.gap }?.id
    }
}
