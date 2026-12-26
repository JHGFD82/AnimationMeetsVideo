import AppKit
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// What the pointer may do to the app's windows while another app is the
/// active one (`InactiveMouse`).
@Suite struct InactiveMouseTests {
    @Test func whileActiveEverythingPasses() {
        var mouse = InactiveMouse(isActive: true, activatedAt: 10)
        for type: NSEvent.EventType in [.mouseMoved, .scrollWheel, .magnify, .leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown] {
            #expect(mouse.answer(to: type, at: 11) == .passes)
        }
    }

    @Test func behindAnotherAppNothingHoversOrScrolls() {
        var mouse = InactiveMouse(isActive: false)
        for type: NSEvent.EventType in [.mouseMoved, .mouseEntered, .cursorUpdate, .scrollWheel, .magnify] {
            #expect(mouse.answer(to: type, at: 11) == .taken)
        }
    }

    @Test func theClickThatBringsTheAppForwardDoesNothingElse() {
        var mouse = InactiveMouse(isActive: false)
        #expect(mouse.answer(to: .leftMouseDown, at: 11) == .activates)
        mouse.isActive = true
        mouse.activatedAt = 11.02
        // The rest of that click, then one of its own.
        #expect(mouse.answer(to: .leftMouseDragged, at: 11.1) == .taken)
        #expect(mouse.answer(to: .leftMouseUp, at: 11.2) == .taken)
        #expect(mouse.answer(to: .leftMouseDown, at: 11.5) == .passes)
        #expect(mouse.answer(to: .leftMouseUp, at: 11.6) == .passes)
    }

    /// The app may be active by the time the press that made it so comes.
    @Test func aPressMadeBeforeTheAppWasActiveOnlyBringsItForward() {
        var mouse = InactiveMouse(isActive: true, activatedAt: 11.02)
        #expect(mouse.answer(to: .leftMouseDown, at: 11) == .activates)
        #expect(mouse.answer(to: .leftMouseUp, at: 11.1) == .taken)
    }

    @Test func titleBarsAndDragsUnderWayGoOn() {
        var mouse = InactiveMouse(isActive: false)
        #expect(mouse.answer(to: .leftMouseDown, at: 11, isInContent: false) == .passes)
        #expect(mouse.answer(to: .leftMouseDragged, at: 11.1) == .passes)
        #expect(mouse.answer(to: .leftMouseUp, at: 11.2) == .passes)
        #expect(mouse.answer(to: .rightMouseDown, at: 12, button: 1) == .taken)
        #expect(mouse.answer(to: .rightMouseUp, at: 12.1, button: 1) == .taken)
    }
}

extension EventSuites {
/// The same, of a view in a window. Run with `UI_EVENTS=1`.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct InactiveMouseEventTests {
    @Observable final class Seen {
        var isHovered = false
        var presses = 0
        var monitored = 0
        @ObservationIgnored var mouse = InactiveMouse(isActive: false)
    }

    private struct Probe: View {
        let seen: Seen
        var body: some View {
            Color.gray
                .frame(width: 200, height: 200)
                .onHover { seen.isHovered = $0 }
                .onTapGesture { seen.presses += 1 }
        }
    }

    @Test func aClickBehindAnotherAppReachesNeitherTheViewNorOtherMonitors() async throws {
        let seen = Seen()
        // The app's is the first there is; a view's comes after it.
        let first = InactiveMouse.monitor { seen.mouse.answer(to: $0) == .passes ? .passes : .taken }
        let later = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            MainActor.assumeIsolated { seen.monitored += 1 }
            return event
        }
        defer {
            NSEvent.removeMonitor(first)
            if let later { NSEvent.removeMonitor(later) }
        }
        let harness = EventHarness(Probe(seen: seen), size: CGSize(width: 200, height: 200))
        try await harness.settle(200)

        try await harness.click(at: CGPoint(x: 100, y: 100))
        #expect(seen.presses == 0 && seen.monitored == 0)

        seen.mouse.isActive = true
        try await harness.click(at: CGPoint(x: 100, y: 100))
        try await waitUntil("the click to be heard") { seen.presses == 1 }
        #expect(seen.monitored == 1)
    }

    @Test func leavingTheAppEndsWhatHovers() async throws {
        let seen = Seen()
        let harness = EventHarness(Probe(seen: seen), size: CGSize(width: 200, height: 200))
        try await harness.settle(200)
        harness.mouse(.mouseMoved, at: CGPoint(x: 100, y: 100))
        try await waitUntil("the view to be hovered") { seen.isHovered }

        InactiveMouse.endHover(in: harness.window)
        try await waitUntil("the hover to end") { !seen.isHovered }
    }
}
}
