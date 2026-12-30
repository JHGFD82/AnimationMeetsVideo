import Foundation
import os

/// Runs async calls on the thread that waits for them, for synchronous
/// code that has only an async call to make: the call's jobs are queued
/// here, and `run` does them until it is done.
///
/// It needs no thread of Swift's cooperative pool, so it can't be held up
/// by one that is full, nor fill it, unless it is called there.
final class CallingThread: TaskExecutor {
    private let jobs = OSAllocatedUnfairLock(initialState: [UnownedJob]())
    private let queued = DispatchSemaphore(value: 0)

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        jobs.withLock { $0.append(job) }
        queued.signal()
    }

    /// What `body` returns or throws. One call at a time.
    func run<T: Sendable>(_ body: @escaping @Sendable () async throws -> T) throws -> T {
        let result = OSAllocatedUnfairLock<Result<T, any Error>?>(initialState: nil)
        Task.detached(executorPreference: self) {
            let ended: Result<T, any Error>
            do { ended = .success(try await body()) } catch { ended = .failure(error) }
            result.withLock { $0 = ended }
        }
        while true {
            queued.wait()
            let job = jobs.withLock { $0.removeFirst() }
            job.runSynchronously(on: asUnownedTaskExecutor())
            if let ended = result.withLock({ $0 }) { return try ended.get() }
        }
    }
}
