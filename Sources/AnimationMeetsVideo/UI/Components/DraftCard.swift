import AppKit
import SwiftUI

// The card a draft editor works in, as Beat Match and the motion designer
// do: it stands over the bottom of the editor window, drawn in the window
// itself, so it shows wherever the window does (a screen share of the
// window too, which leaves out windows of its own). The rest of the window
// is dimmed and takes no input meanwhile. The card undoes the draft rather
// than the project, its close button asks the editor, and drags inside it
// belong to its views. `DraftCardStage` draws it.

extension View {
    /// Publishes an editor's menu commands, except while a card (Beat
    /// Match, the motion designer or the Keyframe Designer) works over the
    /// editor: the
    /// menus would act on the project behind the card, cutting clips the
    /// designer has open, or closing it. The commands rest meanwhile.
    func focusedSceneValueUnlessDrafting<Value>(_ key: WritableKeyPath<FocusedValues, Value?>, _ value: Value?) -> some View {
        modifier(RestsWhileDrafting(key: key, value: value))
    }
}

private struct RestsWhileDrafting<Value>: ViewModifier {
    let key: WritableKeyPath<FocusedValues, Value?>
    let value: Value?
    @Environment(BeatMatchController.self) private var beatMatch: BeatMatchController?
    @Environment(MotionDesignController.self) private var motionDesign: MotionDesignController?
    @Environment(KeyframeGraphHUDs.self) private var graphs: KeyframeGraphHUDs?

    func body(content: Content) -> some View {
        let drafting = beatMatch?.isActive == true || motionDesign?.isActive == true || graphs?.designerCard != nil
        content.focusedSceneValue(key, drafting ? nil : value)
    }
}

/// What Undo and Redo do in a draft card: the draft's, through its
/// session, which knows when they must wait (mid-drag, mid-fill).
struct DraftUndo {
    let manager: UndoManager
    let canUndo: () -> Bool
    let canRedo: () -> Bool
    let undo: () -> Void
    let redo: () -> Void
    /// Told of a step that isn't the draft's own on its stack: the loop
    /// region's (`LoopUndo`).
    var stepAdded: () -> Void = {}
}

/// A draft editor's card while it is open over an editor window, drawn by
/// `DraftCardStage` in the window's own views. The rest of the window takes
/// no input meanwhile, not even hovering (`WindowInputBlock`), so a click
/// on it, or the window becoming key, means the person is looking for the
/// card and gives it the keyboard. Undo and Redo, from the Edit menu as
/// from ⌘Z, undo the draft, and the close button, ⌘W and File ▸ Close call
/// `onClose`, leaving the card open, for the editor to ask first or end
/// it. Ending it gives the window back.
@MainActor @Observable
final class DraftCard {
    /// Along the card's top, as "Beat Match: Song".
    var title: String
    /// The editor it is, as "Beat Match", for VoiceOver.
    let name: String
    /// The least the card stands, grip and all, for its content to fit.
    let minimumHeight: CGFloat
    /// How tall the person made it; drawn within the window
    /// (`displayedHeight`).
    private(set) var height: CGFloat
    /// The tallest it may stand in its window now, which leaves the top of
    /// the editor (the viewer) in sight. Set by `DraftCardStage`.
    var maximumHeight: CGFloat = .infinity
    /// Where the card is, in its window's content, top left at zero, as
    /// SwiftUI's global space; set by `DraftCardStage`. Its input is its
    /// own.
    @ObservationIgnored var frame: CGRect = .null
    /// The part of the editor the card works on, which keeps its input:
    /// the viewer, for the Mask Designer. In the same space; null for a
    /// card that dims it all.
    var liveFrame: CGRect = .null
    /// The browser, while the card takes assets from it (the Shape
    /// Designer), which keeps its input as well; null for one that doesn't.
    var assetsFrame: CGRect = .null
    /// Where the card's top is, in the same space, for the browser to scroll
    /// clear of it.
    var top: CGFloat = .infinity

