import AppKit
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// The rules every monitor in a window keeps (`EventMonitorView`): whose
/// the keys are, and when it listens. Asked directly, without sending
/// events.
@MainActor
@Suite struct EventMonitorViewTests {
    /// Says when it starts and stops listening.
    private final class Listener: EventMonitorView {
        var starts = 0
        var isOn = false
        override var events: NSEvent.EventTypeMask { .keyDown }
        override func startedListening(in window: NSWindow) {
            starts += 1
            isOn = true
        }
        override func stoppedListening() { isOn = false }
    }

    private func window(_ views: NSView...) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        for view in views { content.addSubview(view) }
        window.contentView = content
        return window
    }

    private let space = NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
        characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49
    )!

    private func claim(of keys: Set<KeyEquivalent>) -> KeyClaim.ClaimView {
        let claim = KeyClaim.ClaimView(frame: .zero)
        claim.keys = keys
        claim.isActive = true
        return claim
    }

    @Test func itListensWhileItIsInAWindowAndMeantTo() {
        let view = Listener(frame: .zero)
        #expect(!view.isOn)
        let window = window(view)
        #expect(view.isOn && view.starts == 1)
        view.isListening = false
        #expect(!view.isOn)
        view.isListening = true
        #expect(view.isOn && view.starts == 2)
        view.removeFromSuperview()
        #expect(!view.isOn)
        withExtendedLifetime(window) {}
    }

    @Test func keysAreLeftToTypingAndClaims() {
        let view = Listener(frame: .zero), claim = claim(of: [.space]), text = NSTextView(frame: .zero)
        let window = window(view, claim, text)
        #expect(!view.mayTakeKey(space))
        #expect(view.mayTakeKey(space, takesClaimed: true))
        claim.isActive = false
        #expect(view.mayTakeKey(space))
        window.makeFirstResponder(text)
        #expect(!view.mayTakeKey(space, takesClaimed: true))
        window.makeFirstResponder(nil)
        #expect(view.mayTakeKey(space))
    }

    @Test func behindACardTheKeysAreTheCards() {
        let view = Listener(frame: .zero), inCard = Listener(frame: .zero)
        inCard.isInDraftCard = true
        let window = window(view, inCard)
        let block = WindowInputBlock(window: window, except: { .zero }) {}
        #expect(!view.mayTakeKey(space))
        #expect(inCard.mayTakeKey(space))
        block.end()
        #expect(view.mayTakeKey(space))
    }

    /// The pen's Space took a key another view had claimed.
    @Test func aHeldKeyIsLeftToTheViewThatClaimedIt() {
        let view = KeyHoldMonitor.MonitorView(frame: .zero), claim = claim(of: [.space])
        var downs = 0, ups = 0
        view.onDown = {
            downs += 1
            return true
        }
        view.onUp = { ups += 1 }
        let window = window(view, claim)
        #expect(!view.hear(space, in: window))
        #expect(downs == 0)
        claim.isActive = false
        #expect(view.hear(space, in: window))
        #expect(downs == 1 && view.isDown)
        // Gone from the window, its release would never be heard.
        view.removeFromSuperview()
        #expect(ups == 1 && !view.isDown)
    }
}
