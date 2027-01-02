import AppKit
import CoreMedia
import Observation
import SwiftUI

/// Opens the Pattern Designer (docs/pattern-designer.md, "The designer") in
/// an editor window, as a mode of it: the window shows the pattern, its card
/// (`PatternDesignerCard`) standing where the timeline does, and the viewer,
/// browser, inspector and effects go on working, on the pattern. Its changes
/// reach the project as they are made and are held back from the editor's
/// history, with an undo of their own (`PatternDesignSession`). **Done**
/// keeps them as one step; **Cancel** puts the pattern back, or removes a new
/// one, asking first if anything changed. Then the window shows the timeline
/// it did before.
///
/// The pattern is locked meanwhile (`ProjectState.TimelineLock`): the
/// project's other windows and scripts can't change it, or what it uses.
@MainActor @Observable
final class PatternDesignController {
    /// The editor whose window it is, as it is now: closures that read what
    /// they act on when they run, since the project comes after the window.
    struct Editor {
        let project: LiveProject
        let projectState: ProjectState?
        let windowID: UUID?
        let history: ProjectHistory
        let shownTimeline: () -> UUID
        let show: (UUID) -> Void
        let stopPlaying: () -> Void
        /// The ProRes copies the art is measured from.
        var copies: () -> ViewerCopyIndex? = { nil }
    }

    private(set) var session: PatternDesignSession?
    /// Its undo, and what is asked before it closes; drawn in place by the
    /// surface rather than by a `DraftCardStage`.
    private(set) var card: DraftCard?
    /// What the viewer shows, kept for as long as the window is open.
    var view = PatternView.neighbors
    /// Show Last Frame: the first and last frames side by side.
    var showsLastFrame = false
    /// Show Ripple: whether the finished pattern has its ripples in the
    /// viewer. Clips of it and exports always do.
    var showsRipple = true
    /// The ripple whose settings were opened last, which has its handles over
    /// the finished pattern in place of the Offset's.
    var openRipple: UUID?
    private(set) var showing: PatternShowing?
    /// The art at the playhead, and what Check found.
    let gauge = PatternGauge()
    let checker = PatternChecker()
    /// A pattern just finished that the timeline the window went back to
    /// doesn't have, for the browser to show where it is, which then
    /// clears this.
    var toReveal: UUID?
    /// Shows the window going back from a pattern to the timeline it was
    /// opened over, by the change it is given, which it always makes; set by
    /// the editor surface.
    @ObservationIgnored var goBack: ((_ pattern: UUID, _ outer: Timeline, _ change: () -> Void) -> Void)?
    /// A measure under way for Fit Cell to Art or New Pattern from Clips.
    @ObservationIgnored private(set) var fitting: Task<Void, Never>?

    @ObservationIgnored private var editor: Editor?
    @ObservationIgnored private var lockKey: UUID?
    /// The timeline the window showed when it opened.
    @ObservationIgnored private var cameFrom: UUID?

    var copies: ViewerCopyIndex? { editor?.copies() }
    var isActive: Bool { session != nil }
    var mode: WindowMode { session.map { .designingPattern($0.timelineID) } ?? .editing }

    func connect(_ editor: Editor) {
        self.editor = editor
    }

    // MARK: Opening

    /// Opens a pattern of the project.
    func open(_ timelineID: UUID) {
        if session?.timelineID == timelineID { card?.focus(); return }
        guard let editor, mayOpen(), let pattern = editor.project.read().timeline(id: timelineID), pattern.isPattern else { return }
        begin(PatternOpening(pattern: pattern, isNew: false), in: editor)
    }

    /// Makes an empty pattern with the settings of `timelineID` and opens it.
    func makeNew(like timelineID: UUID) {
        guard let editor, mayOpen() else { return }
        var made = editor.project.read()
        guard let id = made.addNewPattern(like: timelineID), let pattern = made.timeline(id: id) else { return }
        begin(PatternOpening(pattern: pattern, isNew: true), in: editor)
    }

