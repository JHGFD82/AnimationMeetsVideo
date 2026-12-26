import CoreMedia
import SwiftUI

/// What a clip block keeps about the drag in progress that it reads only
/// as the drag runs, not to draw: in a box, so that writing it on every
/// pointer move doesn't redraw the block.
@MainActor
final class ClipDragBook {
    /// What a drag of the block does.
    enum Kind: Equatable {
        /// `trim`, `retime` and `loop` are drags of an edge, by the tool.
        /// `loopPoint` is the loop tool's of a place two iterations meet.
        case move, slip, trim, retime, loop, loopPoint

        /// What dragging the block's middle does with `tool`; nil for the
        /// blade, which only clicks, and for the retime tool, which changes
        /// one clip and moves none: a drag begun beside an edge rather than
        /// on it moved the clip, and every one after it along with it. The
        /// loop tool changes only what the edges do.
        init?(tool: TimelineTool) {
            switch tool {
            case .arrow, .loop: self = .move
            case .slip: self = .slip
            case .blade, .retime: return nil
            }
        }

        /// What dragging an edge does with `tool`; nil for one whose edges
        /// aren't handles.
        init?(edgeOf tool: TimelineTool) {
            switch tool {
            case .arrow: self = .trim
            case .retime: self = .retime
            case .loop: self = .loop
            case .blade, .slip: return nil
            }
        }

        /// What it asks of the clip that the clip may refuse
        /// (`EditingProject.refusal`); nil for a move.
        var edit: ClipToolEdit? {
            switch self {
            case .move: nil
            case .slip: .slip
            case .trim: .trim
            case .retime: .retime
            case .loop, .loopPoint: .loop
            }
        }
    }

    /// Whether the block's drag gesture is on with `tool`. Off is
    /// `.subviews`, never `.none`: `.none` also switches off the gestures
    /// of the views inside the block, and once left a block's other drag
    /// gesture switching this one off, so clips couldn't be moved.
    static func gestureMask(for tool: TimelineTool) -> GestureMask {
        Kind(tool: tool) == nil ? .subviews : .all
    }

    /// The drag in progress, from its first move until the button comes
    /// up; nil between drags. Fixed when it begins, so changing tools
    /// during one doesn't turn a move into a slip.
    private(set) var kind: Kind?
    /// Escape cancelled the last drag. Cleared only when the next one
    /// begins, so nothing the cancelled one still reports, its end
    /// included, can be taken for a new drag.
    private(set) var isCancelled = false

    /// Whether the drag in progress was cancelled: its other moves, and
    /// its end, do nothing. A press that never became a drag (a click)
    /// isn't one.
    var isCancelledDrag: Bool { kind != nil && isCancelled }
    private var escape: DragEscape?
    /// How far a slip in progress moves the footage.
    var slipDelta: CMTime?
    /// The ID of the iteration an Arrow drag breaks off a looped clip, while
    /// it is only a preview.
    private(set) var pieceID = UUID()
    /// How long a loop point drag in progress makes each iteration.
    var iterationLength: CMTime?
    /// Which way a press on an edge first moved sideways, -1 or 1; nil
    /// until it does. It says which of two clips meeting there was meant
    /// (`EdgeDragRelay`), from the very first point, before the drag
    /// itself begins.
    var edgeDirection: CGFloat?
    /// The clip a press on an edge handed its drag to, and that clip's
    /// edge; nil while the block drags its own edge, or isn't dragging.
    var edgeHandedTo: (clipID: UUID, edge: ClipEdge)?

    /// What was last sent up to the timeline. Each of these sets state
    /// that every row reads, so sending the same again would redraw them
    /// all for nothing; a drag sends on every pointer move.
    var snap = LastSent<CMTime?>(nil)
    var movePreview = LastSent<ClipMovePreview?>(nil)
    var trimPreview = LastSent<TrimDraft?>(nil)
    var slipDraft = LastSent<SlipDraft?>(nil)
    /// Where the clips picked together are being moved.
    var groupMove = LastSent<GroupMovePreview?>(nil)

    /// A trim draft as sent: the clip, and which of its frames to show.
    struct TrimDraft: Equatable {
        var clip: TimelineClip
        var frames: TrimPreviewFrames
    }

    /// A slip draft as sent: the clip, or nil at the end with whether the
    /// slip is being committed.
    struct SlipDraft: Equatable {
        var clip: TimelineClip?
        var committing: Bool
    }

    /// A drag of `kind` began; Escape calls `onEscape` until it ends.
    func begin(_ kind: Kind, onEscape: @escaping () -> Void) {
        self.kind = kind
        pieceID = UUID()
        isCancelled = false
        escape?.end()
        escape = DragEscape(onEscape: onEscape)
    }

    /// Escape was pressed: the drag is over, though the button is still
    /// down.
    func cancel() {
        isCancelled = true
        escape?.end()
        escape = nil
    }

    /// The button came up.
    func finish() {
        kind = nil
        escape?.end()
        escape = nil
    }
}

/// The last value sent somewhere, to send only changes.
struct LastSent<Value: Equatable> {
    private var last: Value

    init(_ initial: Value) {
        last = initial
    }

    var value: Value { last }

    /// Whether `value` differs from the last sent, recording it if so.
    mutating func changes(to value: Value) -> Bool {
        guard value != last else { return false }
        last = value
        return true
    }
}
