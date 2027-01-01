import AppKit
import SwiftUI
@testable import AnimationMeetsVideo

/// A view in a real, key window, driven by mouse and key events sent
/// through the app as the system would, so gestures, event monitors and
/// Escape behave as they do in the editor. Opening a key window takes
/// the focus, so tests using it run only with `UI_EVENTS` set:
/// `UI_EVENTS=1 swift test --filter <suite>`.
@MainActor
final class EventHarness {
    nonisolated static var isEnabled: Bool { ProcessInfo.processInfo.environment["UI_EVENTS"] != nil }

    let window: NSWindow

    /// Drives a tool's real panel, including its hosting environment and
    /// window event monitors, instead of wrapping its view in a new host.
    init(window: NSWindow) {
        self.window = window
        _ = NSApplication.shared
        ClickKeys.install()
        NSApp.setActivationPolicy(.accessory)
        window.makeKeyAndOrderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
    }

    /// `hearsScrolledTaps` is for SwiftUI taps inside a `ScrollView`, which
    /// are lost otherwise (see `FirstMouseHostingView`).
    init(_ view: some View, size: CGSize, hearsScrolledTaps: Bool = false) {
        let host = FirstMouseHostingView(rootView: AnyView(view.frame(width: size.width, height: size.height, alignment: .topLeading)))
        host.frame = CGRect(origin: .zero, size: size)
        host.hearsScrolledTaps = hearsScrolledTaps
        window = KeyableWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        _ = NSApplication.shared
        // Clicks pick by the keys at their press, as in the app.
        ClickKeys.install()
        NSApp.setActivationPolicy(.accessory)
        window.setFrameOrigin(CGPoint(x: 200, y: 200))
        window.makeKeyAndOrderFront(nil)
        host.layoutSubtreeIfNeeded()
    }

    deinit {
        MainActor.assumeIsolated { window.orderOut(nil) }
    }

    /// Sends a mouse event at `point`, in the view's top-left coordinates;
    /// `clickCount` 2 for a double-click's second press and release.
    func mouse(_ type: NSEvent.EventType, at point: CGPoint, flags: NSEvent.ModifierFlags = [], clickCount: Int = 1) {
        guard let content = window.contentView else { return }
        let location = content.convert(CGPoint(x: point.x, y: content.isFlipped ? point.y : content.bounds.height - point.y), to: nil)
        guard let event = NSEvent.mouseEvent(
            with: type, location: location, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clickCount, pressure: type == .leftMouseUp ? 0 : 1
        ) else { return }
        (window as? KeyableWindow)?.pointer = location
        NSApp.sendEvent(event)
    }

    /// A key going down, or with `.keyUp` coming up.
    func key(code: UInt16, characters: String, flags: NSEvent.ModifierFlags = [], type: NSEvent.EventType = .keyDown) {
        guard let event = NSEvent.keyEvent(
            with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: false, keyCode: code
        ) else { return }
        NSApp.sendEvent(event)
    }

    /// Scrolls by `delta` points at `point`, as two fingers do.
    func scroll(by delta: CGVector, at point: CGPoint) {
        guard let content = window.contentView else { return }
        let place = content.convert(CGPoint(x: point.x, y: content.isFlipped ? point.y : content.bounds.height - point.y), to: nil)
        (window as? KeyableWindow)?.pointer = place
        for (phase, moved) in [(NSEvent.Phase.began, delta), (.ended, .zero)] {
            NSApp.sendEvent(ScrollEvent(by: moved, phase: phase, at: place, in: window))
        }
    }

    /// Pinches at `point`, each step of `steps` a magnification on from the
    /// one before.
    func pinch(by steps: [Double], at point: CGPoint) async throws {
        pinch(0, phase: 1, at: point)
        for step in steps {
            pinch(step, phase: 2, at: point)
            try await settle(30)
        }
        pinch(0, phase: 4, at: point)
        try await settle(100)
    }

