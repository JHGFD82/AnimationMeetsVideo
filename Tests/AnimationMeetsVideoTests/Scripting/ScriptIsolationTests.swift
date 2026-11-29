import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Scripts and console lines shared one process for the app's life, so
/// what one changed reached every later run of any project
/// (code-review-notes.md, F124). Decided (D10): each script run has a
/// process of its own, and each project's console one kept from line to
/// line. Needs a real interpreter: `AMV_PYTHON=<python3> swift test
/// --filter ScriptIsolation`.
@MainActor
@Suite(.serialized, .enabled(if: TestPython.interpreter != nil), .timeLimit(.minutes(2)))
struct ScriptIsolationTests {
    private func pythonHelper(freshEachRun: Bool) -> PythonHelper {
        let python = TestPython.interpreter!
        return PythonHelper(interpreter: { PythonInterpreter(executable: python, source: .development) }, freshEachRun: freshEachRun)
    }

    private let noCalls: @Sendable (HelperCall) async -> HelperReply = { .error(.value("No calls here: \($0.method)")) }

    @Test func eachScriptRunHasAProcessOfItsOwn() async throws {
        let helper = pythonHelper(freshEachRun: true)
        defer { Task { await helper.shutDown() } }
        func run(_ code: String) async throws -> String? {
            guard case .finished(let display) = try await helper.run(HelperRequest(kind: .line, code: code), output: { _ in }, answer: noCalls)
            else { return nil }
            return display
        }
        let first = try #require(try await run("import builtins, os\nbuiltins.left_behind = os.getpid()\nos.getpid()"))
        let second = try #require(try await run("import builtins, os\n(getattr(builtins, 'left_behind', None), os.getpid())"))
        #expect(second.hasPrefix("(None, "))
        #expect(second != "(None, \(first))")
    }

    private func target() -> ScriptTarget {
        let state = ProjectState(.empty)
        return ScriptTarget(
            projectState: state, history: ProjectHistory(project: state.value), packageURL: nil, sceneTracks: [:], window: ScriptWindowState()
        )
    }

    @Test func eachProjectsConsoleKeepsItsOwnNames() async throws {
        let scripts = pythonHelper(freshEachRun: true)
        let runner = ScriptRunner(helper: scripts, makeConsoleHelper: { self.pythonHelper(freshEachRun: false) }, transcript: ScriptTranscript())
        let a = target(), b = target()
        defer {
            runner.endConsole(of: a.projectState)
            runner.endConsole(of: b.projectState)
            Task { await scripts.shutDown() }
        }
        func line(_ code: String, on target: ScriptTarget) async -> ScriptRunner.Outcome {
            await runner.run(HelperRequest(kind: .line, code: code), named: "Console", on: target)
        }

        _ = await line("answer = 41", on: a)
        #expect(await line("answer + 1", on: a) == .finished(changed: false, display: "42"))
        // Another project's console doesn't see it.
        guard case .failed(let failure) = await line("answer", on: b) else {
            Issue.record("Another project's console saw the name")
            return
        }
        #expect(failure.exception == "NameError")
        // A script doesn't either.
        guard case .failed = await runner.run(HelperRequest(kind: .script, code: "answer"), named: "Script", on: a) else {
            Issue.record("A script saw the console's name")
            return
        }
        // Closing the project ends its console.
        runner.endConsole(of: a.projectState)
        guard case .failed = await line("answer", on: a) else {
            Issue.record("A closed project's console kept its names")
            return
        }
    }
}
