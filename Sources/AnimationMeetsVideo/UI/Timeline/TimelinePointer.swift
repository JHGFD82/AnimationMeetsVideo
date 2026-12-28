import AppKit
import SwiftUI

/// The pointer over a part of the timeline: which tool is out, and what a
/// press there would do. See docs/timeline.md, "Tools".
enum TimelinePointer: Hashable {
    /// The tool's own: the arrow with the tool's symbol by it, or for the
    /// blade the scissors.
    case tool(TimelineTool)
    /// Something a drag carries, and it being carried.
    case hand, closedHand
    /// What the tool does with a drag to the left or right: the resize
    /// arrows, with the tool's symbol under them but for the arrow tool.
    case sideways(TimelineTool)
    /// A side of a transition, which changes its length.
    case transitionLength

    /// Over a clip. The slip tool slides its footage and leaves it there;
    /// every other tool but the blade carries it.
    static func clip(_ tool: TimelineTool, isCarried: Bool) -> TimelinePointer {
        if isCarried, tool != .slip { return .closedHand }
        return switch tool {
        case .arrow: .hand
        case .slip: .sideways(.slip)
        case .blade, .retime, .loop: .tool(tool)
        }
    }

    /// The same object each time, the system's own cursors too: AppKit may
    /// make those anew each time they are asked for, and what is shown is
    /// told by comparing with it (`TimelinePointers`).
    @MainActor var cursor: NSCursor {
        switch self {
        case .tool(.arrow): Self.made(self) { .arrow }
        case .tool(.blade): Self.made(self) { HandleCursors.symbol(TimelineTool.blade.systemImage, pointSize: 15) }
        case .tool(let tool): Self.made(self) { HandleCursors.arrow(with: tool.systemImage) }
        case .hand: Self.made(self) { .openHand }
        case .closedHand: Self.made(self) { .closedHand }
        case .sideways(.arrow): Self.made(self) { .resizeLeftRight }
        case .sideways(let tool): Self.made(self) { HandleCursors.sideways(with: tool.systemImage) }
        case .transitionLength: Self.made(self) { HandleCursors.transitionLength }
        }
    }

    @MainActor private static var cache: [TimelinePointer: NSCursor] = [:]

    @MainActor private static func made(_ pointer: TimelinePointer, _ make: () -> NSCursor) -> NSCursor {
        if let cached = cache[pointer] { return cached }
        let cursor = make()
        cache[pointer] = cursor
        return cursor
    }
}

/// Shows the pointer of the topmost part of the timeline under it.
///
/// SwiftUI's `pointerStyle` changes the cursor only as the pointer goes from
/// one style to another. Anything else that set a cursor meanwhile (the
/// tools over the viewer, a designer opening) had the last word: the edges
/// of clips showed the plain arrow, and a crosshair set over the viewer
/// stayed on the timeline whatever tool was picked. This sets it at every
/// move, so whatever happened before, the next move puts it right.
@MainActor
final class TimelinePointers {
    static let shared = TimelinePointers()

    /// Which of the parts under the pointer has it, the last over the ones
    /// before, as they are drawn.
    enum Rank: Int {
        case track, clip, foot, loopPoint, edge, transition
    }

    private struct Part {
        var pointer: TimelinePointer?
        var rank: Rank
        /// When the pointer last moved over it.
        var seen: TimeInterval
    }

    /// How long a part keeps the pointer unheard of while it moves over
    /// others: the end of a hover can be lost to a designer opening.
    private static let patience: TimeInterval = 0.25

    private var parts: [AnyHashable: Part] = [:]
    /// The pointer last shown; nil while the timeline shows none.
    private(set) var shown: TimelinePointer?

    func moved(over id: AnyHashable, _ pointer: TimelinePointer?, _ rank: Rank, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        parts = parts.filter { time - $0.value.seen < Self.patience }
        parts[id] = Part(pointer: pointer, rank: rank, seen: time)
        show()
    }

    /// The part's pointer changed, with another tool or as it is picked up;
    /// shown at once if the pointer is over it.
    func changed(_ id: AnyHashable, to pointer: TimelinePointer?) {
        guard parts[id] != nil else { return }
        parts[id]?.pointer = pointer
        show()
    }

    func left(_ id: AnyHashable) {
        guard parts.removeValue(forKey: id) != nil else { return }
        show()
    }

    private func show() {
        // Option-dragging, the pointer has the plus of a copy until it ends.
        guard !CopyDragCursor.isShown else { return }
        let top = parts.values.filter { $0.pointer != nil }.max { $0.rank.rawValue < $1.rank.rawValue }?.pointer
        if let top {
            top.cursor.set()
        } else if let shown, NSCursor.current == shown.cursor {
            // Left as it is where another view has set its own already.
            NSCursor.arrow.set()
        }
        shown = top
    }
}

private struct TimelinePointerModifier: ViewModifier {
    let pointer: TimelinePointer?
    let rank: TimelinePointers.Rank
    @Namespace private var id

    func body(content: Content) -> some View {
        content
            .onContinuousHover { phase in
                switch phase {
                case .active: TimelinePointers.shared.moved(over: id, pointer, rank)
                case .ended: TimelinePointers.shared.left(id)
                }
            }
            .onChange(of: pointer) { _, pointer in TimelinePointers.shared.changed(id, to: pointer) }
            .onDisappear { TimelinePointers.shared.left(id) }
    }
}

extension View {
    /// The pointer over this part of the timeline, `rank` saying which part
    /// it is; nil for none of its own. Put after its `contentShape` and
    /// before its `offset`.
    func timelinePointer(_ pointer: TimelinePointer?, _ rank: TimelinePointers.Rank) -> some View {
        modifier(TimelinePointerModifier(pointer: pointer, rank: rank))
    }
}