    /// New Pattern from Clips: makes a pattern of copies of the clips, one
    /// ordinary step, and opens it; Cancel leaves it as first made. Its cell
    /// is fitted to all the art in its first frame, which is measured first.
    func makeNew(from clips: Set<UUID>, in timelineID: UUID, hidingOriginals: Bool) {
        guard let editor, mayOpen(), fitting == nil else { return }
        var trial = editor.project.read()
        guard let id = trial.newPattern(from: clips, in: timelineID, hidingOriginals: hidingOriginals) else {
            return RefusalNotice.shared.tellNoSoundInPattern()
        }
        fitting = Task { [weak self, trial, copies] in
            // Without a measure, as with media that can't be read, the cell
            // is a new pattern's.
            let measure = try? await PatternMeasuring(id, in: trial, copies: copies)?.measure(at: .zero)
            guard let self else { return }
            fitting = nil
            keepNew(from: clips, in: timelineID, hidingOriginals: hidingOriginals, fittedTo: measure?.points(countingAll: true) ?? [])
        }
    }

    /// Made again from the project as it is by now.
    private func keepNew(from clips: Set<UUID>, in timelineID: UUID, hidingOriginals: Bool, fittedTo points: [CGPoint]) {
        guard let editor, mayOpen() else { return }
        var made = editor.project.read()
        guard let id = made.newPattern(from: clips, in: timelineID, hidingOriginals: hidingOriginals) else { return }
        made.editPattern(id) { $0.fitCell(to: points, at: .zero) }
        editor.project.write(made)
        let stored = editor.project.read()
        guard stored.timeline(id: id) != nil else { return }
        // Recorded now, not as the window redraws, by when the session holds
        // steps back.
        editor.history.nameNextStep("New Pattern from Clips")
        editor.history.projectDidChange(stored)
        open(id)
    }

    /// Whether a designer may open: none is open in the project. Asked for a
    /// new one while a pattern is open, it says to finish that one; the
    /// second click of a double-click on New Pattern says nothing.
    private func mayOpen() -> Bool {
        if let session {
            if session.opened != nil || isChanged { RefusalNotice.shared.tell("Finish or cancel the pattern first to make another.") }
            card?.focus()
            return false
        }
        return editor?.history.refusesDesigner() != true
    }

    private struct PatternOpening {
        let pattern: Timeline
        let isNew: Bool
    }

    private func begin(_ opening: PatternOpening, in editor: Editor) {
        let id = opening.pattern.id, project = editor.project
        editor.stopPlaying()
        cameFrom = editor.shownTimeline()
        let session = PatternDesignSession(
            opening.pattern, isNew: opening.isNew,
            write: { pattern in project.edit { $0.updateTimeline(id) { $0 = pattern } } },
            isInGesture: { [weak history = editor.history] in history?.isInGesture ?? false },
            onHold: { [weak self] items in
                guard let self, let lockKey else { return }
                self.editor?.projectState?.keep(items, for: lockKey)
            }
        )
        editor.history.beginSession(hosting: id) { [weak session] project, step in session?.record(project, step: step) }
        if opening.isNew { project.edit { $0.timelines.append(opening.pattern) } }
        lockKey = editor.projectState?.lock(timeline: id, for: editor.windowID, keeping: opening.pattern.itemsUsed)
        showsLastFrame = false
        showsRipple = true
        openRipple = nil
        showing = PatternShowing(view, in: opening.pattern.frameSize)
        let card = DraftCard(
            title: "Pattern Designer: \(opening.pattern.name)", name: Design.ToolTone.patternDesigner.name, defaultHeight: 0, minimumHeight: 0,
            heightKey: Preferences.timelineHeight, undo: session.draftUndo, content: EmptyView(), isInPlace: true,
            exits: AnyView(DraftCardFooter(
                undo: session.draftUndo, cancelHelp: opening.isNew ? "Close without keeping the new pattern" : "Put the pattern back as it was and close",
                doneHelp: "Keep the pattern and close", onCancel: { [weak self] in self?.cancel() }, onDone: { [weak self] in self?.done() }
            )),
            onClose: { [weak self] in self?.cancel() }
        )
        card.onQuit = { [weak self] in self?.closeForQuitting() ?? true }
        self.card = card
        self.session = session
        editor.show(id)
        AccessibilityNotification.Announcement("Pattern Designer opened on \(opening.pattern.name)").post()
    }

