import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// How a clip block's drags begin, end and are cancelled (`ClipDragBook`),
/// and how wide its trim handles are.
@MainActor
struct ClipDragTests {
    /// Switching from the trim tool back to the arrow still moves clips:
    /// the one drag gesture is on for both, and moves with the arrow.
    @Test func theArrowMovesClipsAfterTheTrimTool() {
        var tool = TimelineTool.trim
        #expect(ClipDragBook.Kind(tool: tool) == .slip)
        #expect(ClipDragBook.Kind(tool: tool, isSliding: true) == .trimEdit(.slide))
        #expect(ClipDragBook.gestureMask(for: tool) == .all)
        tool = .arrow
        #expect(ClipDragBook.Kind(tool: tool) == .move)
        // An Option-drag with it copies, as ever.
        #expect(ClipDragBook.Kind(tool: tool, isSliding: true) == .move)
        #expect(ClipDragBook.gestureMask(for: tool) == .all)
    }

    /// Between its edges the retime tool moves clips, as the arrow does.
    @Test func theRetimeToolMovesClips() {
        #expect(ClipDragBook.Kind(tool: .retime) == .move)
        #expect(ClipDragBook.gestureMask(for: .retime) == .all)
    }

    /// A transition joining two clips covers both their edges, which the
    /// tools for edges reach through it.
    @Test func theToolsForEdgesReachThemUnderATransition() {
        for tool in TimelineTool.allCases {
            #expect(tool.reachesUnderTransitions == [.trim, .retime, .loop].contains(tool))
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

    /// Only the arrow and the retime tool watch for double-clicks; the
    /// others switch it off with `.subviews`, never `.none`.
    @Test func onlyTheToolsThatOpenDesignersWatchForDoubleClicks() {
        for tool in TimelineTool.allCases {
            let watches = tool == .arrow || tool == .retime
            #expect(ClipBlockView.doubleClickMask(for: tool) == (watches ? .all : .subviews))
        }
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
