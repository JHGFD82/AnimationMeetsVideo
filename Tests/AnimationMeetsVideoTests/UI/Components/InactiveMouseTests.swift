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

    /// What another monitor asks says what becomes of the event after it.
    @Test func whatIsTakenIsKnownBeforeItIs() {
        var mouse = InactiveMouse(isActive: false)
        for type: NSEvent.EventType in [.scrollWheel, .leftMouseDown, .leftMouseDragged, .leftMouseUp] {
            #expect(mouse.takes(type, at: 11))
            #expect(mouse.answer(to: type, at: 11) != .passes)
        }
        mouse.isActive = true
        for type: NSEvent.EventType in [.scrollWheel, .leftMouseDown, .leftMouseDragged, .leftMouseUp] {
            #expect(!mouse.takes(type, at: 12))
            #expect(mouse.answer(to: type, at: 12) == .passes)
        }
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
        var isActive = false
        var broughtForward = 0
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

    /// Whichever of them the system calls first.
    @Test func aClickBehindAnotherAppReachesNeitherTheViewNorOtherMonitors() async throws {
        let seen = Seen()
        func watch() -> Any? {
            NSEvent.addPointerMonitor(matching: [.leftMouseDown, .leftMouseUp]) { event in
                seen.monitored += 1
                return event
            }
        }
        let earlier = watch()
        InactiveMouse.install(isActive: { seen.isActive }, comeForward: { _ in seen.broughtForward += 1 })
        let later = watch()
        defer {
            for monitor in [earlier, later].compactMap({ $0 }) { NSEvent.removeMonitor(monitor) }
            InactiveMouse.uninstall()
        }
        let harness = EventHarness(Probe(seen: seen), size: CGSize(width: 200, height: 200))
        try await harness.settle(200)

        try await harness.click(at: CGPoint(x: 100, y: 100))
        #expect(seen.presses == 0 && seen.monitored == 0 && seen.broughtForward == 1, "\(seen.presses) \(seen.monitored) \(seen.broughtForward)")

        seen.isActive = true
        try await harness.click(at: CGPoint(x: 100, y: 100))
        try await waitUntil("the click to be heard") { seen.presses == 1 }
        // Its press and its release, by each.
        #expect(seen.monitored == 4 && seen.broughtForward == 1, "\(seen.monitored) \(seen.broughtForward)")
    }

    /// The pointer's coming is told as its leaving is, since the system
    /// tells only windows the real pointer is over.
    @Test func leavingTheAppEndsWhatHovers() async throws {
        let seen = Seen()
        let harness = EventHarness(Probe(seen: seen), size: CGSize(width: 200, height: 200))
        try await harness.settle(200)
        let window = harness.window, middle = CGPoint(x: 100, y: 100)
        let areas = Self.hoverAreas(in: window.contentView)
        let entered = try #require(NSEvent.enterExitEvent(
            with: .mouseEntered, location: middle, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil
        ))
        let moved = try #require(NSEvent.mouseEvent(
            with: .mouseMoved, location: middle, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
        ))
        for owner in areas { owner.mouseEntered(with: entered) }
        for owner in areas { owner.mouseMoved(with: moved) }
        try await waitUntil("the view to be hovered, by \(areas.count) areas") { seen.isHovered }

        InactiveMouse.endHover(in: window)
        try await waitUntil("the hover to end") { !seen.isHovered }
    }

    private static func hoverAreas(in view: NSView?) -> [NSResponder] {
        guard let view else { return [] }
        return view.trackingAreas.compactMap { $0.owner as? NSResponder } + view.subviews.flatMap(hoverAreas)
    }
}
}
