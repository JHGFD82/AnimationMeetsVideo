import AppKit
import SwiftUI

/// The one view laid over the viewer's picture (see docs/viewer-handles.md,
/// "The canvas"). It covers the whole well, so what is on or past the
/// frame's edge can be reached, and is always there: it takes the pinch
/// and the scroll that zoom and move the picture, playing or not, and,
/// given `onPlay`, Space (`ViewerSpaceKey`): it plays from anywhere in the
/// window, and held with the pointer over the picture while paused it is
/// the hand, whatever the tool, which drags the picture in the well.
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
    /// Plays or pauses, as the play button does: false with nothing to
    /// play. Given, the canvas takes Space for its window.
    var onPlay: (() -> Bool)?

    @AppStorage(Preferences.snapping) private var snapping = true
    @Environment(\.displayScale) private var displayScale
    @Environment(ActivePanel.self) private var activePanel: ActivePanel?
    /// The pinch's magnification at its last step, which the next is
    /// measured from.
    @State private var pinched: CGFloat?
    /// Space is held over the picture: the canvas is the hand.
    @State private var isHandHeld = false
    /// Where the hand's drag was last, while it drags.
    @State private var handDrag: CGPoint?
    /// The hand has moved the picture since Space went down, so letting go
    /// doesn't play.
    @State private var handMoved = false

    /// A pinch or a scroll during a drag is ignored: the drag works in the
    /// frame's pixels as they were mapped when it began. So is one during
    /// a press of the pen.
    private var isDragging: Bool { handles.map { $0.state.drag != nil || $0.state.isPenPressed || $0.state.isBrushPressed || $0.state.isTracePressed || $0.state.isMaskPressed || $0.state.isShapePressed } ?? false }

    var body: some View {
        GeometryReader { proxy in
            let mapping = framing.mapping(frameSize: frameSize, wellSize: proxy.size, backingScale: displayScale)
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
                if let handles, let playback, handles.design?.view == .pattern {
                    // The finished pattern has the Offset's alone: its art
                    // isn't edited where it shows, by any tool.
                    PlayheadReader(playhead: handles.playhead) { time in
                        ViewerHandlesOverlay(
                            source: handles, mapping: mapping, time: time, playback: playback, framing: framing,
                            showsOtherPicture: showsOtherPicture
                        )
                    }
                } else if let handles, let playback {
                    // Under the tools, so a handle over a guide is the one
                    // a press takes (`ViewerHandlesOverlay.pressArea`).
                    GuidesOverlay(source: handles, mapping: mapping, playback: playback, showsOtherPicture: showsOtherPicture)
                    // Reads the playhead itself, so the panel doesn't.
                    PlayheadReader(playhead: handles.playhead) { time in
                        if let design = handles.design {
                            PatternOverlay(
                                design: design, source: handles, mapping: mapping, time: time, playback: playback,
                                showsOtherPicture: showsOtherPicture
                            )
                        }
                        // The pen draws its path whatever Show Handles says,
                        // in place of the handles.
                        if handles.state.tool == .pen {
                            PenOverlay(
                                source: handles, mapping: mapping, time: time, playback: playback,
                                showsOtherPicture: showsOtherPicture
                            )
                        } else if handles.state.tool == .shape {
                            ShapeDrawingOverlay(
                                source: handles, mapping: mapping, time: time, playback: playback,
                                showsOtherPicture: showsOtherPicture
                            )
                        } else if handles.state.tool == .trace {
                            TraceOverlay(
                                source: handles, mapping: mapping, time: time, playback: playback,
                                showsOtherPicture: showsOtherPicture
                            )
                        } else if handles.state.tool == .marquee || handles.state.tool == .lasso {
                            MaskDrawingOverlay(
                                source: handles, mapping: mapping, time: time, playback: playback,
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
                if let handles, let design = handles.design, !showsOtherPicture,
                   let pattern = handles.project.wrappedValue.timeline(id: handles.timelineID), design.showsAtRest(pattern) {
                    PatternRestBadge(design: design).frame(maxWidth: .infinity, alignment: .top)
                }
                if let handles, let playback, let point = handles.state.pointHandle {
                    PointHandleOverlay(handle: point, mapping: mapping, playback: playback, showsOtherPicture: showsOtherPicture)
                }
                if let handles, let playback, let pick = handles.state.colorPick {
                    ColorPickOverlay(state: handles.state, pick: pick, mapping: mapping, playback: playback, showsOtherPicture: showsOtherPicture)
                }
                // Over every tool, so a drag while Space is held is the
                // hand's.
                if isHandHeld { hand(mapping) }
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
            .background(KeyPressMonitor { zoomKey($0) || snapKey($0) || toolKey($0) })
            .background {
                if onPlay != nil {
                    ViewerSpaceKey(onDown: { spaceDown(overPicture: $0) }, onHoldEnd: { spaceUp(wasTap: $0) })
                }
            }
        }
    }

    // MARK: Space

    /// Space held over the picture is the hand while the timeline's picture
    /// is paused there and no press is under way; otherwise it plays at
    /// once. A press of the pen keeps it, to move its point.
    private func spaceDown(overPicture: Bool) -> ViewerSpaceKey.Take {
        guard let onPlay else { return .pass }
        if handles?.state.isPenPressed == true { return .pass }
        if overPicture, playback?.isPlaying != true, !showsOtherPicture, !isDragging {
            setHand(true)
            return .hold
        }
        return onPlay() ? .took : .pass
    }

    /// The hand ends; a tap that moved nothing plays, as Space anywhere
    /// else does.
    private func spaceUp(wasTap: Bool) {
        let plays = wasTap && !handMoved
        setHand(false)
        if plays { _ = onPlay?() }
    }

    private func setHand(_ held: Bool) {
        isHandHeld = held
        handDrag = nil
        handMoved = false
        if let state = handles?.state, state.isHandHeld != held { state.isHandHeld = held }
        (held ? HandleCursors.cursor(for: .hand) : NSCursor.arrow).set()
    }

    /// The hand: the picture follows the pointer, as a scroll moves it.
    private func hand(_ mapping: ViewerMapping) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let last = handDrag ?? value.startLocation
                        let delta = CGVector(dx: value.location.x - last.x, dy: value.location.y - last.y)
                        if delta.dx != 0 || delta.dy != 0 {
                            framing.apply((framing.current ?? mapping).scrolled(by: delta))
                            handMoved = true
                        }
                        if handDrag == nil { HandleCursors.cursor(for: .closedHand).set() }
                        handDrag = value.location
                    }
                    .onEnded { _ in
                        handDrag = nil
                        if isHandHeld { HandleCursors.cursor(for: .hand).set() }
                    }
            )
            .onContinuousHover { _ in
                HandleCursors.cursor(for: handDrag == nil ? .hand : .closedHand).set()
            }
            .accessibilityHidden(true)
    }

    /// N turns snapping on or off, whichever panel has the keys. The
    /// timeline takes it in its own window; this is for one with only a
    /// viewer.
    private func snapKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard handles != nil, flags.isDisjoint(with: [.command, .control, .option, .shift]), !DragEscape.isActive,
              event.charactersIgnoringModifiers?.lowercased() == "n"
        else { return false }
        snapping.toggle()
        return true
    }

    /// P picks the pen, ⇧S Shape, ⇧P Trace, ⇧M Marquee and ⇧O Lasso, and again puts
    /// the arrow back, while the viewer or the timeline has the keys (`KeyPressMonitor` leaves it alone
    /// while text is typed).
    private func toolKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard let state = handles?.state, flags.isDisjoint(with: [.command, .control, .option]),
              let tool = Self.tool(event.charactersIgnoringModifiers?.lowercased(), shift: flags.contains(.shift)),
              activePanel.map({ $0.current == .viewer || $0.current == .timeline }) ?? true
        else { return false }
        state.pick(state.tool == tool ? .arrow : tool)
        return true
    }

    private static func tool(_ key: String?, shift: Bool) -> ViewerTool? {
        switch (key, shift) {
        case ("p", false): .pen
        case ("p", true): .trace
        case ("s", true): .shape
        case ("m", true): .marquee
        case ("o", true): .lasso
        default: nil
        }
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
