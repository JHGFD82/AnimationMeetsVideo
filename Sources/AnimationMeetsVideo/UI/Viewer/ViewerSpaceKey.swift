import AppKit
import SwiftUI

/// Space in the viewer's window (docs/viewer-handles.md, "Space"). It is
/// heard wherever the keys are in the window, ahead of any view's own use
/// of it, so it plays from the browser, the timeline or the panels alike;
/// it is left alone while text is typed, while a control reached with Tab
/// has the keys (Space presses it), while a view has claimed Space
/// (`KeyClaim`, as the Scene Splitter does) and behind a draft card.
///
/// `onDown` decides what it does, told whether the pointer is over this
/// view (where the window says it is now, not where an event last was):
/// plays at once (`.took`), becomes the hand for as long as it is held
/// (`.hold`), or goes on to the window (`.pass`). A hold ends with
/// `onHoldEnd`, told whether it was a tap: let go within `tapTime`. If the
/// window stops being the key window meanwhile, the hold ends then, not
/// a tap, since the key's release would never arrive.
struct ViewerSpaceKey: EventMonitoring {
    enum Take { case pass, took, hold }

    /// How long a press of Space may last and still be a tap, which plays,
    /// rather than a hold.
    static let tapTime: TimeInterval = 0.3

    let onDown: (_ pointerOver: Bool) -> Take
    let onHoldEnd: (_ wasTap: Bool) -> Void

    func update(_ view: MonitorView) {
        view.onDown = onDown
        view.onHoldEnd = onHoldEnd
    }

    final class MonitorView: EventMonitorView {
        var onDown: ((Bool) -> Take)?
        var onHoldEnd: ((Bool) -> Void)?
        /// Space went down here and hasn't come up: what it did.
        private var taken: Take?
        private var downAt = Date.distantPast

        override var events: NSEvent.EventTypeMask { [.keyDown, .keyUp] }

        override func startedListening(in window: NSWindow) {
            observe(NSWindow.didResignKeyNotification, of: window) { [weak self] in self?.release(wasTap: false) }
        }

        override func stoppedListening() { release(wasTap: false) }

        override func hear(_ event: NSEvent, in window: NSWindow) -> Bool {
            guard event.keyCode == 49 else { return false }
            switch event.type {
            case .keyDown:
                if taken != nil { return true }
                guard !event.isARepeat,
                      event.modifierFlags.isDisjoint(with: [.command, .control, .option]),
                      mayTakeKey(event), !event.isForFocusedControl,
                      let onDown
                else { return false }
                let take = onDown(isPointerOver)
                guard take != .pass else { return false }
                taken = take
                downAt = Date()
                return true
            case .keyUp:
                guard taken != nil else { return false }
                release(wasTap: Date().timeIntervalSince(downAt) < ViewerSpaceKey.tapTime)
                return true
            default:
                return false
            }
        }

        /// The pointer is over this view, which spans the picture's well.
        private var isPointerOver: Bool {
            guard let window, !isHiddenOrHasHiddenAncestor else { return false }
            return bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
        }

        /// Space is up, or can no longer be heard coming up.
        func release(wasTap: Bool) {
            guard let take = taken else { return }
            taken = nil
            if take == .hold { onHoldEnd?(wasTap) }
        }
    }
}
