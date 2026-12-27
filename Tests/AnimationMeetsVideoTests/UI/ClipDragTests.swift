import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// How a clip block's drags begin, end and are cancelled (`ClipDragBook`),
/// and how wide its trim handles are.
@MainActor
struct ClipDragTests {
    /// Switching from the slip tool back to the arrow still moves clips:
    /// the one drag gesture is on for both, and moves with the arrow.
    @Test func theArrowMovesClipsAfterTheSlipTool() {
        var tool = TimelineTool.slip
        #expect(ClipDragBook.Kind(tool: tool) == .slip)
        #expect(ClipDragBook.gestureMask(for: tool) == .all)
        tool = .arrow
        #expect(ClipDragBook.Kind(tool: tool) == .move)
        #expect(ClipDragBook.gestureMask(for: tool) == .all)
    }

    /// Between its edges the retime tool drags nothing: a move pushes the
    /// clips after it along, and a retime moves no other clip.
    @Test func theRetimeToolMovesNoClip() {
        #expect(ClipDragBook.Kind(tool: .retime) == nil)
        #expect(ClipDragBook.gestureMask(for: .retime) == .subviews)
    }

    /// A transition joining two clips covers both their edges, which the
    /// tools for edges reach through it.
    @Test func theToolsForEdgesReachThemUnderATransition() {
        for tool in TimelineTool.allCases {
            #expect(tool.reachesUnderTransitions == [.retime, .loop].contains(tool))
        }
    }

    /// The loop tool moves clips by their middle, as the arrow does; what
    /// an edge does is each tool's own.
    @Test func edgesDoWhatTheirToolDoes() {
        #expect(ClipDragBook.Kind(tool: .loop) == .move)
        #expect(ClipDragBook.Kind(edgeOf: .arrow) == .trim)
        #expect(ClipDragBook.Kind(edgeOf: .retime) == .retime)
        #expect(ClipDragBook.Kind(edgeOf: .loop) == .loop)
        for tool in TimelineTool.allCases {
            #expect((ClipDragBook.Kind(edgeOf: tool) != nil) == tool.dragsEdges)
        }
    }

    /// Off is `.subviews`, never `.none`, which would also switch off the
    /// gestures inside the block.
    @Test func theBladeSwitchesTheDragOffButNotTheGesturesInside() {
        #expect(ClipDragBook.Kind(tool: .blade) == nil)
        #expect(ClipDragBook.gestureMask(for: .blade) == .subviews)
        for tool in TimelineTool.allCases {
            #expect(ClipDragBook.gestureMask(for: tool) != .none)
        }
    }

    /// Only a nested timeline's clip watches for double-clicks; others
    /// switch it off with `.subviews`, never `.none`.
    @Test func onlyNestedClipsWatchForDoubleClicks() {
        #expect(ClipBlockView.doubleClickMask(opensNested: true) == .all)
        #expect(ClipBlockView.doubleClickMask(opensNested: false) == .subviews)
        #expect(ClipBlockView.doubleClickMask(opensNested: false) != .none)
    }

    @Test func aCancelledDragIgnoresTheRestUntilTheButtonComesUp() {
        // Counted from what else listens for Escape, which is the whole
        // process's (see `EscapableDragTests`).
        let others = DragEscape.listening
        let book = ClipDragBook()
        var escaped = 0
        book.begin(.move) { escaped += 1 }
        #expect(book.kind == .move)
        #expect(DragEscape.listening == others + 1)

        book.cancel()
        #expect(book.isCancelledDrag)
        #expect(book.kind == .move)
        #expect(DragEscape.listening == others)

        // The flag outlives the drag's end, so nothing it still reports
        // is taken for a new drag; a click, which never begins one, isn't
        // held back by it.
        book.finish()
        #expect(book.kind == nil)
        #expect(book.isCancelled)
        #expect(!book.isCancelledDrag)

        // The next drag clears it as it begins.
        book.begin(.trim) {}
        #expect(book.kind == .trim)
        #expect(!book.isCancelled)
        book.finish()
        #expect(DragEscape.listening == others)
        #expect(escaped == 0)
    }

    @Test func onlyChangesAreSentUp() {
        var sent = LastSent<CMTime?>(nil)
        let one = CMTime(value: 1, timescale: 1), two = CMTime(value: 2, timescale: 1)
        // Nothing was showing, so clearing it again sends nothing.
        let sends = [nil, one, one, two, nil, nil].map { sent.changes(to: $0) }
        #expect(sends == [false, true, false, true, true, false])
    }

    @Test func narrowClipsKeepTheirMiddleToMove() {
        #expect(ClipBlockView.trimHandleWidth(forClipWidth: 200) == ClipBlockView.trimHandleWidth)
        #expect(ClipBlockView.trimHandleWidth(forClipWidth: 24) == ClipBlockView.trimHandleWidth)
        #expect(ClipBlockView.trimHandleWidth(forClipWidth: 20) == 5)
        #expect(ClipBlockView.trimHandleWidth(forClipWidth: 4) == 2)
    }
}