    // MARK: While it is open

    /// Whether the window may show `timelineID`: while a pattern is being
    /// designed, only that one.
    func allowsShowing(_ timelineID: UUID) -> Bool {
        guard let session, session.timelineID != timelineID else { return true }
        RefusalNotice.shared.tell("Finish or cancel the pattern first to open another timeline.")
        return false
    }

    /// Follows the project: closes if the pattern is gone from it, as with
    /// one read again from the disk.
    func update(project: EditingProject) {
        guard let session else { return }
        guard let pattern = project.timeline(id: session.timelineID), pattern.isPattern else { return abandon() }
        let title = "Pattern Designer: \(pattern.name)"
        if let card, card.title != title { card.title = title }
    }

    /// What the viewer is to show of `timelineID`; nil for the timeline as it
    /// is.
    func showing(of timelineID: UUID) -> PatternShowing? {
        guard session?.timelineID == timelineID, view != .art, var showing else { return nil }
        showing.view = view
        showing.isAtRest = view == .pattern && !showsRipple
        return showing
    }

    /// Whether the viewer shows `pattern`, which has ripples, without them.
    /// Handles on its art go by where the layout puts it, so only the
    /// finished pattern, whose art isn't edited there, has them.
    func showsAtRest(_ pattern: Timeline) -> Bool {
        guard session?.timelineID == pattern.id, pattern.pattern?.ripples.contains(where: \.enabled) == true else { return false }
        return view == .neighbors || view == .pattern && !showsRipple
    }

    /// Show Ripple's switch: on, it goes to the finished pattern, where they
    /// are seen.
    var seesRipple: Bool {
        get { view == .pattern && showsRipple }
        set {
            showsRipple = newValue
            if newValue { view = .pattern }
        }
    }

    /// The ripple of `pattern` whose handles show, if any does.
    func handledRipple(of pattern: PatternSetup) -> Effect? {
        guard view == .pattern, showsRipple, let openRipple, let ripple = pattern.ripples.first(id: openRipple), RippleHandles.applies(to: ripple) else { return nil }
        return ripple
    }

    // MARK: The cell

    /// Fit Cell to Art, to the art shown at `time`.
    func fitCell(at time: CMTime) {
        guard let editor, let id = session?.timelineID, fitting == nil else { return }
        let project = editor.project.read()
        fitting = Task { [weak self, copies] in
            let measure = try? await PatternMeasuring(id, in: project, copies: copies)?.measure(at: time)
            guard let self else { return }
            fitting = nil
            guard session?.timelineID == id else { return }
            let points = measure?.points(countingAll: false) ?? []
            var isExact: Bool?
            var fitted = editor.project.read()
            fitted.editPattern(id) { isExact = $0.fitCell(to: points, at: time) }
            guard let isExact else {
                return RefusalNotice.shared.tell("There is no art at the playhead to fit the cell to. Art with a Join follows the cell and isn\u{2019}t counted.")
            }
            editor.project.write(fitted)
            if isExact {
                AccessibilityNotification.Announcement("Cell fitted to the art").post()
            } else {
                RefusalNotice.shared.tell("The cell holds the art, but this layout\u{2019}s shape can\u{2019}t meet it on every side.")
            }
        }
    }

