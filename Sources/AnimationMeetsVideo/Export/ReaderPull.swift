import AVFoundation
import CoreMedia
import Foundation

/// Takes an asset reader's buffers on a thread of its own, so a read that
/// stops for good doesn't take its caller with it.
///
/// `copyNextSampleBuffer` now and then never returns (F138, F145, F166,
/// F249 in docs/code-review-notes.md), and cancelling the reader then
/// crashes in AVFoundation. So the caller waits here only as long as its
/// patience, or until its work is stopped, and leaves such a read behind:
/// its thread and reader stay as they are, and a new reader can start over.
///
/// Used from one thread, which calls `finish` when done with it.
final class ReaderPull: @unchecked Sendable {
    /// No buffer came in time.
    struct Stalled: Error {}

    typealias Copy = @Sendable (AVAssetReaderTrackOutput) -> CMSampleBuffer?

    /// How long a stopped caller still waits for a buffer under way before
    /// leaving it behind: most come at once, and the reader is then ended
    /// properly.
    private static let grace = Duration.seconds(1)

    private let reader: AVAssetReader
    private let patience: Duration
    private let asked = DispatchSemaphore(value: 0)
    private let answered = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    /// The output to read from next, or nil to end the thread, and what it
    /// gave, both under `lock`.
    private var output: AVAssetReaderTrackOutput?
    private var buffer: CMSampleBuffer?
    /// A read was left behind; the reader is no longer to be touched. The
    /// caller's thread only.
    private var isLeftBehind = false

    /// `copy` reads a buffer; tests stand in for a stalled one with it.
    init(_ reader: AVAssetReader, patience: Duration, copy: @escaping Copy) {
        self.reader = reader
        self.patience = patience
        let thread = Thread { [self] in
            while true {
                asked.wait()
                guard let output = lock.withLock({ self.output }) else { return }
                autoreleasepool {
                    let buffer = copy(output)
                    lock.withLock { self.buffer = buffer }
                }
                answered.signal()
            }
        }
        thread.name = "AnimationMeetsVideo.reader-pull"
        thread.qualityOfService = .utility
        thread.start()
    }

    /// The next buffer of `output`, nil at its end. Throws `Stalled` when
    /// none comes in time, or `CancellationError` when `isCancelled` says
    /// so meanwhile; after either, only `finish` may be called.
    func next(from output: AVAssetReaderTrackOutput, isCancelled: () -> Bool) throws -> CMSampleBuffer? {
        lock.withLock { self.output = output }
        asked.signal()
        // Not running while the Mac sleeps, which isn't a stall.
        let clock = SuspendingClock(), since = clock.now
        while answered.wait(timeout: .now() + .milliseconds(250)) == .timedOut {
            let waited = clock.now - since
            let isStopped = isCancelled()
            guard waited >= patience || isStopped && waited >= Self.grace else { continue }
            isLeftBehind = true
            if isStopped { throw CancellationError() }
            throw Stalled()
        }
        return lock.withLock {
            defer { buffer = nil }
            return buffer
        }
    }

    /// Ends the thread, at once or when a read left behind returns, and
    /// the reader unless one was.
    func finish() {
        lock.withLock { output = nil }
        asked.signal()
        if !isLeftBehind, reader.status == .reading { reader.cancelReading() }
    }
}
