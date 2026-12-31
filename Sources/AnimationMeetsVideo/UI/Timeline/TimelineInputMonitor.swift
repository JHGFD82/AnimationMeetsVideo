import AppKit
import SwiftUI

/// Which way a pinch zooms: across (time) or up and down (layer height).
enum PinchAxis {
    case horizontal, vertical

    /// Up and down with Option or Shift held, otherwise across.
    init(flags: NSEvent.ModifierFlags) {
        self = flags.isDisjoint(with: [.option, .shift]) ? .horizontal : .vertical
    }
}

/// Pinch and scroll-wheel events over the view it backs, with the pointer's
/// x in that view, so the timeline can zoom about the pointer and scroll
/// itself sideways; and where the pointer moves over it, for skimming. Vertical scrolling is left for the scroll views of the
/// areas.
///
/// A pinch zooms time, or layer height with Option or Shift.
///
/// It doesn't ask where the fingers are (`allowedTouchTypes`): one view
/// that does has the system send every finger on the trackpad to the app
/// while its window is key, and AppKit looks through all of the window's
/// views for the one under them, about half a millisecond in the editor.
/// They couldn't be had this way either: a touch belongs to the view that
/// `hitTest` finds, which is never this one.
struct TimelineInputMonitor: EventMonitoring {
    /// Called with the factor to scale by, the axis, the pointer's x in
    /// this view and the pointer in window coordinates (top-left origin,
    /// as SwiftUI's global space).
    let onMagnify: (CGFloat, PinchAxis, CGFloat, CGPoint) -> Void
    /// Called with a sideways distance in points (positive scrolls later in
    /// time), and what kind of scroll it is, for an edge to know when to
    /// spring back. Return true to keep the event from scrolling anything
    /// else.
    let onScroll: (_ deltaX: CGFloat, _ deltaY: CGFloat, _ flags: NSEvent.ModifierFlags, _ x: CGFloat, _ phase: ScrollInputPhase) -> Bool
    /// Called when the fingers of a pinch lift.
    var onMagnifyEnded: () -> Void = {}
    /// Called with the pointer's x in this view as it moves over it, with
    /// no button down, and with nil when it leaves.
    var onHover: (CGFloat?) -> Void = { _ in }

    func update(_ view: MonitorView) {
        view.onMagnify = onMagnify
        view.onScroll = onScroll
        view.onMagnifyEnded = onMagnifyEnded
        view.onHover = onHover
    }

    /// In a draft card (Beat Match's waveform, the motion designer's
    /// lanes), the card's own scrolling and pinching are this view's;
    /// elsewhere, the block keeps them from it.
    final class MonitorView: EventMonitorView {
        var onMagnify: ((CGFloat, PinchAxis, CGFloat, CGPoint) -> Void)?
        var onScroll: ((CGFloat, CGFloat, NSEvent.ModifierFlags, CGFloat, ScrollInputPhase) -> Bool)?
        var onMagnifyEnded: (() -> Void)?
        var onHover: ((CGFloat?) -> Void)?
        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            // Has the window send mouse-moved events while the pointer is
            // over this view, and says when it leaves. Added once: with
            // `.inVisibleRect` AppKit keeps its rect to the visible one, so
            // it needs no `updateTrackingAreas`. Added only from there, the
            // timeline's monitor was left with none: AppKit never called it.
            addTrackingArea(NSTrackingArea(
                rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self
            ))
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override var pointerEvents: NSEvent.EventTypeMask { [.magnify, .scrollWheel, .mouseMoved] }

        /// The app going to the background, or the window losing the keys,
        /// end the hover: the tracking area is only live in the key
        /// window, so the pointer leaving after either is never heard, and
        /// a skim left on took the place of the playhead for Space.
        override func startedListening(in window: NSWindow) {
            observe(NSApplication.didResignActiveNotification) { [weak self] in self?.onHover?(nil) }
            observe(NSWindow.didResignKeyNotification, of: window) { [weak self] in self?.onHover?(nil) }
        }

        override func mouseExited(with event: NSEvent) {
            onHover?(nil)
        }

        override func hear(_ event: NSEvent, in window: NSWindow) -> Bool {
            // Scrolling and pinching go on beside a draft card, to look
            // along the timeline; hovering, which skims, doesn't, and the
            // card's own events are the card's.
            guard !WindowInputBlock.blocks(event, for: self) else {
                // Onto a popover over it, the scene splitter, the pointer
                // has left.
                if event.type == .mouseMoved, WindowInputBlock.isCovered(self, at: event.locationInWindow) { onHover?(nil) }
                return false
            }
            let point = location(of: event)
            guard bounds.contains(point) else {
                if event.type == .mouseMoved { onHover?(nil) }
                return false
            }
            switch event.type {
            case .mouseMoved:
                // Seen, never taken: the views under the pointer get it too.
                onHover?(point.x)
                return false
            case .magnify:
                onMagnify?(1 + event.magnification, PinchAxis(flags: event.modifierFlags), point.x, event.globalLocation ?? .zero)
                if event.phase == .ended || event.phase == .cancelled { onMagnifyEnded?() }
                return true
            case .scrollWheel:
                // A mouse wheel reports lines, not points.
                let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                return onScroll?(-event.scrollingDeltaX * scale, event.scrollingDeltaY * scale, flags, point.x, ScrollInputPhase(event)) ?? false
            default:
                return false
            }
        }
    }
}
