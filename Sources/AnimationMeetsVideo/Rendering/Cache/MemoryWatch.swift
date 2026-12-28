import Dispatch
import Foundation
import os

/// Has the app's picture caches let go of what they hold when memory runs
/// short. Each is bounded by itself, but together they can hold some
/// gigabytes that could all be made again, which is better given back than
/// swapped to disk (F183 in docs/code-review-notes.md).
///
/// In steps, rather than all at once (F243): a warning has each keep half
/// of what it may, what is nearest the playhead or used last; a second one
/// a quarter; and only a critical one nothing. The caches are held to that
/// share afterwards, and nothing is drawn or read ahead for `quietSeconds`,
/// or they would fill again at once and bring the next warning. The share
/// doubles for each `recoverySeconds` without a shortage.
final class MemoryWatch: Sendable {
    static let shared = MemoryWatch()

    /// What a cache is to let go of.
    enum Relief: Equatable, Sendable {
        /// What it holds past this share of its budget.
        case trim(to: Double)
        /// Everything.
        case empty
    }

    /// How long nothing is made ahead of being wanted after a warning.
    static let quietSeconds = 20.0
    /// How long without a shortage before the caches may hold twice as much.
    static let recoverySeconds = 60.0
    /// The least the caches are held to.
    static let smallestShare = 0.25

    private struct Cache {
        weak var owner: AnyObject?
        var relieve: @Sendable (Relief) -> Void
    }

    private struct State {
        var caches: [Cache] = []
        /// The share as of the last shortage, and when that was.
        var share = 1.0
        var shortAt = -Double.infinity
        var quietUntil = -Double.infinity
        /// Whether the system has warned and not yet said it is over.
        var isPressed = false
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    private let source: any DispatchSourceMemoryPressure
    private let now: @Sendable () -> Double

    init(now: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
        source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            self.pressureChanged(to: self.source.data)
        }
        source.resume()
    }

    deinit { source.cancel() }

    /// Calls `relieve` on the main queue at each shortage while `owner`
    /// lives. It must not hold `owner`.
    func add(_ owner: AnyObject, relieve: @escaping @Sendable (Relief) -> Void) {
        state.withLockUnchecked { state in
            // An export has a cache of its own: those gone are dropped here.
            state.caches.removeAll { $0.owner == nil }
            state.caches.append(Cache(owner: owner, relieve: relieve))
        }
    }

    /// The same for one that lets go of all it can at any shortage.
    func add(_ owner: AnyObject, empty: @escaping @Sendable () -> Void) {
        add(owner, relieve: { _ in empty() })
    }

    /// Whether a warning reaches `owner`.
    func watches(_ owner: AnyObject) -> Bool {
        state.withLockUnchecked { state in state.caches.contains { $0.owner === owner } }
    }

    // MARK: How much may be held

    /// The share of its budget each cache may hold now.
    var share: Double {
        let time = now()
        return state.withLockUnchecked { Self.share(of: $0, at: time) }
    }

    /// How many seconds to wait before making anything ahead of being
    /// wanted: 0 but for a while after a warning.
    var quietLeft: Double {
        let time = now()
        return state.withLockUnchecked { max(0, $0.quietUntil - time) }
    }

    private static func share(of state: State, at time: Double) -> Double {
        guard state.share < 1, !state.isPressed else { return state.share }
        let steps = ((time - state.shortAt) / recoverySeconds).rounded(.down).clamped(between: 0, and: 8)
        return min(1, state.share * pow(2, steps))
    }

    // MARK: Shortages, on the main queue

    /// What the system says of its memory.
    func pressureChanged(to event: DispatchSource.MemoryPressureEvent) {
        let time = now()
        let isShort = event.contains(.warning) || event.contains(.critical)
        state.withLockUnchecked { state in
            // Recovery is counted from when it is over.
            if state.isPressed, !isShort { state.shortAt = time }
            state.isPressed = isShort
        }
        if event.contains(.critical) {
            memoryIsLow()
        } else if event.contains(.warning) {
            memoryIsShort()
        }
    }

    /// What a warning does: half the share there was, down to the smallest.
    func memoryIsShort() {
        let time = now()
        let share = state.withLockUnchecked { state in
            state.share = max(Self.smallestShare, Self.share(of: state, at: time) / 2)
            state.shortAt = time
            state.quietUntil = time + Self.quietSeconds
            return state.share
        }
        relieve(.trim(to: share))
    }

    /// What a critical warning does: nothing is kept.
    func memoryIsLow() {
        let time = now()
        state.withLockUnchecked { state in
            state.share = Self.smallestShare
            state.shortAt = time
            state.quietUntil = time + Self.quietSeconds
        }
        relieve(.empty)
    }

    /// What the app holding too much itself does, before the system warns
    /// (`MemoryKeeper`): half the budgets for as long as it does. Said
    /// again and again meanwhile, it trims only the first time. What is
    /// made ahead goes on, within that.
    func appHoldsTooMuch() {
        let time = now()
        let trims = state.withLockUnchecked { state in
            let share = Self.share(of: state, at: time)
            state.share = min(share, 0.5)
            state.shortAt = time
            return share > 0.5
        }
        if trims { relieve(.trim(to: 0.5)) }
    }

    /// Has every cache still there let go of what `relief` says. Outside
    /// the lock, since each takes its own, and may ask for the share.
    func relieve(_ relief: Relief) {
        let living = state.withLockUnchecked { state in state.caches.filter { $0.owner != nil } }
        for cache in living { cache.relieve(relief) }
    }
}
