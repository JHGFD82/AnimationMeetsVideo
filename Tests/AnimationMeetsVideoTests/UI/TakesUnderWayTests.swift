import AppKit
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Closing a window or a project, or quitting, finds the takes it would
/// end, asks, and keeps them (code-review-notes.md, F133). A take under way
/// was left in the temporary folder, nothing on those paths knowing of it.
/// The registry is app-wide: each test takes off what it adds.
@MainActor
@Suite(.serialized) struct TakesUnderWayTests {
    @Test func aWindowOrAProjectFindsOnlyItsOwnTakes() {
        let window = NSWindow(), other = NSWindow()
        let package = URL(filePath: "/tmp/amv-takes-\(UUID().uuidString)/Cut.amv", directoryHint: .isDirectory)
        let here = TakesUnderWay.began(window: window, packageURL: package) {}
        let elsewhere = TakesUnderWay.began(window: other, packageURL: nil) {}
        defer { TakesUnderWay.ended(here); TakesUnderWay.ended(elsewhere) }

        #expect(TakesUnderWay.recording(in: window).map(\.id) == [here.id])
        // The same package by another spelling.
        let spelled = package.appending(path: "Media/..", directoryHint: .isDirectory)
        #expect(TakesUnderWay.recording(packageURL: spelled).map(\.id) == [here.id])
        #expect(TakesUnderWay.recording(in: NSWindow(), packageURL: nil).isEmpty)
        #expect(Set(TakesUnderWay.anywhere.map(\.id)).isSuperset(of: [here.id, elsewhere.id]))

        TakesUnderWay.ended(here)
        #expect(TakesUnderWay.recording(in: window).isEmpty)
    }

    @Test func noTakesAskNothingAndAnAnswerIsKept() {
        var asked = 0
        #expect(TakesUnderWay.confirmStopping([], because: "Quitting") { _, _ in asked += 1; return false })
        #expect(asked == 0)

        let take = TakesUnderWay.began(window: nil, packageURL: nil) {}
        defer { TakesUnderWay.ended(take) }
        #expect(!TakesUnderWay.confirmStopping([take], because: "Quitting") { _, _ in false })
        #expect(TakesUnderWay.confirmStopping([take], because: "Quitting") { takes, reason in
            takes.count == 1 && reason == "Quitting"
        })
    }

    /// Closing waits for each take to be kept before the save question.
    @Test func stoppingWaitsForEachTakeToBeKept() async {
        var kept: [Int] = []
        let first = TakesUnderWay.began(window: nil, packageURL: nil) {
            try? await Task.sleep(for: .milliseconds(50)) // real time: a take that takes a while to be kept
            kept.append(1)
        }
        let second = TakesUnderWay.began(window: nil, packageURL: nil) { kept.append(2) }
        defer { TakesUnderWay.ended(first); TakesUnderWay.ended(second) }

        await TakesUnderWay.stopAndKeep([first, second])
        #expect(kept == [1, 2])
    }

    @Test func theQuestionSaysWhatHappensToTheTake() {
        let one = TakesUnderWay.stopText(count: 1, because: "Closing the project")
        #expect(one.message == "A take is recording")
        #expect(one.information == "Closing the project stops the take, and it is put on its timeline as Stop would.")
        #expect(TakesUnderWay.stopText(count: 2, because: "Quitting").message == "2 takes are recording")
    }
}
