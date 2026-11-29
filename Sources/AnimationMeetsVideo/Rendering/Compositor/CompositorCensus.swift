import Foundation
import os

/// The compositor's instances alive in the process, and what each has been
/// asked for and has finished (code-review-notes.md, F138).
///
/// AVFoundation makes one compositor for each pipeline it builds from a
/// video composition (a player item's, a reader output's, an export
/// session's, an image generator's) and lets it go when the pipeline is
/// torn down, so the live count is the number of composition pipelines
/// alive. A request started and not finished is one the compositor holds;
/// a pipeline stalled with none open was never asked for its next frame.
enum CompositorCensus {
    /// How a request was finished.
    enum Finish {
        case drawn, failed, cancelled
    }

    struct Entry: Sendable {
        /// The order it was made in, from 1, across the process.
        let serial: Int
        let made: ContinuousClock.Instant
        var started = 0
        var drawn = 0
        var failed = 0
        var cancelled = 0
        /// Calls to `cancelAllPendingVideoCompositionRequests`.
        var cancelAlls = 0

        var open: Int { started - drawn - failed - cancelled }
    }

    private struct State {
        var made = 0
        var live: [ObjectIdentifier: Entry] = [:]
        /// Requests over every instance, those let go included.
        var started = 0
        var finished = 0
    }

    private static let state = OSAllocatedUnfairLock(initialState: State())

    static func born(_ compositor: AnyObject) {
        let key = ObjectIdentifier(compositor)
        state.withLock {
            $0.made += 1
            $0.live[key] = Entry(serial: $0.made, made: .now)
        }
    }

    static func died(_ compositor: AnyObject) {
        let key = ObjectIdentifier(compositor)
        _ = state.withLock { $0.live.removeValue(forKey: key) }
    }

    static func started(_ compositor: AnyObject) {
        let key = ObjectIdentifier(compositor)
        state.withLock {
            $0.started += 1
            $0.live[key]?.started += 1
        }
    }

    static func finished(_ compositor: AnyObject, _ how: Finish) {
        let key = ObjectIdentifier(compositor)
        state.withLock {
            $0.finished += 1
            switch how {
            case .drawn: $0.live[key]?.drawn += 1
            case .failed: $0.live[key]?.failed += 1
            case .cancelled: $0.live[key]?.cancelled += 1
            }
        }
    }

    static func cancelledAll(_ compositor: AnyObject) {
        let key = ObjectIdentifier(compositor)
        state.withLock { $0.live[key]?.cancelAlls += 1 }
    }

    /// How many have been made in all and how many are alive.
    static var counts: (made: Int, live: Int) {
        state.withLock { ($0.made, $0.live.count) }
    }

    /// The live instances, oldest first.
    static var live: [Entry] {
        state.withLock { Array($0.live.values) }.sorted { $0.serial < $1.serial }
    }

    /// One line: the counts, then each live instance's age and requests.
    static func report() -> String {
        let (made, started, finished, entries) = state.withLock { ($0.made, $0.started, $0.finished, Array($0.live.values)) }
        let now = ContinuousClock.now
        let each = entries.sorted { $0.serial < $1.serial }.map { entry in
            let age = (now - entry.made).components.seconds
            return "#\(entry.serial) \(age)s started \(entry.started) drawn \(entry.drawn) failed \(entry.failed) "
                + "cancelled \(entry.cancelled) open \(entry.open) cancelAll \(entry.cancelAlls)"
        }
        return "compositors made \(made) live \(entries.count), requests started \(started) finished \(finished)" + (each.isEmpty ? "" : ": " + each.joined(separator: "; "))
    }
}
