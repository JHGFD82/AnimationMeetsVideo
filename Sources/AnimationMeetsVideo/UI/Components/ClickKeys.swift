import AppKit

/// The keys held at the press that began the click or drag being handled,
/// for `SelectClick.current`.
///
/// A SwiftUI tap is heard after the events that made it, so the keys held
/// when it is heard (`NSEvent.modifierFlags`) aren't the click's: Shift let
/// go just after the button made a Shift-click a plain one, and a key
/// pressed just after made a plain click a range or a toggle. The app's
/// current event isn't the click's either: it is the last one taken from
/// the queue, which may be a key pressed since, and events sent straight
/// to the app (`NSApp.sendEvent`, as the event tests do) don't change it.
/// Each left press's own keys are noted as it arrives instead.
@MainActor
enum ClickKeys {
    private static var monitor: Any?
    private static var record = PressRecord()

    /// Starts noting presses. Before the first, the app's or a test
    /// window's; safe to call again.
    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
            // Local monitors run on the main thread.
            nonisolated(unsafe) let event = event
            MainActor.assumeIsolated {
                record.note(event.type, flags: event.modifierFlags, at: ProcessInfo.processInfo.systemUptime)
            }
            return event
        }
    }

    /// The keys the press being handled carried.
    static var current: NSEvent.ModifierFlags {
        record.keys(at: ProcessInfo.processInfo.systemUptime)
    }
}

/// The last left press's keys, and whether its click is still being
/// handled (`ClickKeys`).
struct PressRecord {
    /// How long after the button comes up the press's keys are still the
    /// click's: a tap is heard after its release, later on a busy Mac.
    /// A selection asked for after that (from the keyboard, or an
    /// accessibility action) is a plain one.
    static let heardWithin: TimeInterval = 2

    private var pressed: NSEvent.ModifierFlags = []
    private var isDown = false
    /// When the button last came up, in seconds.
    private var releasedAt: TimeInterval = -.infinity

    /// Notes a left press or release at `now`.
    mutating func note(_ type: NSEvent.EventType, flags: NSEvent.ModifierFlags, at now: TimeInterval) {
        switch type {
        case .leftMouseDown:
            pressed = flags.intersection(.deviceIndependentFlagsMask)
            isDown = true
        case .leftMouseUp:
            isDown = false
            releasedAt = now
        default:
            break
        }
    }

    /// The keys the last press carried, while its button is down or just
    /// after; none once it is long over, or before any press.
    func keys(at now: TimeInterval) -> NSEvent.ModifierFlags {
        isDown || now - releasedAt < Self.heardWithin ? pressed : []
    }
}
