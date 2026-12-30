import AVFoundation
import CoreMedia
import Foundation
import os

/// An asset reader output's buffers, one after another, read on the thread
/// that asks for them.
///
/// `AVAssetReaderOutput.Provider.next()` is written as an async call but
/// blocks the thread it runs on until the next buffer is decoded, as
/// `copyNextSampleBuffer()` did: awaited on Swift's cooperative pool, as
/// many reads at once as the pool has threads stopped every one of them
/// for good (F159 and F252 in docs/code-review-notes.md). Here it runs on
/// the calling thread and nowhere else, so whoever reads chooses the
/// thread, may leave one that never returns behind (`ReaderPull`,
/// `MixReading`), and holds none of the pool's. Call it on
/// `SampleReading`'s queue, or a queue or thread of your own.
///
/// Used by one thread at a time.
final class OutputBuffers {
    typealias Provider = AVAssetReaderOutput.Provider<CMReadySampleBuffer<CMSampleBuffer.DynamicContent>>

    private let provider: HandedOver<Provider>
    private let thread = CallingThread()

    /// Adds `output` to `reader`, which mustn't have started.
    init(of output: AVAssetReaderOutput, from reader: AVAssetReader) {
        provider = HandedOver(value: reader.outputProvider(for: output))
    }

    /// The next buffer, blocking until it is decoded; nil when there are no
    /// more, whether because the end was reached or because reading stopped,
    /// which the reader's `status` and `error` tell apart. Not to be written
    /// to: the reader may still use its memory.
    func next() -> CMSampleBuffer? {
        let provider = provider
        return thread.run {
            guard let ready = try? await provider.value.next() else { return HandedOver<CMSampleBuffer?>(value: nil) }
            return ready.withUnsafeSampleBuffer { HandedOver<CMSampleBuffer?>(value: $0) }
        }.value
    }
}

/// Runs an async call on the thread that waits for it: the call's jobs are
/// queued here, and `run` does them until it is done.
private final class CallingThread: TaskExecutor {
    private let jobs = OSAllocatedUnfairLock(initialState: [UnownedJob]())
    private let queued = DispatchSemaphore(value: 0)

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        jobs.withLock { $0.append(job) }
        queued.signal()
    }

    /// `body`'s result. One call at a time.
    func run<T: Sendable>(_ body: @escaping @Sendable () async -> T) -> T {
        let result = OSAllocatedUnfairLock<T?>(initialState: nil)
        Task.detached(executorPreference: self) {
            let value = await body()
            result.withLock { $0 = value }
        }
        while true {
            queued.wait()
            let job = jobs.withLock { $0.removeFirst() }
            job.runSynchronously(on: asUnownedTaskExecutor())
            if let value = result.withLock({ $0 }) { return value }
        }
    }
}
