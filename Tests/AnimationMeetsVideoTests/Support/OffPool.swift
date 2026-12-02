import Foundation

/// Runs a test's blocking media reads off Swift's cooperative pool.
///
/// `copyNextSampleBuffer` blocks its thread until the next sample is
/// ready, and once every thread of the pool is blocked, AVFoundation's
/// reading gets no thread to finish on and every read in the process
/// stalls for good (F159 in docs/code-review-notes.md). The pool has one
/// thread per core, 8 on the smallest Mac supported, and the runner runs
/// up to 8 tests at once, so tests that read on the pool could fill it
/// (F160). `run` does the reading on a thread of its own while the
/// calling task waits, suspended, so it holds no thread of the pool.
///
/// The commit hook refuses a new `copyNextSampleBuffer` in a test outside
/// a `run` block, unless its line says why it reads on the pool
/// (`// on the pool: …`).
///
/// Keep `#expect` and `#require` out of `body`: off the test's task,
/// Swift Testing can't tell which test an issue belongs to. Return what
/// was read and check it after. Nor may `body` call a function declared
/// in a `@MainActor` test (a local `func`, or a closure stored in a
/// `let`): it is the main actor's, and Swift stops the process when it
/// runs on another thread. Collect what was read, and work on it after.
enum OffPool {
    /// Runs `body` on a new thread and returns what it returns. The caller
    /// is suspended until then, so `body` may use the caller's values as
    /// a synchronous call would; it must not touch actor-isolated state.
    /// Runs in the caller's isolation, so `body` needn't be `Sendable`;
    /// only the reading crosses to the thread.
    static func run<T>(isolation: isolated (any Actor)? = #isolation, _ body: () throws -> T) async throws -> T {
        try await withoutActuallyEscaping(body) { body in
            // Captured, so this closure runs in the caller's isolation too.
            _ = isolation
            // Handed to the thread by address, unchecked: the caller is
            // suspended until the thread is done with it, so one thread
            // uses it at a time. The thread takes `body` out and lets it go
            // before the caller resumes, as `withoutActuallyEscaping` checks.
            let address = Int(bitPattern: Unmanaged.passRetained(Work(body)).toOpaque())
            let result = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Handed<T>, any Error>) in
                let thread = Thread {
                    let work = Unmanaged<Work<T>>.fromOpaque(UnsafeRawPointer(bitPattern: address)!).takeRetainedValue()
                    let result = Result { Handed(value: try work.take()()) }
                    continuation.resume(with: result)
                }
                thread.qualityOfService = .userInitiated
                thread.start()
            }
            return result.value
        }
    }

    private final class Work<T> {
        private var body: (() throws -> T)?
        init(_ body: @escaping () throws -> T) { self.body = body }
        func take() -> () throws -> T {
            defer { body = nil }
            return body!
        }
    }

    /// A value crossing to the reading thread and back while its owner
    /// waits, so one thread uses it at a time.
    private struct Handed<Value>: @unchecked Sendable {
        let value: Value
    }
}
