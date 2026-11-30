import AppKit
import Testing
@testable import AnimationMeetsVideo

/// What a draft card keeps from the window it works in: clicks and
/// hovering everywhere but on the card, but not scrolling or pinching,
/// which only look around; and the card's own events from the views
/// under it.
@MainActor
struct WindowInputBlockTests {
    /// A monitor's view, in the card or not.
    private final class Monitor: NSView, DraftCardMember {
        var isInDraftCard = false
    }

    /// A window 200 by 100 with an editor's monitor filling it and the
    /// card's along its bottom 60 points, where the card is.
    private func window() -> (window: NSWindow, editor: NSView, card: NSView) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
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

    @Test func nothingIsKeptOnceItEnds() {
        let (window, editor, _) = window()
        let block = block(window)
        block.end()

        #expect(!WindowInputBlock.isBlocked(editor))
        #expect(!WindowInputBlock.blocks(.leftMouseDown, at: aboveCard, for: editor))
    }
}