    @ObservationIgnored let content: AnyView
    @ObservationIgnored let undo: DraftUndo
    @ObservationIgnored let onClose: () -> Void
    /// Undo, Redo, Cancel and Done, which stand at the right of every
    /// designer's title strip, whatever the designer (`DraftCardFooter`,
    /// Beat Match's `BeatMatchFooter`). Nil for a card with only a close
    /// button.
    @ObservationIgnored let exits: AnyView?
    /// Asked before the app quits: closes the card, after asking whether
    /// to throw away its changes, and says whether quitting may go on.
    @ObservationIgnored var onQuit: () -> Bool = { true }
    @ObservationIgnored private let heightKey: String
    /// Whether it is one of the window's own panels (the Pattern Designer's,
    /// where the timeline is) rather than over them: the rest of the window
    /// keeps its input and the keyboard, and only undo and Close are the
    /// card's.
    @ObservationIgnored let isInPlace: Bool

    @ObservationIgnored private(set) weak var window: NSWindow?
    @ObservationIgnored private var inputBlock: WindowInputBlock?
    @ObservationIgnored private let responder = DraftCardResponder()
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var keyMonitor: EventMonitor?
    @ObservationIgnored private var focusObservation: NSKeyValueObservation?

    /// The strip along the card's top: its title, its grip, which resizes
    /// it, and its ways out.
    static let gripHeight: CGFloat = 36

    /// `defaultHeight` and `minimumHeight` are the content's, without the
    /// grip; `heightKey` keeps the height the person gives it.
    init<Content: View>(
        title: String, name: String, defaultHeight: CGFloat, minimumHeight: CGFloat, heightKey: String,
        undo: DraftUndo, content: Content, isInPlace: Bool = false, exits: AnyView? = nil, onClose: @escaping () -> Void
    ) {
        self.exits = exits
        self.isInPlace = isInPlace
        self.title = title
        self.name = name
        self.minimumHeight = minimumHeight + Self.gripHeight
        let kept = UserDefaults.standard.object(forKey: heightKey) as? Double
        height = kept.map { CGFloat($0) } ?? defaultHeight + Self.gripHeight
        self.heightKey = heightKey
        self.undo = undo
        self.content = AnyView(content)
        self.onClose = onClose
        responder.card = self
        Self.open.append(self)
        DragPress.watchPresses()
    }

    /// How tall it is drawn: as the person made it, within its window.
    var displayedHeight: CGFloat {
        height.clamped(between: minimumHeight, and: max(minimumHeight, maximumHeight))
    }

    /// Makes it `height` tall, within its window; `keepHeight` keeps it.
    func resize(to height: CGFloat) {
        self.height = height.clamped(between: minimumHeight, and: max(minimumHeight, maximumHeight))
    }

    /// Keeps the height for the next time the card opens.
    func keepHeight() {
        UserDefaults.standard.set(Double(displayedHeight), forKey: heightKey)
    }

    /// Where the card is, in its window's coordinates (bottom left at
    /// zero), as events give their locations.
    var frameInWindow: CGRect? {
        inWindow(frame)
    }

    private func inWindow(_ frame: CGRect) -> CGRect? {
        guard let content = window?.contentView, !frame.isNull else { return nil }
        return CGRect(x: frame.minX, y: content.bounds.height - frame.maxY, width: frame.width, height: frame.height)
    }

    /// Gives the card the keyboard: ends typing in the editor behind it,
    /// and keeps Undo and Close coming to the card. Typing in the card's
    /// own fields goes on.
    func focus() {
        guard isTopmost, let window, let content = window.contentView else { return }
        insertResponder()
        if isInPlace, window.firstResponder !== window { return }
        if let text = window.firstResponder as? NSText, let frame = frameInWindow,
           frame.contains(text.convert(NSPoint(x: text.bounds.midX, y: text.bounds.midY), to: nil)) {
            return
        }
        if window.firstResponder !== content { window.makeFirstResponder(content) }
    }

