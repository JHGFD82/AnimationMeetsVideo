import Foundation
import os

/// Runs blocking media reads away from Swift's cooperative thread pool.
///
/// Reading an asset reader's next buffer (`OutputBuffers.next()`) blocks
/// its thread until the buffer is decoded, whichever call it is made
/// with: the async `Provider.next()` does too. The cooperative pool has only as many
/// threads as there are cores, so a few such reads at once can occupy all
/// of them and stall every other task in the process. With every thread
/// of the pool blocked, GCD starts no more threads for default-QoS and
/// lower work, which AVFoundation's own reading needs, so the reads stall
/// for good, and any other read in the process with them (measured,
/// `ConcurrentReadStallProbe`, code-review-notes.md F159). The reads run
/// on a dispatch queue of their own instead: 32 at once through it read
/// whole.
enum SampleReading {
    private static let queue = DispatchQueue(
        label: "AnimationMeetsVideo.sample-reading", qos: .utility, attributes: .concurrent
    )

    /// Runs `body` on the reading queue and returns its result. `body` gets
    /// a check that turns true once the calling task is cancelled, since
    /// `Task.isCancelled` means nothing on a dispatch thread; it should
    /// stop reading and throw `CancellationError` then.
    static func run<T: Sendable>(
        _ body: @escaping @Sendable (_ isCancelled: @Sendable () -> Bool) throws -> T
    ) async throws -> T {
        let flag = CancellationFlag()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    continuation.resume(with: Result { try body { flag.isSet } })
                }
            }
        } onCancel: {
            flag.set()
        }
    }

    /// `load`'s result, or nil if it throws, waited for on this thread:
    /// for synchronous code that needs an asset's tracks or properties,
    /// whose synchronous getters are deprecated. Only off Swift's
    /// cooperative pool, on a dispatch queue or thread of the caller's
    /// own: a thread of the pool waiting here holds the pool from the load
    /// it waits on. The result is handed over to this thread, to be used
    /// on it alone.
    static func waiting<T>(for load: @escaping @Sendable () async throws -> T) -> T? {
        let done = DispatchSemaphore(value: 0)
        let result = OSAllocatedUnfairLock(initialState: HandedOver<T?>(value: nil))
        Task.detached {
            let loaded = HandedOver(value: try? await load())
            result.withLock { $0 = loaded }
            done.signal()
        }
        done.wait()
        return result.withLock { $0 }.value
    }
}

private final class CancellationFlag: Sendable {
    private let lock = NSLock()
    private nonisolated(unsafe) var value = false

    var isSet: Bool { lock.withLock { value } }

    func set() { lock.withLock { value = true } }
}

/// Hands a value that isn't `Sendable`, such as an `AVAssetTrack`, to the
/// reading queue. Only for values that the sender stops using once handed
/// over, so that one thread touches them at a time.
struct HandedOver<Value>: @unchecked Sendable {
    let value: Value
}
