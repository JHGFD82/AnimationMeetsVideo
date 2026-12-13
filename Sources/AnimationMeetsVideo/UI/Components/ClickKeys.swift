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
                record.note(event.type, flags: event.modifierFlags, clickCount: event.clickCount, at: ProcessInfo.processInfo.systemUptime)
            }
            return event
        }
    }

    /// The keys the press being handled carried.
    static var current: NSEvent.ModifierFlags {
        record.keys(at: ProcessInfo.processInfo.systemUptime)
    }

    /// Which left press is the latest, counted from the first noted: for
    /// telling whether a click being heard began with a press something
    /// else took (`PressClaim`).
    static var pressNumber: Int { record.presses }

    /// The latest left press's click count: 2 for a double-click's second.
    static var clickCount: Int { record.clickCount }
}

/// The press something in a list took itself, as a clip's strip or title
/// does, so the list's own click, which picks nothing for a click off its
/// items, leaves it alone.
///
/// A tap on a list hears every click inside it, even one an AppKit view in
/// a row handled (`FilmstripMouseView`), and a tap that waits to rule out
/// a double-click is heard well after the row has acted: a click on a
/// clip picked it, and the list then dropped it again. The press is told
/// apart by its number (`ClickKeys.pressNumber`), not by time, so a slow
/// or busy Mac can't mistake one for another.
@MainActor
final class PressClaim {
    private var claimed: Int?

    /// Takes the press going down now.
    func claim() { claimed = ClickKeys.pressNumber }

    /// Whether the latest press was taken.
    var isClaimed: Bool { claimed == ClickKeys.pressNumber }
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
    /// How many left presses were noted.
    private(set) var presses = 0
    /// The last press's click count.
    private(set) var clickCount = 1
    /// When the button last came up, in seconds.
    private var releasedAt: TimeInterval = -.infinity

    /// Notes a left press or release at `now`.
    mutating func note(_ type: NSEvent.EventType, flags: NSEvent.ModifierFlags, clickCount: Int = 1, at now: TimeInterval) {
        switch type {
        case .leftMouseDown:
            pressed = flags.intersection(.deviceIndependentFlagsMask)
            self.clickCount = clickCount
            isDown = true
            presses += 1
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
