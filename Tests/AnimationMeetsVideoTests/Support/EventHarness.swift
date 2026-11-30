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

    init(_ view: some View, size: CGSize) {
        let host = FirstMouseHostingView(rootView: AnyView(view.frame(width: size.width, height: size.height, alignment: .topLeading)))
        host.frame = CGRect(origin: .zero, size: size)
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

    func escape() { key(code: 53, characters: "\u{1b}") }

    /// Lets the main actor run: SwiftUI handles events and updates in turns.
    func settle(_ milliseconds: Int = 60) async throws {
        try await Task.sleep(for: .milliseconds(milliseconds))
    }

    func click(at point: CGPoint) async throws {
        mouse(.leftMouseDown, at: point)
        try await settle()
        mouse(.leftMouseUp, at: point)
        try await settle(250)
    }

    func doubleClick(at point: CGPoint) async throws {
        mouse(.leftMouseDown, at: point)
        mouse(.leftMouseUp, at: point)
        try await settle()
        mouse(.leftMouseDown, at: point, clickCount: 2)
        try await settle()
        mouse(.leftMouseUp, at: point, clickCount: 2)
        try await settle(250)
    }

    /// Presses at `from` and drags to `to` in `steps`, leaving the button
    /// down.
    func press(at from: CGPoint, dragTo to: CGPoint, steps: Int = 8) async throws {
        mouse(.leftMouseDown, at: from)
        try await settle()
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            mouse(.leftMouseDragged, at: CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t))
            try await settle(30)
        }
    }
}

/// A borderless window that can be the key window, which a plain
/// borderless `NSWindow` refuses (`canBecomeKey` is false): without it
/// the harness's key events, which the app sends to the key window, go
/// nowhere, while its mouse events, sent to the window itself, still land.
private final class KeyableWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// A hosting view that takes a click on its window while the app isn't
/// active, as the test process never is: otherwise, in a window that can
/// be key, AppKit spends the first press on bringing the window forward
/// and the view never sees it.
private final class FirstMouseHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