    /// One of a pinch's events, as the system makes them: a gesture event
    /// (type 29) of a zoom (8, in field 110) by an amount (113) in a phase
    /// (132: 1 began, 2 changed, 4 ended), for a window (51). AppKit has no
    /// way to make one.
    private func pinch(_ amount: Double, phase: Int64, at point: CGPoint) {
        guard let content = window.contentView, let screen = NSScreen.screens.first, let event = CGEvent(source: nil),
              let gesture = CGEventType(rawValue: 29), let kind = CGEventField(rawValue: 110), let by = CGEventField(rawValue: 113),
              let step = CGEventField(rawValue: 132), let aim = CGEventField(rawValue: 51)
        else { return }
        let place = content.convert(CGPoint(x: point.x, y: content.isFlipped ? point.y : content.bounds.height - point.y), to: nil)
        let onScreen = window.convertPoint(toScreen: place)
        event.type = gesture
        event.setIntegerValueField(kind, value: 8)
        event.setDoubleValueField(by, value: amount)
        event.setIntegerValueField(step, value: phase)
        event.setIntegerValueField(aim, value: Int64(window.windowNumber))
        event.location = CGPoint(x: onScreen.x, y: screen.frame.maxY - onScreen.y)
        event.timestamp = CGEventTimestamp(ProcessInfo.processInfo.systemUptime * 1e9)
        // Its place in the window goes apart, from the top left, by a call
        // CoreGraphics has and doesn't list; without it the event is off
        // the window.
        typealias SetPlace = @convention(c) (CGEvent, CGPoint) -> Void
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation") {
            unsafeBitCast(symbol, to: SetPlace.self)(event, CGPoint(x: place.x, y: window.frame.height - place.y))
        }
        (window as? KeyableWindow)?.pointer = place
        if let made = NSEvent(cgEvent: event) { NSApp.sendEvent(made) }
    }

    func escape() { key(code: 53, characters: "\u{1b}") }

    /// What the window was sent so far, for a wait's message: a click
    /// that wasn't heard either never reached the view or was dropped by
    /// it (F5). Only for a harness that made its own window.
    var delivered: String {
        guard let window = window as? KeyableWindow else { return "a window the harness didn't make" }
        return "\(window.presses) presses and \(window.releases) releases sent to the window; at the last press \(window.atPress); the last release \(window.atRelease)"
    }

    /// Writes the window's picture as `name`.png beside the run's logs
    /// (`LOG_DIR`, which `scripts/run-tests.sh` is given), if there are any:
    /// for a click that misses on CI, which nobody can look at.
    func keepPicture(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["LOG_DIR"], let host = window.contentView,
              let picture = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: picture)
        try? picture.representation(using: .png, properties: [:])?.write(to: URL(filePath: folder).appending(path: "\(name).png"))
    }

    /// `hearsScrolledTaps` from here on, for a window whose AppKit views
    /// were to be found first; off again for the pointer to find them.
    func hearScrolledTaps(_ hears: Bool = true) { (window.contentView as? FirstMouseHostingView)?.hearsScrolledTaps = hears }

    /// What takes a press at `point`, in the view's top-left coordinates.
    func view(at point: CGPoint) -> NSView? {
        guard let content = window.contentView, let frame = content.superview else { return nil }
        return content.hitTest(content.convert(CGPoint(x: point.x, y: content.isFlipped ? point.y : content.bounds.height - point.y), to: frame))
    }

    /// Lets the main actor run: SwiftUI handles events and updates in turns.
    func settle(_ milliseconds: Int = 60) async throws {
        try await Task.sleep(for: .milliseconds(milliseconds)) // real time: SwiftUI handles events and updates in turns, with nothing to wait on
    }

    /// A click: the press and the release one after the other, as an app
    /// busy when they came takes them from its queue. SwiftUI times a tap
    /// from the press by the clock, not the events' timestamps, and takes
    /// one held about a second for no tap; a wait between the two let
    /// other tests' work on the main actor run with the button down, and
    /// clicks went unheard in whole-suite runs (code-review-notes.md, F5).
    func click(at point: CGPoint, flags: NSEvent.ModifierFlags = []) async throws {
        mouse(.leftMouseDown, at: point, flags: flags)
        mouse(.leftMouseUp, at: point, flags: flags)
        try await settle(250)
    }

    /// Two clicks, each sent as `click` sends one.
    func doubleClick(at point: CGPoint) async throws {
        mouse(.leftMouseDown, at: point)
        mouse(.leftMouseUp, at: point)
        try await settle()
        mouse(.leftMouseDown, at: point, clickCount: 2)
        mouse(.leftMouseUp, at: point, clickCount: 2)
        try await settle(250)
    }

    /// Presses at `from` and drags to `to` in `steps`, leaving the button
    /// down; `flags` are the modifiers held all the way.
    func press(at from: CGPoint, dragTo to: CGPoint, steps: Int = 8, flags: NSEvent.ModifierFlags = []) async throws {
        mouse(.leftMouseDown, at: from, flags: flags)
        try await settle()
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            mouse(.leftMouseDragged, at: CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t), flags: flags)
            try await settle(30)
        }
    }
}

