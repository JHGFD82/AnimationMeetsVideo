import AppKit
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// What made `FieldTextSelection` select a field's value on some clicks and
/// not on others, one case each, on plain fields (run with `UI_EVENTS=1`).
///
/// A real click can't be sent into a field here (see
/// `FieldTextSelectionTests.clickIntoField`), so what one does is done in
/// its place: the monitor is told of the press, the field starts being
/// edited, and the caret goes, or letters are selected, where it landed.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime, .timeLimit(.minutes(1)))
struct FieldFirstClickTests {
    /// A window with two fields, whose pointer is where the test says.
    @MainActor private final class Fields: NSWindow {
        let value = NSTextField(string: "-12.5"), other = NSTextField(string: "Name")
        var pointer = CGPoint.zero

        init() {
            super.init(contentRect: CGRect(x: 200, y: 200, width: 300, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
            isReleasedWhenClosed = false
            value.frame = CGRect(x: 10, y: 60, width: 120, height: 24)
            other.frame = CGRect(x: 10, y: 20, width: 120, height: 24)
            contentView?.addSubview(value)
            contentView?.addSubview(other)
            makeFirstResponder(nil)
        }

        override var canBecomeKey: Bool { true }
        override var mouseLocationOutsideOfEventStream: NSPoint { pointer }

        var selection: NSRange? { (firstResponder as? NSTextView)?.selectedRange() }

        /// Tells the monitor of a press at `point`.
        func press(at point: CGPoint, clickCount: Int = 1) {
            pointer = point
            guard let event = NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: windowNumber, context: nil, eventNumber: 0, clickCount: clickCount, pressure: 1
            ) else { return }
            FieldTextSelection.mouseDown(event)
        }

        /// What a click's tracking leaves selected.
        func select(_ location: Int, _ length: Int = 0) {
            (firstResponder as? NSTextView)?.setSelectedRange(NSRange(location: location, length: length))
        }
    }

    /// When a field started being edited, and when its value was selected.
    @MainActor private final class Times {
        var started: Double?, selected: Double?
    }

    private static let whole = NSRange(location: 0, length: 5)
    /// In the value's field.
    private let inValue = CGPoint(x: 40, y: 72)

    private func turn(_ seconds: Double = 0.02) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func withFields(_ body: (Fields) throws -> Void) rethrows {
        let window = Fields()
        window.orderFront(nil)
        FieldTextSelection.watch(window)
        defer {
            FieldTextSelection.unwatch(window)
            window.orderOut(nil)
        }
        try body(window)
    }

    /// Sheets and popovers go without closing, each in a window of its own,
    /// which can be given the place in memory of one that went before.
    @Test func everyWindowsFieldsAreSelectedAfterOthersHaveGone() {
        var missed = 0
        for _ in 0..<40 {
            autoreleasepool {
                let window = Fields()
                window.orderFront(nil)
                FieldTextSelection.watch(window)
                window.makeFirstResponder(window.value)
                window.select(2)
                turn()
                if window.selection != Self.whole { missed += 1 }
                window.makeFirstResponder(nil)
                window.orderOut(nil)
                turn()
            }
        }
        withKnownIssue { #expect(missed == 0) }
    }

    /// A field started by something other than an event, as SwiftUI starts
    /// one when it next draws, isn't left waiting for the next event.
    @Test func theSelectionDoesNotWaitForAnotherEvent() {
        withFields { window in
            var slowest = 0.0
            for _ in 0..<5 {
                window.makeFirstResponder(nil)
                turn()
                let times = Times()
                let token = NotificationCenter.default.addObserver(forName: NSTextView.didChangeSelectionNotification, object: nil, queue: nil) { _ in
                    MainActor.assumeIsolated {
                        if times.started != nil, times.selected == nil, window.selection == Self.whole { times.selected = ProcessInfo.processInfo.systemUptime }
                    }
                }
                let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, 0) { _, _ in
                    MainActor.assumeIsolated {
                        window.makeFirstResponder(window.value)
                        window.select(2)
                        times.started = ProcessInfo.processInfo.systemUptime
                    }
                }
                CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .defaultMode)
                turn(0.6)
                NotificationCenter.default.removeObserver(token)
                slowest = max(slowest, (times.selected ?? .infinity) - (times.started ?? 0))
            }
            withKnownIssue { #expect(slowest < 0.1) }
        }
    }

    /// Clicked, left with Tab and come back to with Shift-Tab, a field is
    /// one whose first click is still to come.
    @Test func aClickAfterTabHasBeenAwayAndBackSelects() {
        withFields { window in
            window.press(at: inValue)
            window.makeFirstResponder(window.value)
            turn()
            window.makeFirstResponder(window.other)
            turn()
            window.makeFirstResponder(window.value)
            turn()
            window.press(at: inValue)
            window.select(2)
            turn()
            withKnownIssue { #expect(window.selection == Self.whole) }
        }
    }

    /// The pointer moving a hair during a click selects the letter it
    /// crossed, which isn't a drag.
    @Test func aClickThatSlipsStillSelects() {
        withFields { window in
            window.press(at: inValue)
            window.makeFirstResponder(window.value)
            window.pointer.x += 2
            window.select(2, 1)
            turn()
            withKnownIssue { #expect(window.selection == Self.whole) }
        }
    }

    @Test func aDragAcrossAFieldKeepsWhatItSelected() {
        withFields { window in
            window.press(at: inValue)
            window.makeFirstResponder(window.value)
            window.pointer.x += 20
            window.select(1, 2)
            turn()
            #expect(window.selection == NSRange(location: 1, length: 2))
        }
    }

    /// A click on a value opens a field where it was. The next click is
    /// the field's second, whatever event the app was on as it opened.
    @Test func theClickAfterTheOneThatOpenedAValuePlacesTheCaret() {
        withFields { window in
            openValue(in: window)
            #expect(window.selection == Self.whole)
            window.press(at: inValue)
            window.select(2)
            turn()
            withKnownIssue { #expect(window.selection == NSRange(location: 2, length: 0)) }
        }
    }

    /// The second click of a double-click lands in the field the first
    /// opened, and would pick the digits without the minus sign.
    @Test func aDoubleClickOnAValueSelectsAllOfIt() {
        withFields { window in
            openValue(in: window)
            window.press(at: inValue, clickCount: 2)
            window.select(1, 4)
            turn()
            withKnownIssue { #expect(window.selection == Self.whole) }
        }
    }

    /// As a `NumericField` does: a click where there is no field, which
    /// puts one there.
    private func openValue(in window: Fields) {
        window.value.removeFromSuperview()
        window.press(at: inValue)
        window.contentView?.addSubview(window.value)
        window.makeFirstResponder(window.value)
        turn()
    }

    /// A double-click in a field picks a word as ever.
    @Test func aDoubleClickInAFieldBeingEditedKeepsTheWord() {
        withFields { window in
            window.press(at: inValue)
            window.makeFirstResponder(window.value)
            turn()
            window.press(at: inValue)
            window.select(2)
            turn()
            window.press(at: inValue, clickCount: 2)
            window.select(1, 4)
            turn()
            #expect(window.selection == NSRange(location: 1, length: 4))
        }
    }
}
}
