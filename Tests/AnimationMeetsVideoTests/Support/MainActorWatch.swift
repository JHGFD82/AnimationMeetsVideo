import Foundation
import Synchronization

/// Says on standard error when the main actor stops answering, for
/// `scripts/run-tests.sh` to report when a run hangs (code-review-notes.md,
/// F4: an event test kept the event lock 15 minutes while its own waits,
/// on the main actor, never ran out). One task asks the main actor for
/// nothing every second; another, off it, notices when no answer came.
/// Started by the first event test, only when `AMV_WATCH_MAIN_ACTOR` is
/// set, as the runner does.
enum MainActorWatch {
    private static let lastAnswer = Synchronization.Mutex(ContinuousClock.now)

    static let started: Void = {
        guard ProcessInfo.processInfo.environment["AMV_WATCH_MAIN_ACTOR"] != nil else { return }
        Task.detached {
            while true {
                await MainActor.run {}
                lastAnswer.withLock { $0 = .now }
                try? await Task.sleep(for: .seconds(1)) // real time: a watchdog: answers once a second
            }
        }
        Task.detached {
            var reported = 0
            while true {
                try? await Task.sleep(for: .seconds(1)) // real time: a watchdog: looks once a second
                let silent = Int((ContinuousClock.now - lastAnswer.withLock { $0 }) / .seconds(1))
                if silent >= 3, silent >= reported * 2 {
                    say("the main actor hasn't answered for \(silent) s")
                    reported = silent
                } else if silent < 3, reported > 0 {
                    say("the main actor answered again after \(reported) s or more")
                    reported = 0
                }
            }
        }
    }()

    private static func say(_ message: String) {
        FileHandle.standardError.write(Data("MainActorWatch: \(message)\n".utf8))
    }
}