    /// The card is drawn in `window`: keeps the rest of it from the
    /// pointer and the keys, and gives the card the keyboard.
    func attach(to window: NSWindow?) {
        guard window !== self.window else { return }
        detach()
        guard let window else { return }
        self.window = window
        if !isInPlace {
            inputBlock = WindowInputBlock(
                window: window, except: { [weak self] in self?.frameInWindow },
                live: { [weak self] in
                    self.map { card in [card.liveFrame, card.assetsFrame].filter { !$0.isNull }.compactMap { card.inWindow($0) } } ?? []
                }, onClick: { [weak self] in self?.focus() }
            )
        }
        observers = [
            NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.focus() }
            },
        ]
        // ⌘W closes the card, as it closed the panel the card once was,
        // rather than the window behind it. ⌘Z and ⇧⌘Z are the draft's
        // whatever has the focus, even with nothing to undo: what the
        // window undoes is the project behind the card.
        // So are they in the external display, which undoes what the
        // window does, and is drawn on as the card's picture is.
        keyMonitor = EventMonitor(.keyDown) { [weak self] event in
            guard let self, let window = self.window, let heard = event.window, window.attachedSheet == nil, isTopmost else { return false }
            let isOwn = heard === window
            guard isOwn || heard.sharesUndo(with: window) else { return false }
            let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
            switch (event.charactersIgnoringModifiers?.lowercased(), flags) {
            case ("w", .command) where isOwn: onClose()
            case ("z", .command): performUndo(in: heard)
            case ("z", [.command, .shift]): performUndo(redoing: true, in: heard)
            default: return false
            }
            return true
        }
        // With the focus on the window itself, as after Return in a field,
        // the Edit menu's Undo starts past the card's responder: the card
        // takes the keyboard back.
        focusObservation = window.observe(\.firstResponder) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, let window = self.window, window.firstResponder === window else { return }
                self.focus()
            }
        }
        focus()
    }

    /// Undoes or redoes the draft. A field of the card being typed
    /// in is left first, which enters what was typed, as a click elsewhere
    /// does, and makes that the step undone. SwiftUI tells the field it was
    /// left in a turn of its own.
    private func performUndo(redoing: Bool = false, in window: NSWindow) {
        // A click of an outline being traced on the card's picture first.
        if let trace = TraceUndoResponder.inChain(of: window), trace.takes(redoing: redoing) { return trace.perform(redoing: redoing) }
        guard window.firstResponder is NSText else { return undoNow(redoing: redoing) }
        window.makeFirstResponder(window.contentView)
        DispatchQueue.main.async { [weak self] in
            DispatchQueue.main.async { [weak self] in self?.undoNow(redoing: redoing) }
        }
    }

    private func undoNow(redoing: Bool) {
        if redoing { undo.redo() } else { undo.undo() }
    }

    /// The card is gone from its window: gives the window its input back.
    func detach() {
        inputBlock?.end()
        inputBlock = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        keyMonitor?.stop()
        keyMonitor = nil
        focusObservation = nil
        removeResponder()
        window = nil
    }

    /// Puts the card's responder after the window's content, where the
    /// Edit menu's Undo and the File menu's Close reach it before the
    /// window, which would undo the project or close.
    /// An outline being traced on the card's picture comes before it.
    private func insertResponder() {
        guard let content = window?.contentView else { return }
        responder.insert(after: TraceUndoResponder.inChain(of: window) ?? content, in: content)
    }

    private func removeResponder() {
        guard let content = window?.contentView else { return }
        responder.remove(from: content)
    }

    // MARK: Asking

    /// What every card asks before it throws away changes, on Cancel, its
    /// close button, ⌘W or File ▸ Close, the same for each but for its
    /// name: whether to put everything back as it was when it opened.
    static func discardQuestion(name: String) -> (message: String, detail: String) {
        ("Discard your changes in \(name)?",
         "Everything \(name) changed goes back to how it was before it opened.")
    }

    /// What every card asks before the app quits with changes in it.
    static func quitQuestion(name: String) -> (message: String, detail: String) {
        ("Keep your changes in \(name) before quitting?",
         "\(name) is still open. Discarding puts everything back to how it was before it opened.")
    }

    /// Asks on the card's window whether to throw away its changes
    /// (`discardQuestion`), and calls `discard` if so; Keep Editing leaves
    /// the card open.
    func askToDiscard(then discard: @escaping () -> Void) {
        let question = Self.discardQuestion(name: name)
        let alert = NSAlert()
        alert.messageText = question.message
        alert.informativeText = question.detail
        alert.addButton(withTitle: "Keep Editing")
        alert.addButton(withTitle: "Discard Changes").hasDestructiveAction = true
        guard let window else {
            if alert.runModal() == .alertSecondButtonReturn { discard() }
            return
        }
        alert.beginSheetModal(for: window) { response in
            if response == .alertSecondButtonReturn { MainActor.assumeIsolated { discard() } }
        }
    }

    /// What to do with a card's changes as the app quits.
    enum QuitChoice { case keep, discard, stay }

    /// Asks at once, with the card's window in front, what to do with its
    /// changes before quitting, which can't wait on a sheet
    /// (`quitQuestion`): keep them (when `canKeep`, as Done or Confirm
    /// would), discard them, or not quit.
    func askBeforeQuitting(canKeep: Bool) -> QuitChoice {
        window?.makeKeyAndOrderFront(nil)
        let question = Self.quitQuestion(name: name)
        let alert = NSAlert()
        alert.messageText = question.message
        alert.informativeText = question.detail
        if canKeep { alert.addButton(withTitle: "Keep Changes") }
        alert.addButton(withTitle: "Discard Changes").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        let response = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        switch canKeep ? response : response + 1 {
        case 0: return .keep
        case 1: return .discard
        default: return .stay
        }
    }

    // MARK: Open cards

    /// The cards open now, in the order they opened.
    private static var open: [DraftCard] = []

    /// The card over `window`, the last opened of two: a designer may be
    /// open on the art in the Pattern Designer.
    static func shown(over window: NSWindow) -> DraftCard? { open.last { $0.window === window } }

    /// Whether no other card is open over this one, which then has the keys.
    private var isTopmost: Bool { window.map { Self.shown(over: $0) === self } ?? true }

    /// Whether a card works over `window`.
    static func isOpen(over window: NSWindow) -> Bool {
        open.contains { $0.window === window }
    }

    /// For a card that leaves the viewer working, which panel's keys a
    /// click at `point` (top left at zero) is for.
    static func panel(at point: CGPoint, of window: NSWindow) -> EditorPanel? {
        guard let card = open.last(where: { $0.window === window && !$0.liveFrame.isNull }) else { return nil }
        if card.frame.contains(point) { return .sidePanel }
        if card.assetsFrame.contains(point) { return .browser }
        return card.liveFrame.contains(point) ? .viewer : nil
    }

    /// Asks each open card before the app quits, so a draft isn't lost,
    /// or a retiming not yet kept saved, without a word. False when one
    /// is to stay open, which keeps the app open.
    static func confirmQuitting() -> Bool {
        // One over another first: it ends into the one under it.
        for card in open.reversed() where !card.onQuit() { return false }
        return true
    }

    /// Gives the window its input back; the editor then stops drawing the
    /// card.
    func end() {
        Self.open.removeAll { $0 === self }
        detach()
    }
}

