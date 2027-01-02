import AppKit
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// What a draft card keeps from the window it works in: clicks and
/// hovering everywhere but on the card, but not scrolling or pinching,
/// which only look around; and the card's own events from the views
/// under it.
@MainActor
struct WindowInputBlockTests {
    /// A monitor's view, in the card or not.
    private typealias Monitor = EventMonitorView

    /// A window 200 by 100 with an editor's monitor filling it and the
    /// card's along its bottom 60 points, where the card is. Only one not
    /// deferred is known to the system, and so found from an event.
    private func window(deferred: Bool = true) -> (window: NSWindow, editor: NSView, card: NSView) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: deferred)
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        let editor = Monitor(frame: content.bounds)
        let card = Monitor(frame: Self.card)
        card.isInDraftCard = true
        content.addSubview(editor)
        content.addSubview(card)
        window.contentView = content
        return (window, editor, card)
    }

    private static let card = NSRect(x: 0, y: 0, width: 200, height: 60)
    private let aboveCard = NSPoint(x: 100, y: 80)
    private let onCard = NSPoint(x: 100, y: 30)

    private func block(_ window: NSWindow) -> WindowInputBlock {
        WindowInputBlock(window: window, except: { Self.card }) {}
    }

    @Test func theEditorLetsScrollingAndPinchingThroughOffTheCard() {
        let (window, editor, _) = window()
        let block = block(window)
        defer { block.end() }

        #expect(WindowInputBlock.isBlocked(editor))
        #expect(!WindowInputBlock.blocks(.scrollWheel, at: aboveCard, for: editor))
        #expect(!WindowInputBlock.blocks(.magnify, at: aboveCard, for: editor))
        #expect(WindowInputBlock.blocks(.leftMouseDown, at: aboveCard, for: editor))
        #expect(WindowInputBlock.blocks(.rightMouseDown, at: aboveCard, for: editor))
        #expect(WindowInputBlock.blocks(.mouseMoved, at: aboveCard, for: editor))
    }

    /// The Mask Designer's viewer: a view in it keeps its clicks, one
    /// elsewhere doesn't, and where the card covers it they are the card's.
    @Test func whatTheCardLeavesLiveKeepsItsInput() {
        let (window, editor, _) = window()
        let viewer = Monitor(frame: NSRect(x: 100, y: 40, width: 100, height: 60))
        window.contentView?.addSubview(viewer)
        let block = WindowInputBlock(window: window, except: { Self.card }, live: { [NSRect(x: 100, y: 40, width: 100, height: 60)] }) {}
        defer { block.end() }
        let onViewer = NSPoint(x: 150, y: 80), covered = NSPoint(x: 150, y: 50)

        #expect(!WindowInputBlock.isBlocked(viewer))
        #expect(!WindowInputBlock.blocks(.leftMouseDown, at: onViewer, for: viewer))
        #expect(WindowInputBlock.blocks(.leftMouseDown, at: covered, for: viewer))
        #expect(WindowInputBlock.isBlocked(editor))
        #expect(WindowInputBlock.blocks(.leftMouseDown, at: onViewer, for: editor))
        #expect(block.contains(onViewer))
        #expect(!block.contains(NSPoint(x: 50, y: 80)))
    }

    /// The Shape Designer leaves two parts working, the viewer and the
    /// browser. What spans both is in neither.
    @Test func aCardCanLeaveTwoPartsLive() {
        let (window, editor, _) = window()
        let left = NSRect(x: 0, y: 70, width: 60, height: 30), right = NSRect(x: 100, y: 70, width: 100, height: 30)
        let browser = Monitor(frame: left), viewer = Monitor(frame: right)
        window.contentView?.addSubview(browser)
        window.contentView?.addSubview(viewer)
        let block = WindowInputBlock(window: window, except: { Self.card }, live: { [right, left] }) {}
        defer { block.end() }

        #expect(!WindowInputBlock.isBlocked(browser) && !WindowInputBlock.isBlocked(viewer))
        #expect(WindowInputBlock.isBlocked(editor))
        #expect(block.contains(NSPoint(x: 30, y: 85)) && block.contains(NSPoint(x: 150, y: 85)))
        #expect(!block.contains(NSPoint(x: 80, y: 85)))
    }

    @Test func theCardsEventsAreItsOwn() {
        let (window, editor, card) = window()
        let block = block(window)
        defer { block.end() }

        #expect(!WindowInputBlock.isBlocked(card))
        #expect(!WindowInputBlock.blocks(.leftMouseDown, at: onCard, for: card))
        #expect(!WindowInputBlock.blocks(.scrollWheel, at: onCard, for: card))
        // The editor under the card neither scrolls nor skims with it.
        #expect(WindowInputBlock.blocks(.scrollWheel, at: onCard, for: editor))
        #expect(WindowInputBlock.blocks(.mouseMoved, at: onCard, for: editor))
        #expect(block.contains(onCard))
        #expect(!block.contains(aboveCard))
    }

    /// The scroll and pinch monitor that Beat Match's waveform and the
    /// motion designer's lanes zoom and pan with keeps the card's events
    /// when it is drawn in the card, as `DraftCardStage` marks it.
    @Test func aScrollMonitorInTheCardKeepsItsScrolling() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        let monitor = TimelineInputMonitor(onMagnify: { _, _, _, _ in }, onScroll: { _, _, _, _, _ in true })
            .environment(\.isInDraftCard, true)
        let host = NSHostingView(rootView: monitor)
        host.frame = Self.card
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let view = try #require(Self.monitorView(in: host))
        let block = block(window)
        defer { block.end() }

        let scrollBlocked = WindowInputBlock.blocks(.scrollWheel, at: onCard, for: view)
        let pinchBlocked = WindowInputBlock.blocks(.magnify, at: onCard, for: view)
        #expect(!scrollBlocked)
        #expect(!pinchBlocked)
    }

    private static func monitorView(in view: NSView) -> TimelineInputMonitor.MonitorView? {
        if let found = view as? TimelineInputMonitor.MonitorView { return found }
        for subview in view.subviews {
            if let found = monitorView(in: subview) { return found }
        }
        return nil
    }

    /// The pointer gone from the card straight to another display is heard
    /// to have left, which ends what it was skimming.
    @Test func thePointerLeavingIsAlwaysHeard() throws {
        let (window, _, _) = window()
        let block = block(window)
        defer { block.end() }
        for at in [onCard, aboveCard, NSPoint(x: 260, y: 30)] {
            let left = try #require(NSEvent.enterExitEvent(
                with: .mouseExited, location: at, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, trackingNumber: 0, userData: nil
            ))
            #expect(!block.takes(left))
        }
    }

    /// The window isn't asked for its cursor where the block keeps the
    /// pointer, so one of the card's stayed over it.
    @Test func aCursorOfTheCardsEndsOffIt() throws {
        let (window, _, _) = window(deferred: false)
        let block = block(window)
        defer {
            block.end()
            NSCursor.arrow.set()
        }
        func move(to at: NSPoint) throws {
            NSApp.sendEvent(try #require(NSEvent.mouseEvent(
                with: .mouseMoved, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
            )))
        }
        _ = NSApplication.shared
        try move(to: onCard)
        NSCursor.iBeam.set()
        try move(to: onCard)
        #expect(NSCursor.current == .iBeam)
        // The first move off the card is the window's, the next is kept.
        try move(to: aboveCard)
        try move(to: aboveCard)
        #expect(NSCursor.current == .arrow)
    }

    @Test func nothingIsKeptOnceItEnds() {
        let (window, editor, _) = window()
        let block = block(window)
        block.end()

        #expect(!WindowInputBlock.isBlocked(editor))
        #expect(!WindowInputBlock.blocks(.leftMouseDown, at: aboveCard, for: editor))
    }
}
