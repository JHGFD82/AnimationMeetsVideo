import AppKit
import SwiftUI

/// The one view laid over the viewer's picture (see docs/viewer-handles.md,
/// "The canvas"). It covers the whole well, so what is on or past the
/// frame's edge can be reached, and is always there: it takes the pinch
/// and the scroll that zoom and move the picture, playing or not.
struct ViewerCanvas: View {
    let framing: ViewerFraming
    let frameSize: CGSize
    /// The timeline's player, whose playing hides the handles.
    var playback: PlaybackModel?
    /// What the handles edit; nil in a viewer that edits nothing.
    var handles: ViewerHandlesSource?
    /// The viewer shows something other than the timeline at the playhead
    /// (a browser skim, a trim preview), which hides the handles.
    var showsOtherPicture = false

    @Environment(\.displayScale) private var displayScale
    @Environment(ActivePanel.self) private var activePanel: ActivePanel?
    /// The pinch's magnification at its last step, which the next is
    /// measured from.
    @State private var pinched: CGFloat?

    /// A pinch or a scroll during a drag is ignored: the drag works in the
    /// frame's pixels as they were mapped when it began. So is one during
    /// a press of the pen.
    private var isDragging: Bool { handles.map { $0.state.drag != nil || $0.state.isPenPressed || $0.state.isBrushPressed } ?? false }

    var body: some View {
        // Read here, not only in the reader below, whose reads don't draw
        // the canvas again: a zoom or a scroll must, so the handles and the
        // pen map presses as the picture is now.
        let _ = (framing.zoom, framing.center)
        GeometryReader { proxy in
            let mapping = framing.mapping(frameSize: frameSize, wellSize: proxy.size, backingScale: displayScale)
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
                if let handles, let playback {
                    // Reads the playhead itself, so the panel doesn't.
                    PlayheadReader(playhead: handles.playhead) { time in
                        // The pen draws its path whatever Show Handles says,
                        // in place of the handles.
                        if handles.state.tool == .pen {
                            PenOverlay(
                                source: handles, mapping: mapping, time: time, playback: playback, framing: framing,
                                showsOtherPicture: showsOtherPicture
                            )
                        } else if handles.state.tool == .brush {
                            SubjectBrushOverlay(
                                source: handles, mapping: mapping, time: time, playback: playback,
                                showsOtherPicture: showsOtherPicture
                            )
                        } else {
                            ViewerHandlesOverlay(
                                source: handles, mapping: mapping, time: time, playback: playback, framing: framing,
                                showsOtherPicture: showsOtherPicture
                            )
                        }
                    }
                }
            }
            // On the canvas as a whole, so it works over the handles too.
            .simultaneousGesture(pinch(mapping))
            .background(ScrollWheelMonitor.bothAxes { delta, _ in
                guard !isDragging else { return true }
                // From the framing as it is now: a scroll's events can
                // come faster than this view is drawn again.
                framing.apply((framing.current ?? mapping).scrolled(by: delta))
                return true
            })
            .background(KeyPressMonitor { zoomKey($0) || toolKey($0) })
        }
    }

    /// P picks the pen, and P again puts the arrow back, while the viewer
    /// or the timeline has the keys (`KeyPressMonitor` leaves it alone
    /// while text is typed).
    private func toolKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard let state = handles?.state, flags.isDisjoint(with: [.command, .control, .option, .shift]),
              event.charactersIgnoringModifiers?.lowercased() == "p",
              activePanel.map({ $0.current == .viewer || $0.current == .timeline }) ?? true
        else { return false }
        state.pick(state.tool == .pen ? .arrow : .pen)
        return true
    }

    /// Two fingers zoom about where they began: the spot of the picture
    /// there stays there.
    private func pinch(_ mapping: ViewerMapping) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let factor = value.magnification / (pinched ?? 1)
                pinched = value.magnification
                guard factor.isFinite, factor > 0, !isDragging else { return }
                framing.apply((framing.current ?? mapping).zoomed(by: Double(factor), about: value.startLocation))
            }
            .onEnded { _ in pinched = nil }
    }

    /// The zoom keys: ⌘+ (and ⌘=), ⌘−, ⌘0 and ⇧⌘0, for the viewer in this
    /// window. The View menu lists them, but a window that isn't one of
    /// the app's scenes (the external display's) isn't reached by it, so
    /// the canvas takes them itself, before the menu, wherever it is.
    /// Left alone while text is typed (`KeyPressMonitor`).
    private func zoomKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let command = flags == .command
        let shiftCommand = flags == [.command, .shift]
        let key = event.keyCode
        // = (+ with Shift) and the keypad's +, -, 0.
        if key == 24 && (command || shiftCommand) || key == 69 && command {
            framing.zoomIn()
        } else if (key == 27 || key == 78) && command {
            framing.zoomOut()
        } else if (key == 29 || key == 82) && command {
            framing.fit()
        } else if (key == 29 || key == 82) && shiftCommand {
            framing.centerFrame()
        } else {
            return false
        }
        return true
    }
}
