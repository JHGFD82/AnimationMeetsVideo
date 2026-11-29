import Foundation
import Testing

/// Runs each test of the suites it's on alone among them: one test at a
/// time across every suite using `EventHarness`, while the rest of the
/// tests still run in parallel.
///
/// `.serialized` only orders the tests inside one suite; Swift Testing
/// still runs suites side by side. Every event test is on the main actor
/// and waits between events (`EventHarness.settle`), so two suites' tests
/// would take turns there, each opening its own window, which takes the
/// key status and the events from the other's. Run one suite at a time
/// they always passed; run together, about half failed.
///
/// So it goes on every suite that makes a window key, posts events or
/// reads state a real drag holds (`DragEscape.isActive`), whether or not
/// it uses `EventHarness` or waits for `UI_EVENTS`: one that doesn't wait
/// for it still runs beside the event tests when they run.
struct EventsOneAtATime: SuiteTrait, TestTrait, TestScoping {
    /// Reaches each test in the suite, which is what the lock is taken for.
    var isRecursive: Bool { true }

    func provideScope(
        for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void
    ) async throws {
        // The suite itself, as distinct from its tests, runs nothing that
        // opens a window: only its tests wait for the lock.
        guard !test.isSuite else { return try await function() }
        MainActorWatch.started
        try await EventTestLock.shared.run(test.name, function)
    }
}

extension Trait where Self == EventsOneAtATime {
    /// See `EventsOneAtATime`.
    static var eventsOneAtATime: Self { EventsOneAtATime() }
}

/// A first-come, first-served lock that async work waits on without
/// holding a thread.
private actor EventTestLock {
    static let shared = EventTestLock()

    private var isHeld = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func run(_ name: String, _ body: @Sendable () async throws -> Void) async throws {
        await acquire()
        // Every waiting test has been reported started too, so a hang's
        // list of unfinished tests can't tell the holder from the tests
        // queued behind it; `scripts/run-tests.sh` reads the last of these
        // lines when a run hangs (code-review-notes.md, F4).
        say("\(name) holds the lock")
        do {
            try await body()
        } catch {
            say("\(name) let the lock go")
            release()
            throw error
        }
        say("\(name) let the lock go")
        release()
    }

    private func say(_ message: String) {
        FileHandle.standardError.write(Data("EventTestLock: \(message)\n".utf8))
    }

    private func acquire() async {
        guard isHeld else {
            isHeld = true
            return
        }
        // Handed the lock straight from `release`, so it stays held.
        await withCheckedContinuation { waiting.append($0) }
    }

    private func release() {
        if waiting.isEmpty {
            isHeld = false
        } else {
            waiting.removeFirst().resume()
        }
    }
}