extension NSWindow {
    /// Whether this is the external display of `editor`'s window, which
    /// undoes with its undo manager.
    fileprivate func sharesUndo(with editor: NSWindow) -> Bool {
        undoManager.map { $0 === editor.undoManager } ?? false
    }
}

/// The card's place in its window's responder chain, after the content:
/// the Edit menu's Undo and Redo undo the draft, and Close closes the
/// card. While text in the card is being typed, they wait: the typing's
/// undo is the window's, the project's.
final class DraftCardResponder: NSResponder, NSMenuItemValidation {
    weak var card: DraftCard?

    private var isTyping: Bool { card?.window?.firstResponder is NSText }

    @objc func undo(_ sender: Any?) {
        guard !isTyping else { return }
        card?.undo.undo()
    }

    @objc func redo(_ sender: Any?) {
        guard !isTyping else { return }
        card?.undo.redo()
    }

    @objc func performClose(_ sender: Any?) {
        card?.onClose()
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let card else { return false }
        switch item.action {
        case #selector(undo(_:)):
            item.title = card.undo.manager.undoMenuItemTitle
            return !isTyping && card.undo.canUndo()
        case #selector(redo(_:)):
            item.title = card.undo.manager.redoMenuItemTitle
            return !isTyping && card.undo.canRedo()
        default:
            return true
        }
    }
}

