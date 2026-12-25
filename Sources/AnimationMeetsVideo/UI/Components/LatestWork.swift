import Foundation
import Observation

/// Work off the main thread whose input may change faster than it is done,
/// as what is worked out of a frame does while playing: one at a time, and
/// when one ends, the input wanted by then. A task started again for every
/// change would never finish one.
@MainActor @Observable
final class LatestWork<Input: Equatable & Sendable, Output: Sendable> {
    /// What was worked out last; what it was of is `done`. It stays while
    /// the next is under way.
    private(set) var output: Output?
    @ObservationIgnored private(set) var done: Input?
    @ObservationIgnored private var wanted: Input?
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private let work: @Sendable (Input) -> Output

    init(_ work: @escaping @Sendable (Input) -> Output) {
        self.work = work
    }

    /// Asks for the output of `input`; nil lets the last one go.
    func want(_ input: Input?) {
        wanted = input
        guard let input else {
            output = nil
            done = nil
            return
        }
        guard !isRunning, input != done else { return }
        isRunning = true
        Task {
            // On a queue of its own rather than the pool of Swift's tasks,
            // which reading a file would hold (F159).
            let made = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async { [work] in continuation.resume(returning: work(input)) }
            }
            isRunning = false
            if wanted != nil {
                output = made
                done = input
            }
            if wanted != input { want(wanted) }
        }
    }
}
