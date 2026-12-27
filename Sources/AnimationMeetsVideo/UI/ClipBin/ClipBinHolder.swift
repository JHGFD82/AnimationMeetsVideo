import SwiftUI

/// Keeps the clip bin's drawer at the bottom of the panels over the
/// timeline, behind the bar that resizes it, from where it slides up
/// (docs/clip-bin.md).
///
/// Opened by a click on the bar it stays, and the panels make room for it.
/// A drag of media slides it out too, over the panels: moving them could
/// take away the row of the browser the drag came from, and the drag with
/// it. It goes back once the drag has ended elsewhere, or a moment after
/// the last clip was put in it, unless the pointer is on it.
struct ClipBinHolder<Drawer: View>: ViewModifier {
    /// Opened to stay.
    let isOpen: Bool
    /// Whether the editor has a bin now: not while a pattern is designed.
    let isOffered: Bool
    let height: CGFloat
    /// How many clips are in the bin.
    let count: Int
    /// Whether the bin takes any of what is dragged.
    let takes: ([MediaPiece]) -> Bool
    @ViewBuilder let drawer: () -> Drawer

    /// Slid out by a drag.
    @State private var isOut = false
    @State private var countAtOpening = 0
    @State private var closing: Task<Void, Never>?

    /// How long it stays after something was put in it, after the pointer
    /// left it, and after a drag that ended elsewhere.
    private static var afterDrop: Duration { .milliseconds(1500) }
    private static var afterLeaving: Duration { .milliseconds(600) }
    private static var afterDrag: Duration { .milliseconds(150) }

    /// Whether a drag under way wants it: of media it takes, once clear of
    /// where it began, or of its own clips, whose source it is.
    private var isWanted: Bool {
        let session = MediaDragSession.shared
        return session.isFromBin || (session.hasLeftStart && session.isDragging && takes(session.pieces))
    }

    private var staysOpen: Bool { isOpen && isOffered }
    private var isShown: Bool { isOffered && (isOpen || isOut) }

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            content
            if staysOpen { Color.clear.frame(height: height) }
        }
        .overlay(alignment: .bottom) {
            if isShown {
                drawer()
                    .frame(height: height)
                    .onHover(perform: hovered)
                    .transition(.move(edge: .bottom))
            }
        }
        .editorAnimation(Design.Motion.panel, value: isShown)
        .editorAnimation(Design.Motion.panel, value: staysOpen)
        .onChange(of: isWanted) { _, wanted in
            if wanted {
                closing?.cancel()
                countAtOpening = count
                isOut = true
            } else if isOut {
                close(after: count > countAtOpening ? Self.afterDrop : Self.afterDrag)
            }
        }
        .onChange(of: count) { old, new in
            if isOut, !isWanted, new > old { close(after: Self.afterDrop) }
        }
        // Opened to stay while it was out, or closed: it isn't out as well.
        .onChange(of: isOpen) { _, _ in
            closing?.cancel()
            isOut = false
        }
    }

    private func hovered(_ inside: Bool) {
        if inside {
            // Not a drag on its way over it to the timeline.
            if !isWanted { closing?.cancel() }
        } else if isOut, !isWanted {
            close(after: Self.afterLeaving)
        }
    }

    private func close(after delay: Duration) {
        closing?.cancel()
        closing = Task {
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { isOut = false }
        }
    }
}
