import Foundation

/// A step that stays suspended until the test lets it finish.
final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [CheckedContinuation<Void, Never>] = []
    private var isOpen = false
    private(set) var arrivals = 0

    func wait() async {
        await withCheckedContinuation { continuation in
            let resume = lock.withLock { () -> Bool in
                arrivals += 1
                if !isOpen { continuations.append(continuation) }
                return isOpen
            }
            if resume { continuation.resume() }
        }
    }

    func open() {
        let pending = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            isOpen = true
            defer { continuations = [] }
            return continuations
        }
        pending.forEach { $0.resume() }
    }

    var arrived: Int { lock.withLock { arrivals } }
}
