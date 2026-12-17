import Dispatch
import os

/// Has the app's picture caches let go of what they hold when the system
/// warns that memory is low. Each is bounded by itself, but together they
/// can hold some gigabytes that could all be made again, which is better
/// given back than swapped to disk (F183 in docs/code-review-notes.md).
final class MemoryWatch: Sendable {
    static let shared = MemoryWatch()

    private struct Cache {
        weak var owner: AnyObject?
        var empty: @Sendable () -> Void
    }

    private let caches = OSAllocatedUnfairLock(uncheckedState: [Cache]())
    private let source: any DispatchSourceMemoryPressure

    init() {
        source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in self?.memoryIsLow() }
        source.resume()
    }

    deinit { source.cancel() }

    /// Calls `empty` on the main queue at each warning while `owner` lives.
    /// It must not hold `owner`.
    func add(_ owner: AnyObject, empty: @escaping @Sendable () -> Void) {
        caches.withLockUnchecked { caches in
            // An export has a cache of its own: those gone are dropped here.
            caches.removeAll { $0.owner == nil }
            caches.append(Cache(owner: owner, empty: empty))
        }
    }

    /// What a warning does, on the main queue. The caches are emptied
    /// outside the lock, since each takes its own.
    func memoryIsLow() {
        let living = caches.withLockUnchecked { caches in caches.filter { $0.owner != nil } }
        for cache in living { cache.empty() }
    }

    /// Whether a warning reaches `owner`.
    func watches(_ owner: AnyObject) -> Bool {
        caches.withLockUnchecked { caches in caches.contains { $0.owner === owner } }
    }
}