/// Whether a view is in a draft card, which `DraftCardStage` sets for the
/// card's content. A monitor's view in a card keeps its input while the
/// rest of the window has none (`WindowInputBlock.isBlocked`).
extension EnvironmentValues {
    @Entry var isInDraftCard = false
}

/// Which press of the mouse button a drag in a draft card follows. A
/// sheet opened over the card mid-drag (Cancel's question, say) takes
/// the button's release, so the drag's end is never heard: its state
/// stayed live, and the next click on the view carried the old drag on.
/// A drag let go when a sheet opens (`abandon`) ignores the rest of its
/// press, and any change from a press since the last one heard starts
/// afresh (`begins`), whether or not the end of the last was heard.
struct DragPress {
    /// Presses of the left button in the app, counted before they reach
    /// any view, once a draft card has opened.
    @MainActor private(set) static var count = 0
    @MainActor private static var monitor: EventMonitor?

    @MainActor static func watchPresses() {
        guard monitor == nil else { return }
        monitor = .pointer(.leftMouseDown) { _ in
            count += 1
            return false
        }
    }

    private var press: Int?
    /// Whether the press under way was let go of, and is ignored.
    private(set) var isAbandoned = false
    /// Where the press began, in the view's coordinates.
    private(set) var origin: CGPoint = .zero

    /// At each change of a drag: true for the first change of a press,
    /// with `origin` set to where it began. A press after one whose end
    /// went unheard may reach the gesture as a change of the old one;
    /// its origin is then where the pointer is now.
    @MainActor mutating func begins(_ value: DragGesture.Value) -> Bool {
        if let press, press == Self.count { return false }
        origin = press == nil ? value.startLocation : value.location
        press = Self.count
        isAbandoned = false
        return true
    }

    /// How far the pointer is from where the press began.
    func translation(_ value: DragGesture.Value) -> CGSize {
        CGSize(width: value.location.x - origin.x, height: value.location.y - origin.y)
    }

    /// Lets go of the press under way: the rest of it is ignored.
    mutating func abandon() {
        isAbandoned = true
    }

    /// The press ended, and was heard to.
    mutating func end() {
        press = nil
        isAbandoned = false
    }
}

extension View {
    /// Runs `action` when a sheet is about to open over a window with a
    /// draft card, which will take the release of a drag under way there.
    func onDraftCardSheet(perform action: @escaping () -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: NSWindow.willBeginSheetNotification)) { note in
            if let window = note.object as? NSWindow, DraftCard.isOpen(over: window) { action() }
        }
    }
}

extension NSEvent {
    /// Whether a control with the keyboard focus in the event's window
    /// takes this key itself, so a draft card's keys leave it alone: the
    /// arrows for a slider, stepper, pop-up or segmented control, and
    /// Space for a button, pop-up, checkbox or segmented control (most of
    /// which have the focus only with keyboard navigation on). Space on a
    /// slider or stepper does nothing of its own, so it still plays.
    @MainActor var isForFocusedControl: Bool {
        guard let responder = window?.firstResponder else { return false }
        switch keyCode {
        case 123, 124, 125, 126:
            return responder is NSSlider || responder is NSStepper || responder is NSPopUpButton || responder is NSSegmentedControl
        case 49:
            return responder is NSButton || responder is NSSegmentedControl
        default:
            return false
        }
    }
}
