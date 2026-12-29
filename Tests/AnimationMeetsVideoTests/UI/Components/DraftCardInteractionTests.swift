import AppKit
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// A draft card over an editor, with real windows and events (see
/// `EventHarness`; run with `UI_EVENTS=1`): the card takes its clicks and
/// keys, the editor behind it none, and the Edit menu's Undo undoes the
/// draft and Close closes the card, not the window.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime, .timeLimit(.minutes(1)))
struct DraftCardInteractionTests {
    @MainActor @Observable
    final class Counts {
        var editorClicks = 0
        var editorKeys = 0
        var cardClicks = 0
        var cardKeys = 0
        var undos = 0
        var closes = 0
    }

    private static let size = CGSize(width: 600, height: 500)
    private static let heightKey = "draftCardInteractionTestsHeight"

    /// An editor with a button across its top 120 points and a key
    /// monitor, under a card whose content is one button and a key
    /// monitor.
    private struct Editor: View {
        let counts: Counts
        let card: DraftCard

        var body: some View {
            VStack(spacing: 0) {
                Button("Editor") { counts.editorClicks += 1 }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)
                    .frame(height: 120)
                    .contentShape(Rectangle())
                Color.gray
            }
            .background(KeyPressMonitor { _ in counts.editorKeys += 1; return true })
            .overlay { DraftCardStage(card: card) }
        }
    }

    private struct CardContent: View {
        let counts: Counts

        var body: some View {
            Button { counts.cardClicks += 1 } label: {
                Text("Card")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(KeyPressMonitor { event in
                guard event.charactersIgnoringModifiers == "m" else { return false }
                counts.cardKeys += 1
                return true
            })
        }
    }

    /// A number open for typing, once.
    private struct TypedField: View {
        let onCommit: (Double) -> Void
        @State private var opens = true

        var body: some View {
            NumericField(value: 5, editRequest: $opens, onCommit: onCommit)
        }
    }

    private func open() -> (EventHarness, Counts, DraftCard) {
        UserDefaults.standard.removeObject(forKey: Self.heightKey)
        let counts = Counts()
        let card = DraftCard(
            title: "Test Card", name: "Test", defaultHeight: 200, minimumHeight: 100, heightKey: Self.heightKey,
            undo: DraftUndo(
                manager: UndoManager(), canUndo: { true }, canRedo: { false },
                undo: { counts.undos += 1 }, redo: {}
            ),
            content: CardContent(counts: counts),
            onClose: { counts.closes += 1 }
        )
        let harness = EventHarness(Editor(counts: counts, card: card), size: Self.size)
        return (harness, counts, card)
    }

    /// Ends the card, as its editor does, so its block lets go.
    private func close(_ card: DraftCard) {
        card.end()
        UserDefaults.standard.removeObject(forKey: Self.heightKey)
    }

    /// Well inside the card, which stands 200 and its grip tall
    /// along the bottom.
    private let onCard = CGPoint(x: 300, y: 420)
    private let onEditor = CGPoint(x: 300, y: 60)

    @Test func theCardStandsAlongTheBottom() async throws {
        let (harness, _, card) = open()
        defer { close(card) }
        try await harness.settle(300)

        #expect(card.window === harness.window)
        #expect(card.frame.maxY == Self.size.height)
        #expect(card.frame.height == 200 + DraftCard.gripHeight)
        #expect(card.frame.minX == Design.Space.step)
    }

    @Test func theCardTakesClicksAndTheEditorBehindItNone() async throws {
        let (harness, counts, card) = open()
        defer { close(card) }
        // Once it has slid up into place.
        try await harness.settle(1000)

        try await harness.click(at: onEditor)
        #expect(counts.editorClicks == 0)
        try await harness.click(at: onCard)
        #expect(counts.cardClicks == 1)
    }

    @Test func keysGoToTheCardNotTheEditor() async throws {
        let (harness, counts, card) = open()
        defer { close(card) }
        try await harness.settle(300)

        harness.key(code: 46, characters: "m")
        try await harness.settle()
        #expect(counts.cardKeys == 1)
        #expect(counts.editorKeys == 0)
        // ⌘W closes the card, not the window.
        harness.key(code: 13, characters: "w", flags: .command)
        try await harness.settle()
        #expect(counts.closes == 1)
        #expect(harness.window.isVisible)
    }

    @Test func undoUndoesTheDraftAndCloseClosesTheCard() async throws {
        let (harness, counts, card) = open()
        defer { close(card) }
        try await harness.settle(300)
        // A click on the editor leaves the keyboard with the card.
        try await harness.click(at: onEditor)

        // As the Edit menu's Undo sends it, along the responder chain from
        // what has the keyboard (the test process is never the active app,
        // so the app has no key window to send it to).
        let responder = try #require(harness.window.firstResponder)
        #expect(responder.tryToPerform(#selector(DraftCardResponder.undo(_:)), with: nil))
        #expect(counts.undos == 1)

        // As the File menu's Close sends it.
        #expect(responder.tryToPerform(#selector(NSWindow.performClose(_:)), with: nil))
        try await harness.settle(200)
        #expect(counts.closes == 1)
        #expect(harness.window.isVisible)
    }

    /// ⌘Z with nothing in the window focused, as after Return in a field,
    /// goes to the draft, not to the window's undo, which is the project's.
    @Test func undoWithTheWindowItselfFocusedUndoesTheDraft() async throws {
        let (harness, counts, card) = open()
        defer { close(card) }
        try await harness.settle(300)
        harness.window.makeFirstResponder(nil)

        harness.key(code: 6, characters: "z", flags: .command)
        try await harness.settle(200)
        #expect(counts.undos == 1)
        // From the Edit menu too: the card has the keyboard back.
        harness.window.makeFirstResponder(nil)
        try await harness.settle(200)
        let responder = try #require(harness.window.firstResponder)
        #expect(responder.tryToPerform(#selector(DraftCardResponder.undo(_:)), with: nil))
        #expect(counts.undos == 2)
    }

    /// An outline being traced in the viewer, which the Mask Designer's card
    /// leaves working, is undone before the draft, from ⌘Z and from the
    /// menu, and the card goes from the responder chain whichever came first.
    @Test func undoTakesAClickOfATraceBeforeTheDraft() async throws {
        UserDefaults.standard.removeObject(forKey: Self.heightKey)
        let counts = Counts()
        let card = DraftCard(
            title: "Test Card", name: "Test", defaultHeight: 200, minimumHeight: 100, heightKey: Self.heightKey,
            undo: DraftUndo(manager: UndoManager(), canUndo: { true }, canRedo: { false }, undo: { counts.undos += 1 }, redo: {}),
            content: CardContent(counts: counts), onClose: {}
        )
        var clicks = 2
        let trace = TraceUndo(
            canUndo: { clicks > 0 }, canRedo: { false }, undo: { _ in clicks -= 1 }, redo: { _ in },
            undoTitle: { nil }, redoTitle: { nil }
        )
        let harness = EventHarness(
            Editor(counts: counts, card: card).overlay(alignment: .top) { trace.frame(height: 100) }, size: Self.size
        )
        defer { close(card) }
        card.liveFrame = CGRect(x: 0, y: 0, width: Self.size.width, height: 120)
        try await harness.settle(300)

        harness.key(code: 6, characters: "z", flags: .command)
        try await harness.settle()
        #expect(clicks == 1)
        let responder = try #require(harness.window.firstResponder)
        #expect(responder.tryToPerform(#selector(DraftCardResponder.undo(_:)), with: nil))
        #expect(clicks == 0)
        #expect(counts.undos == 0)
        harness.key(code: 6, characters: "z", flags: .command)
        try await harness.settle()
        #expect(responder.tryToPerform(#selector(DraftCardResponder.undo(_:)), with: nil))
        #expect(counts.undos == 2)

        /// What is in the window's chain past its content.
        func chain() -> [NSResponder] {
            Array(sequence(first: harness.window.contentView! as NSResponder, next: \.nextResponder).dropFirst().prefix(10))
        }
        #expect(chain().first is TraceUndoResponder)
        #expect(chain().filter { $0 is DraftCardResponder }.count == 1)
        #expect(chain().contains { $0 === harness.window })
        card.end()
        #expect(!chain().contains { $0 is DraftCardResponder })
        #expect(chain().contains { $0 === harness.window })
    }

    /// ⌘Z with a field of the card open enters what was typed, then undoes
    /// the draft's last step, which is that.
    @Test func undoWhileTypingInTheCardUndoesTheDraft() async throws {
        let counts = Counts()
        var steps: [String] = []
        let card = DraftCard(
            title: "Test Card", name: "Test", defaultHeight: 200, minimumHeight: 100, heightKey: Self.heightKey,
            undo: DraftUndo(
                manager: UndoManager(), canUndo: { true }, canRedo: { false },
                undo: { steps.append("undo") }, redo: {}
            ),
            content: TypedField { steps.append("enter \($0)") },
            onClose: {}
        )
        let harness = EventHarness(Editor(counts: counts, card: card), size: Self.size)
        defer { close(card) }
        try await waitUntil("the field to open") { harness.window.firstResponder is NSText }
        harness.key(code: 26, characters: "7")
        try await harness.settle()

        harness.key(code: 6, characters: "z", flags: .command)
        try await waitUntil("the undo") { steps.contains("undo") }
        #expect(steps == ["enter 7.0", "undo"])
    }

    /// The card stands within the window, leaving the top in sight, and
    /// no shorter than its content needs. (The grip's drag follows the
    /// pointer on the screen, which the harness's events don't move.)
    @Test func theCardStandsWithinTheWindow() async throws {
        let (harness, _, card) = open()
        defer { close(card) }
        try await harness.settle(300)
        #expect(card.displayedHeight == 200 + DraftCard.gripHeight)

        card.resize(to: 10_000)
        #expect(card.displayedHeight == Self.size.height - DraftCardStage.roomAbove)
        card.resize(to: 0)
        #expect(card.displayedHeight == card.minimumHeight)
    }
}
}