    /// Check, and after it the next frame with a fault.
    func check(from time: CMTime, seek: @escaping (CMTime) -> Void) {
        guard let editor, let id = session?.timelineID else { return }
        checker.run(id, in: editor.project.read(), copies: copies, from: time, seek: seek)
    }

    var isChanged: Bool {
        guard let session, let editor else { return false }
        return session.isChanged(in: editor.project.read())
    }

    // MARK: Closing

    /// Done: keeps the pattern, already in the project, as one step.
    @discardableResult
    func done() -> Bool {
        close(keeping: true)
    }

    /// Cancel, the close button and ⌘W: puts the pattern back, asking first
    /// if it changed.
    func cancel() {
        guard isActive else { return }
        guard isChanged, let card else {
            close(keeping: false)
            return
        }
        card.askToDiscard { [weak self] in self?.close(keeping: false) }
    }

    private func closeForQuitting() -> Bool {
        guard let card, isChanged else { return close(keeping: session?.opened != nil) }
        switch card.askBeforeQuitting(canKeep: true) {
        case .keep: return close(keeping: true)
        case .discard: return close(keeping: false)
        case .stay: return false
        }
    }

    /// Closes, recording what was changed meanwhile: what was edited
    /// elsewhere, files imported among it, as a step, then the pattern's own
    /// changes as one on top (`ProjectHistory.endDesigner`). False, with a
    /// note and the designer left open, if the history can't keep the two
    /// apart.
    @discardableResult
    private func close(keeping: Bool) -> Bool {
        guard let session, let editor else { return true }
        do { try editor.history.checkCanEndDesigner() } catch {
            editor.history.onRefused?()
            return false
        }
        if let lockKey { editor.projectState?.unlock(lockKey) }
        lockKey = nil
        editor.stopPlaying()
        let current = editor.project.read(), elsewhere = session.withoutChanges(current)
        // The mode ends first, so the window may show another timeline.
        let back = cameFrom.flatMap { elsewhere.timeline(id: $0) == nil ? nil : $0 } ?? elsewhere.rootTimelineID
        let pattern = session.timelineID
        if let goBack, let outer = elsewhere.timeline(id: back) {
            goBack(pattern, outer) {
                end()
                editor.show(back)
            }
        } else {
            end()
            editor.show(back)
        }
        if keeping, !current.embeddedTimelines(in: back).contains(session.timelineID) { toReveal = session.timelineID }
        if !keeping, elsewhere != current { editor.project.write(elsewhere) }
        do {
            try editor.history.endDesigner(
                .session, elsewhere: elsewhere, designed: keeping ? editor.project.read() : elsewhere, name: session.opened == nil ? "New Pattern" : "Edit Pattern"
            )
        } catch {
            // Checked above, and nothing since changes it.
            assertionFailure("\(error)")
            editor.history.endSession()
        }
        return true
    }

    /// Closes with nothing put back or recorded: the project has moved on
    /// without the pattern.
    func abandon() {
        guard isActive else { return }
        if let lockKey { editor?.projectState?.unlock(lockKey) }
        lockKey = nil
        editor?.history.endSession()
        end()
    }

    private func end() {
        session = nil
        showing = nil
        cameFrom = nil
        gauge.clear()
        checker.clear()
        card?.end()
        card = nil
    }
}

extension ProjectHistory {
    /// Whether another designer has the project's steps held, so that one
    /// can't open now, saying so. The Pattern Designer lets one open over
    /// it on a clip of its pattern, `timelineID`. A drag is no designer: one
    /// left held after the button came up is ended (`settleGesture`), rather
    /// than taken for one.
    func refusesDesigner(on timelineID: UUID? = nil) -> Bool {
        if isInGesture, !isGestureQuiet, NSEvent.pressedMouseButtons == 0 { settleGesture() }
        guard isHoldingChanges, !hostsDesigners(on: timelineID) else { return false }
        RefusalNotice.shared.tell("Another designer is open. Finish or cancel it first.")
        return true
    }
}