/// A trackpad's scroll, saying of itself what the system's would.
private final class ScrollEvent: NSEvent {
    private var place = CGPoint.zero
    private weak var aimedAt: NSWindow?
    private var time: TimeInterval = 0
    private var moved = CGVector.zero
    private var step = NSEvent.Phase.changed
    private var number = 0

    @MainActor convenience init(by moved: CGVector, phase: NSEvent.Phase, at place: CGPoint, in window: NSWindow) {
        self.init()
        self.moved = moved
        self.place = place
        step = phase
        aimedAt = window
        number = window.windowNumber
        time = ProcessInfo.processInfo.systemUptime
    }

    override var type: NSEvent.EventType { .scrollWheel }
    override var locationInWindow: NSPoint { place }
    override var window: NSWindow? { aimedAt }
    override var windowNumber: Int { number }
    override var timestamp: TimeInterval { time }
    override var modifierFlags: NSEvent.ModifierFlags { [] }
    override var phase: NSEvent.Phase { step }
    override var momentumPhase: NSEvent.Phase { [] }
    override var hasPreciseScrollingDeltas: Bool { true }
    override var scrollingDeltaX: CGFloat { moved.dx }
    override var scrollingDeltaY: CGFloat { moved.dy }
    override var deltaX: CGFloat { moved.dx }
    override var deltaY: CGFloat { moved.dy }
}

/// A borderless window that can be the key window, which a plain
/// borderless `NSWindow` refuses (`canBecomeKey` is false): without it
/// the harness's key events, which the app sends to the key window, go
/// nowhere, while its mouse events, sent to the window itself, still land.
private final class KeyableWindow: NSWindow {
    override var canBecomeKey: Bool { true }

    /// The mouse presses and releases the window was sent, and at the last
    /// press what took it and the window's state: for a click that went
    /// unheard, whether it reached the view at all (F5).
    var presses = 0, releases = 0
    var atPress = "no press"
    var atRelease = "no release"
    private var pressedAt: TimeInterval?
    /// Where the harness's last mouse event was, in the window's
    /// coordinates: the pointer, as far as the views can tell, since its
    /// events don't move the real one.
    var pointer: CGPoint?

    override var mouseLocationOutsideOfEventStream: NSPoint {
        pointer ?? super.mouseLocationOutsideOfEventStream
    }

    override func sendEvent(_ event: NSEvent) {
        let now = ProcessInfo.processInfo.systemUptime
        switch event.type {
        case .leftMouseDown:
            presses += 1
            pressedAt = now
            let hit = contentView.flatMap { $0.hitTest($0.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow) }
            atPress = "hit \(hit.map { String(describing: type(of: $0)) } ?? "nothing"), key \(isKeyWindow), visible \(isVisible)"
        case .leftMouseUp:
            releases += 1
            let held = pressedAt.map { String(format: "%.0f ms after the press", (now - $0) * 1000) } ?? "with no press"
            atRelease = "\(held), key \(isKeyWindow)"
        default: break
        }
        super.sendEvent(event)
    }
}

/// A hosting view that takes a click on its window while the app isn't
/// active, as the test process never is: otherwise, in a window that can
/// be key, AppKit spends the first press on bringing the window forward
/// and the view never sees it.
private final class FirstMouseHostingView: NSHostingView<AnyView> {
    /// The view SwiftUI keeps a `ScrollView`'s content in doesn't take a
    /// first click, and can't be made to: this one takes it in its place,
    /// and finds what is there itself. AppKit's controls keep theirs, and
    /// so do the tiles dragged from Assets, which are AppKit's too.
    var hearsScrolledTaps = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hearsScrolledTaps && hit != nil && !(hit is NSControl || hit is ShapeDragSource.SourceView) ? self : hit
    }
}
