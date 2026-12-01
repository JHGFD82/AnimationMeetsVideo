import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// How a drag that Escape cancels begins, is cancelled and ends
/// (`EscapableDrag`), with the key and the button stood in for. Each test
/// is synchronous, so none runs between another's steps. But the count of
/// drags taking Escape is the whole process's, and an event test's real
/// drag holds it up across its waits (a `LoopBar` drag in flight once
/// failed `theButtonComingUpStopsEscapeBeingTheDrags`), so each test
/// counts from what was listening when it began, and they run alone
/// among the event tests besides.
@MainActor
@Suite(.eventsOneAtATime) struct EscapableDragTests {
    @Test func escapeCancelsOnceAndTheRestIsIgnored() {
        let others = DragEscape.listening
        let drag = EscapableDrag()
        var cancels = 0
        #expect(drag.follow { cancels += 1 })
        #expect(drag.isRunning)
        #expect(DragEscape.listening == others + 1)
        drag.pressEscape()
        #expect(cancels == 1)
        // Escape is the timeline's again, though the button is down.
        #expect(DragEscape.listening == others)
        drag.pressEscape()
        #expect(cancels == 1)
        #expect(!drag.follow { cancels += 1 })
        #expect(!drag.end())
        #expect(!drag.isRunning)
    }

    @Test func aDragNotCancelledCommits() {
        let others = DragEscape.listening
        let drag = EscapableDrag()
        #expect(drag.follow {})
        #expect(drag.follow {})
        #expect(drag.end())
        #expect(DragEscape.listening == others)
    }

    @Test func aClickThatNeverMovedCommits() {
        #expect(EscapableDrag().end())
    }

    @Test func aCancelledDragWhoseEndIsLostDoesntHoldUpTheNext() {
        let drag = EscapableDrag()
        _ = drag.follow {}
        drag.pressEscape()
        // The button comes up, and the gesture's end is never heard.
        drag.releaseButton()
        var cancels = 0
        #expect(drag.follow { cancels += 1 })
        drag.pressEscape()
        #expect(cancels == 1)
        #expect(!drag.end())
    }

    @Test func aCancelledDragsEndHeardAfterTheButtonIsStillCancelled() {
        let drag = EscapableDrag()
        _ = drag.follow {}
        drag.pressEscape()
        drag.releaseButton()
        #expect(!drag.end())
    }

    @Test func theButtonComingUpStopsEscapeBeingTheDrags() {
        let others = DragEscape.listening
        let drag = EscapableDrag()
        _ = drag.follow {}
        drag.releaseButton()
        #expect(DragEscape.listening == others)
        #expect(drag.end())
    }
}
}
