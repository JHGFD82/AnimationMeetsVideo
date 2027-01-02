import AppKit
import CoreMedia
import Observation
import SwiftUI

/// The graph editors open for an editor surface: floating HUD panels, one
/// per parameter (a layer's position, its volume, …) or several linked
/// into one on a shared timeline, so several can be open side by side, and
/// the Keyframe Designer, one clip's at a time, in a card along the bottom
/// of the editor window (`DraftCard`), as the motion designer is: the rest
/// of the editor is dimmed and takes no input while it is open. The surface
/// keeps `project` and `playhead` current and says how to edit and seek;
/// the panels' graphs read from here.
@MainActor @Observable
final class KeyframeGraphHUDs {
    private(set) var project = EditingProject.empty
    /// Where the playhead is parked; see `TimelineView.playheadTime`.
    var playhead: CMTime = .zero
    /// The player, which the graphs' playhead lines follow while it plays.
    @ObservationIgnored var playback: PlaybackModel?
    /// The editor window's undo, which ⌘Z in a panel undoes with: the
    /// graphs edit the editor's project, and a panel of its own would have
    /// nothing to undo.
    @ObservationIgnored weak var undoManager: UndoManager?
    /// Floating hosts don't inherit the editor's SwiftUI environment.
    /// Their fields and sliders need the same held edits and undo groups.
    @ObservationIgnored var projectState: ProjectState?
    @ObservationIgnored var history: ProjectHistory?
    /// The window the graphs are over, which may have a pattern open.
    @ObservationIgnored var windowID: UUID?

    @ObservationIgnored var onEdit: ((inout EditingProject) -> Void) -> Void = { _ in }
    @ObservationIgnored var onSeek: (CMTime) -> Void = { _ in }
    @ObservationIgnored var onTogglePlayback: () -> Void = {}
    /// Whether a tool picked in the viewer keeps Space from playing
    /// (`ViewerCanvasState.keepsSpaceFromPlaying`).
    @ObservationIgnored var keepsSpaceFromPlaying: () -> Bool = { false }
    /// Whether moving the pointer over a graph shows the frame under it in
    /// the viewer, without moving the playhead, as the timeline's skimming
    /// does. Shared by every graph, kept between launches; on unless
    /// turned off.
    var skims = UserDefaults.standard.object(forKey: Preferences.graphEditorSkimming) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(skims, forKey: Preferences.graphEditorSkimming)
            if !skims { playback?.endSkim() }
        }
    }

    /// Whether the Keyframe Designer goes outside its clip: the playhead
    /// may be anywhere on the timeline, and keyframes may be set before the
    /// clip and after it. Off at first, and as it was left while the window
    /// is open; turned off, the playhead comes back inside.
    var goesPastClip = false {
        didSet { if goesPastClip != oldValue { holdPlayhead(bringing: !goesPastClip) } }
    }

    /// Whether the loop region is selected in a graph's loop bar, for
    /// Delete. Picking keyframes in a graph lets go of it.
    var isLoopSelected = false

    /// C in a panel, and the region's own menu: the loop on or off, or with
    /// no region, one over `limits` (the parameter's clip, or the whole
    /// timeline), turned on, which shows the loop bars. Says which to
    /// VoiceOver.
    func toggleLoop(over limits: CMTimeRange, timeline: Timeline) {
        guard let loop = playback?.loop else { return }
        if loop.region != nil {
            loop.toggle()
        } else if let made = timeline.resolvedLoop(from: limits.start, to: limits.end, within: limits) {
            loop.draw(LoopRegion(start: made.start, end: made.end))
        } else {
            return
        }
        if loop.isOn { TimelineAreaLayout.showLoopRow() }
        AccessibilityNotification.Announcement(loop.isOn ? "Loop on" : "Loop off").post()
    }

    /// Delete with the region selected, and its menu's Delete Loop Region.
    func deleteLoop() {
        playback?.loop.remove()
        isLoopSelected = false
    }

    /// Where C in a panel makes a region when there is none: over the clip
    /// of the panel's (first) parameter, or the whole timeline for a
    /// layer's.
    private func loopLimits(of subject: Subject) -> (limits: CMTimeRange, timeline: Timeline)? {
        let timelineID: UUID
        let clip: TimelineClip?
        switch subject {
        case .graphs(let id):
            guard let key = links[id]?.keys.first, let axis = project.timeAxis(of: key) else { return nil }
            timelineID = key.timelineID
            clip = axis.clip
        case .designer(let key):
            timelineID = key.timelineID
            clip = designsOnPicture
                ? project.clipAndLayer(key.clipID, in: key.timelineID)?.clip : project.playedClip(id: key.clipID, in: key.timelineID)
        }
        guard let timeline = project.timeline(id: timelineID) else { return nil }
        return (GraphLoopBar.limits(clip: clip, timeline: timeline), timeline)
    }

    /// Shows the frame at `time` (a timeline time, on a frame) in the
    /// viewer while skimming is on; nil (the pointer gone from the plot)
    /// goes back to the playhead.
    func skim(to time: CMTime?) {
        guard skims, let time else {
            playback?.endSkim()
            return
        }
        // No further than the playhead may go.
        playback?.skim(to: playheadHold?.held(time) ?? time)
    }
    /// Space in a graph's panel plays or pauses, as it does in the main
    /// window: the viewer's shortcut for it only reaches the key window.
    @ObservationIgnored private var spaceMonitor: EventMonitor?
    @ObservationIgnored private var panels: [Subject: GraphPanel] = [:]
    @ObservationIgnored private var observers: [Subject: [NSObjectProtocol]] = [:]
    /// The graphs of each graph panel.
    private var links: [UUID: KeyframeGraphLink] = [:]
    /// The control each open Keyframe Designer drives.
    @ObservationIgnored private var designerFocus: [KeyframeDesignerKey: KeyframeDesignerFocus] = [:]
    /// The Keyframe Designer's card while it is open, which the surface
    /// draws, and the clip it shows.
    private(set) var designerCard: DraftCard?
    @ObservationIgnored private(set) var designerKey: KeyframeDesignerKey?
    /// What it holds the playhead to, as last worked out (`holdPlayhead`).
    @ObservationIgnored var playheadHold: PlayheadHold?
    /// Which designer the card is.
    @ObservationIgnored private var designerTone = Design.ToolTone.keyframeDesigner
    /// The Mask Designer's mask and how the viewer shows it, while it is
    /// open.
    private(set) var maskDesign: MaskDesign?
    /// Asks for the Mask Designer on a clip, and its mask when one is
    /// named. The surface answers as it next redraws, since it has the
    /// panels the card shows: with the project and timeline it shows then,
    /// which a closure set up as the window appeared doesn't know.
    func openMaskDesigner(_ key: KeyframeDesignerKey, mask: UUID? = nil) {
        maskDesignRequest = MaskDesignRequest(key: key, mask: mask)
    }

    private(set) var maskDesignRequest: MaskDesignRequest?

    struct MaskDesignRequest: Equatable {
        /// Tells asking again from asking once.
        let id = UUID()
        var key: KeyframeDesignerKey
        var mask: UUID?
    }
    /// The effect the Text Designer, or another that works on one
    /// (`EffectDesignerKind`), is open on.
    private(set) var effectDesign: EffectDesign?
    /// Asks for one of those designers on a clip, on `effect` when one is
    /// named, answered as the Mask Designer's is.
    func openEffectDesigner(_ kind: EffectDesignerKind, _ key: KeyframeDesignerKey, effect: UUID? = nil) {
        effectDesignRequest = EffectDesignRequest(kind: kind, key: key, effect: effect)
    }

    private(set) var effectDesignRequest: EffectDesignRequest?

    struct EffectDesignRequest: Equatable {
        /// Tells asking again from asking once.
        let id = UUID()
        var kind: EffectDesignerKind
        var key: KeyframeDesignerKey
        var effect: UUID?
    }

    /// The transition the Transition Designer is open on.
    private(set) var transitionDesign: TransitionDesign?
    /// Asks for the Transition Designer on a clip, on the transition at
    /// `edge` when one is named, answered as the Mask Designer's is.
    func openTransitionDesigner(_ key: KeyframeDesignerKey, edge: TransitionEdge? = nil) {
        transitionDesignRequest = TransitionDesignRequest(key: key, edge: edge)
    }

    private(set) var transitionDesignRequest: TransitionDesignRequest?

    struct TransitionDesign: Equatable {
        var clipID: UUID
        var edge: TransitionEdge
    }

    struct TransitionDesignRequest: Equatable {
        /// Tells asking again from asking once.
        let id = UUID()
        var key: KeyframeDesignerKey
        var edge: TransitionEdge?
    }

    /// Whether a designer is open that works on the picture, which leaves
    /// the viewer and the timeline working.
    var designsOnPicture: Bool { maskDesign != nil || effectDesign != nil || transitionDesign != nil }
    /// The designer's run, with its own undo, while it is open.
    private(set) var designerSession: KeyframeDesignSession?

    /// What a panel shows.
    private enum Subject: Hashable {
        case graphs(UUID)
        case designer(KeyframeDesignerKey)
    }

    /// A graph's height in a panel, which a linked graph adds to it.
    private static let graphHeight: CGFloat = 300

    /// Opens the parameter's graph editor, or brings forward the panel that
    /// has it.
    func show(_ key: ParameterKey) {
        if let link = links.values.first(where: { $0.keys.contains(key) }), let panel = panels[.graphs(link.id)] {
            panel.orderFront(nil)
            return
        }
        openGraphs(KeyframeGraphLink([key]))
    }

    /// Opens a clip's Keyframe Designer on `target` in its card, or gives
    /// the card the keyboard, turned to `target` when one is given. Another
    /// clip's designer open in the card gives way to this one, keeping its
    /// changes. Its changes reach the project as they are made, while the
    /// editor's history holds them back, with an undo of its own
    /// (`KeyframeDesignSession`), as the motion designer's do: Done keeps
    /// them as one step, and Cancel (or closing the card) puts the clip
    /// back as it was when the designer opened, asking first if anything
    /// changed, and leaves no step.
    func showDesigner(_ key: KeyframeDesignerKey, target: KeyframingTarget?) {
        if designerKey == key, let focus = designerFocus[key], let designerCard {
            if let target { focus.target = target }
            designerCard.focus()
            return
        }
        guard closeDesigner(), mayOpenDesigner(on: key.timelineID) else { return }
        guard let opened = project.clipAndLayer(key.clipID, in: key.timelineID).map({ KeyframeDesignSession.Parts(of: $0.clip) }) else { return }
        let session = beginSession(key, opened: opened)
        let focus = KeyframeDesignerFocus(target: target)
        designerFocus[key] = focus
        present(
            session, tone: .keyframeDesigner, defaultHeight: 480, minimumHeight: 400, heightKey: Preferences.keyframeDesignerCardHeight,
            content: KeyframeDesigner(
                hud: self, key: key, focus: focus, input: GraphInput()
            )
        )
        watchSpace()
    }

    /// Whether nothing else holds the project's steps, or what does is this
    /// window's Pattern Designer, on the timeline the clip is in.
    private func mayOpenDesigner(on timelineID: UUID) -> Bool {
        let lock = projectState?.timelineLocks.first { $0.timelineID == timelineID }
        if let lock, lock.window != windowID {
            projectState?.onRefused(.lockedTimeline(timelineID))
            return false
        }
        return history?.refusesDesigner(on: timelineID) != true
    }

    /// Starts a designer's run on `key`'s clip, the editor's history
    /// holding its changes back until it ends.
    private func beginSession(
        _ key: KeyframeDesignerKey, opened: KeyframeDesignSession.Parts, started: KeyframeDesignSession.Parts? = nil
    ) -> KeyframeDesignSession {
        let session = KeyframeDesignSession(
            key: key, opened: opened, started: started,
            write: { [weak self] parts in
                self?.onEdit { $0.editClip(key.clipID, in: key.timelineID) { parts.write(into: &$0) } }
            },
            isInGesture: { [weak history] in history?.isInGesture ?? false }
        )
        history?.beginSession { [weak session] project, step in session?.record(project, step: step) }
        return session
    }

    /// Puts a designer's card up over the editor, undoing with `session`.
    private func present<Content: View>(
        _ session: KeyframeDesignSession, tone: Design.ToolTone, defaultHeight: CGFloat, minimumHeight: CGFloat, heightKey: String, content: Content
    ) {
        designerTone = tone
        let card = DraftCard(
            title: title(of: .designer(session.key)), name: tone.name,
            defaultHeight: defaultHeight, minimumHeight: minimumHeight, heightKey: heightKey,
            undo: session.draftUndo,
            content: content
                .environment(self)
                .environment(projectState)
                .environment(\.projectHistory, history),
            exits: AnyView(DraftCardFooter(
                undo: session.draftUndo, cancelHelp: "Put the clip back as it was and close", doneHelp: "Keep the changes and close",
                onCancel: { [weak self] in self?.cancelDesigner() }, onDone: { [weak self] in self?.closeDesigner() }
            )),
            onClose: { [weak self] in self?.cancelDesigner() }
        )
        card.onQuit = { [weak self] in self?.closeDesignerForQuitting() ?? true }
        designerKey = session.key
        designerSession = session
        designerCard = card
        holdPlayhead(bringing: true)
    }

    /// Opens the Mask Designer (docs/mask-designer.md) on a clip's Combined
    /// Mask `maskID`, or its last, or a new one at the end of its stack,
    /// with `content` to show in the card. False when it can't.
    @discardableResult
    func showMaskDesigner<Content: View>(
        _ key: KeyframeDesignerKey, mask maskID: UUID?, @ViewBuilder content: (MaskDesign, KeyframeDesignSession) -> Content
    ) -> Bool {
        if let maskDesign, maskDesign.clipID == key.clipID, maskID == nil || maskDesign.maskID == maskID {
            designerCard?.focus()
            return true
        }
        guard closeDesigner(), mayOpenDesigner(on: key.timelineID), let clip = project.clipAndLayer(key.clipID, in: key.timelineID)?.clip else { return false }
        var edited = project
        let found = maskID ?? clip.effects.last { $0.kind == .combinedMask }?.id
        guard let mask = found ?? edited.addEffect(.combinedMask, toClip: key.clipID, in: key.timelineID),
              let started = edited.clipAndLayer(key.clipID, in: key.timelineID)?.clip
        else { return false }
        let session = beginSession(key, opened: .init(of: clip), started: .init(of: started))
        if found == nil {
            let parts = session.started
            onEdit { $0.editClip(key.clipID, in: key.timelineID) { parts.write(into: &$0) } }
        }
        let design = MaskDesign(clipID: key.clipID, maskID: mask)
        maskDesign = design
        present(
            session, tone: .maskDesigner, defaultHeight: 490, minimumHeight: 370, heightKey: Preferences.maskDesignerCardHeight,
            content: content(design, session)
        )
        watchSpace()
        return true
    }

    /// Opens the designer `kind` on a clip's effect `effectID`, or with nil
    /// on one it adds (`EffectDesignerKind.adds`), with `content` to show in
    /// the card, given that effect. False when it can't.
    @discardableResult
    func showEffectDesigner<Content: View>(
        _ kind: EffectDesignerKind, _ key: KeyframeDesignerKey, effect effectID: UUID?, @ViewBuilder content: (UUID, KeyframeDesignSession) -> Content
    ) -> Bool {
        if let effectID, effectDesign == EffectDesign(kind: kind, clipID: key.clipID, effectID: effectID) {
            designerCard?.focus()
            return true
        }
        guard closeDesigner(), mayOpenDesigner(on: key.timelineID), let clip = project.clipAndLayer(key.clipID, in: key.timelineID)?.clip else { return false }
        var edited = project
        guard let worked = effectID ?? kind.adds.flatMap({ edited.addEffect($0, toClip: key.clipID, in: key.timelineID) }),
              let started = edited.clipAndLayer(key.clipID, in: key.timelineID)?.clip, started.effect(id: worked) != nil
        else { return false }
        let session = beginSession(key, opened: .init(of: clip), started: .init(of: started))
        if effectID == nil {
            let parts = session.started
            onEdit { $0.editClip(key.clipID, in: key.timelineID) { parts.write(into: &$0) } }
        }
        effectDesign = EffectDesign(kind: kind, clipID: key.clipID, effectID: worked)
        present(
            session, tone: kind.tone, defaultHeight: kind.defaultHeight, minimumHeight: kind.minimumHeight, heightKey: kind.heightKey,
            content: content(worked, session)
        )
        watchSpace()
        return true
    }

    /// Opens the Transition Designer (docs/transition-designer.md) on the
    /// transition at `edge` of a clip, with `content` to show in the card,
    /// or turns it there when it is open on the clip already. False when it
    /// can't.
    @discardableResult
    func showTransitionDesigner<Content: View>(
        _ key: KeyframeDesignerKey, edge: TransitionEdge, @ViewBuilder content: (KeyframeDesignSession) -> Content
    ) -> Bool {
        if let transitionDesign, transitionDesign.clipID == key.clipID, designerKey == key {
            self.transitionDesign?.edge = edge
            holdPlayhead(bringing: true)
            designerCard?.focus()
            return true
        }
        guard closeDesigner(), mayOpenDesigner(on: key.timelineID), let clip = project.clipAndLayer(key.clipID, in: key.timelineID)?.clip,
              clip.transition(at: edge) != nil
        else { return false }
        let session = beginSession(key, opened: .init(of: clip, withTransitions: true))
        transitionDesign = TransitionDesign(clipID: key.clipID, edge: edge)
        present(
            session, tone: .transitionDesigner, defaultHeight: 440, minimumHeight: 330, heightKey: Preferences.transitionDesignerCardHeight,
            content: content(session)
        )
        watchSpace()
        return true
    }

    /// Whether the designer's clip differs from how it was when it opened.
    var isDesignerChanged: Bool {
        designerSession?.isChanged(in: projectState?.value ?? project) ?? false
    }

    /// Done: keeps the changes, already in the project, as one step of the
    /// editor's, and closes the designer's card, if it is open. False, with
    /// a beep and the designer left open, if the history can't record them
    /// apart from the edits made elsewhere (`ProjectHistory.endDesigner`).
    @discardableResult
    func closeDesigner() -> Bool {
        guard let designerCard else { return true }
        history?.settleGesture()
        // A mask or a Color made to work on and left as it was isn't kept.
        if let designerSession, designerSession.started != designerSession.opened, !isDesignerChanged { designerSession.revert() }
        if let designerSession, !endSession(of: designerSession) { return false }
        designerCard.end()
        self.designerCard = nil
        if let designerKey { forget(.designer(designerKey)) }
        designerKey = nil
        designerSession = nil
        maskDesign = nil
        effectDesign = nil
        transitionDesign = nil
        holdPlayhead()
        return true
    }

    /// Records what was changed while the designer was open: first what
    /// was edited elsewhere, as a step of its own, then the designer's
    /// changes on top, so undoing them keeps the other edits, as the
    /// motion designer does. False if refused, with nothing changed.
    private func endSession(of session: KeyframeDesignSession) -> Bool {
        guard let history else { return true }
        guard let current = history.current?() else {
            history.endSession()
            return true
        }
        var elsewhere = current
        elsewhere.editClip(session.key.clipID, in: session.key.timelineID) { session.opened.write(into: &$0) }
        do {
            try history.endDesigner(.session, elsewhere: elsewhere, designed: current, name: designerTone.name)
            return true
        } catch {
            history.onRefused?()
            return false
        }
    }

    /// Cancel, the close button and ⌘W: closes, asking first when the clip
    /// has changed (`DraftCard.askToDiscard`), and putting it back.
    func cancelDesigner() {
        guard let designerCard else { return }
        history?.settleGesture()
        guard isDesignerChanged else {
            // What it made to work on goes too.
            if let designerSession, designerSession.started != designerSession.opened { discardDesignerChanges() } else { closeDesigner() }
            return
        }
        designerCard.askToDiscard { [weak self] in self?.discardDesignerChanges() }
    }

    /// Puts what the designer changes of its clip back as it was when the
    /// designer opened, and closes, leaving no step.
    @discardableResult
    func discardDesignerChanges() -> Bool {
        designerSession?.revert()
        return closeDesigner()
    }

    /// Before the app quits: closes, asking first when the clip changed
    /// whether to keep or discard the changes; false to stay open.
    private func closeDesignerForQuitting() -> Bool {
        guard let designerCard else { return true }
        guard isDesignerChanged else { return closeDesigner() }
        switch designerCard.askBeforeQuitting(canKeep: true) {
        case .keep: return closeDesigner()
        case .discard: return discardDesignerChanges()
        case .stay: return false
        }
    }

    private func openGraphs(_ link: KeyframeGraphLink) {
        links[link.id] = link
        let input = GraphInput()
        let host = GraphHostingView(rootView: KeyframeGraphStack(hud: self, link: link, input: input)
            .environment(projectState)
            .environment(\.projectHistory, history))
        host.input = input
        let count = CGFloat(link.keys.count)
        open(
            .graphs(link.id), content: host, size: NSSize(width: 520, height: Self.graphHeight * count),
            minimum: NSSize(width: 360, height: 220 * count)
        )
    }

    private func open(_ subject: Subject, content: NSView, size: NSSize, minimum: NSSize) {
        if let panel = panels[subject] {
            panel.orderFront(nil)
            return
        }
        let key = subject
        let panel = GraphPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable, .utilityWindow, .hudWindow],
            backing: .buffered,
            defer: false
        )
        panel.editorUndo = { [weak self] in self?.undoManager }
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = true
        panel.isReleasedWhenClosed = false
        // Drags inside belong to the graph; the panel moves by its title
        // bar only. HUD panels otherwise move from anywhere on them.
        panel.isMovableByWindowBackground = false
        panel.contentMinSize = minimum
        panel.title = title(of: key)
        panel.contentView = content
        watchSpace()
        place(panel)
        observers[key] = [NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: panel, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.forget(key) }
        }]
        panels[key] = panel
        panel.orderFront(nil)
    }

    /// Keeps the graphs current, retitles panels whose layer was renamed,
    /// and closes those whose layer is gone; a linked graph whose layer is
    /// gone leaves its panel.
    func update(project: EditingProject) {
        self.project = project
        for link in links.values {
            let kept = link.keys.filter { project.components(of: $0) != nil }
            if kept.count != link.keys.count, !kept.isEmpty { link.keys = kept }
        }
        for (key, panel) in panels {
            if !exists(key) {
                panel.close()
            } else {
                let title = title(of: key)
                if panel.title != title { panel.title = title }
            }
        }
        if let designerKey, let designerCard {
            if !exists(.designer(designerKey)) {
                closeDesigner()
            } else {
                let title = title(of: .designer(designerKey))
                if designerCard.title != title { designerCard.title = title }
                holdPlayhead()
            }
        }
    }

    /// Works on what the surface shows, from when it appears until
    /// `disconnect`. `onEdit` is the surface's to set, for each view of the
    /// project's music it shows.
    func connect(
        playback: PlaybackModel, undoManager: UndoManager?, projectState: ProjectState?, history: ProjectHistory?, windowID: UUID?,
        onSeek: @escaping (CMTime) -> Void
    ) {
        self.playback = playback
        self.undoManager = undoManager
        self.projectState = projectState
        self.history = history
        self.windowID = windowID
        self.onSeek = onSeek
        onTogglePlayback = { playback.togglePlayback() }
    }

    /// Closes every panel and lets go of the surface, which has
    /// disappeared: what these are set to holds it, and its state holds
    /// this, so kept they would keep it, and the project, alive.
    func disconnect() {
        closeAll()
        onEdit = { _ in }
        onSeek = { _ in }
        onTogglePlayback = {}
        projectState = nil
        history = nil
    }

    func closeAll() {
        for panel in Array(panels.values) { panel.close() }
        closeDesigner()
    }

    // MARK: Linking

    /// The other open graph panels whose graphs can join `id`'s, with their
    /// titles.
    func linkCandidates(for id: UUID) -> [(id: UUID, title: String)] {
        guard let link = links[id] else { return [] }
        return links.values
            .filter { link.canLink($0) && panels[.graphs($0.id)] != nil }
            .map { ($0.id, title(of: .graphs($0.id))) }
            .sorted { $0.title < $1.title }
    }

    /// Links the graphs of panel `source` into panel `target`, under its
    /// own, and closes `source`. The panel grows by the graphs it takes
    /// in, its top staying put, within the screen; their time fits them all.
    func link(_ source: UUID, into target: UUID) {
        guard source != target, let from = links[source], let into = links[target], into.canLink(from),
              let panel = panels[.graphs(target)]
        else { return }
        let added = from.keys.filter { !into.keys.contains($0) }
        into.keys += added
        into.viewport.times = nil
        panels[.graphs(source)]?.close()
        resize(panel, toHold: into.keys.count)
        panel.title = title(of: .graphs(target))
        panel.makeKeyAndOrderFront(nil)
        AccessibilityNotification.Announcement("Linked \(added.count == 1 ? "a graph" : "\(added.count) graphs"); \(into.keys.count) graphs now share one timeline").post()
    }

    /// Takes a linked graph out of panel `id` into a panel of its own; the
    /// panel it leaves shrinks by it.
    func unlink(_ key: ParameterKey, from id: UUID) {
        guard let link = links[id], link.isLinked, let panel = panels[.graphs(id)] else { return }
        link.keys.removeAll { $0 == key }
        link.viewport.times = nil
        resize(panel, toHold: link.keys.count)
        panel.title = title(of: .graphs(id))
        openGraphs(KeyframeGraphLink([key]))
    }

    /// Sizes a graph panel for `count` graphs, its top where it was.
    private func resize(_ panel: NSPanel, toHold count: Int) {
        let graphs = CGFloat(max(count, 1))
        panel.contentMinSize = NSSize(width: 360, height: 220 * graphs)
        var frame = panel.frame
        let visible = panel.screen?.visibleFrame ?? frame
        let chrome = frame.height - panel.contentLayoutRect.height
        let height = min(Self.graphHeight * graphs + chrome, visible.height)
        frame.origin.y = max(frame.maxY - height, visible.minY)
        frame.size.height = height
        panel.setFrame(frame, display: true, animate: !Design.Motion.isReduced)
    }

    // MARK: Panels

    /// Starts listening for Space in the graphs' panels and the Keyframe
    /// Designer's card, once. Space plays or pauses, C turns the loop on
    /// or off, [ and ] move its start or end to the playhead, and while
    /// the loop region is selected, Delete deletes it and Escape lets go
    /// of it: in a panel, or the card's window, not while text is typed or
    /// a control has the keys. Delete and Escape otherwise go on to the
    /// graph, for its keyframes.
    private func watchSpace() {
        guard spaceMonitor == nil else { return }
        spaceMonitor = EventMonitor(.keyDown) { [weak self] event in
            enum Key { case space, loop, edge(LoopRegion.Edge), delete, escape }
            let character = event.charactersIgnoringModifiers?.lowercased() ?? ""
            let key: Key? = switch (event.keyCode, character) {
            case (49, _): .space
            case (51, _), (117, _): .delete
            case (53, _): .escape
            case (_, "c"): .loop
            case (_, "["): .edge(.start)
            case (_, "]"): .edge(.end)
            default: nil
            }
            guard let key, event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty,
                  let window = event.window, !(window.firstResponder is NSText), !event.isForFocusedControl
            else { return false }
            guard let self, let subject = panels.first(where: { $0.value === window })?.key
                ?? designerKey.flatMap({ self.designerCard?.window === window ? .designer($0) : nil })
            else { return false }
            switch key {
            case .space:
                if keepsSpaceFromPlaying(), playback?.isPlaying != true {
                    // The card's window has the viewer, whose hand it is.
                    return panels[subject] != nil
                }
                onTogglePlayback()
            case .loop:
                guard let found = loopLimits(of: subject) else { return false }
                toggleLoop(over: found.limits, timeline: found.timeline)
            case .edge(let edge):
                guard let found = loopLimits(of: subject), let loop = playback?.loop else { return false }
                loop.setEdge(edge, to: found.timeline.snappedToFrame(playhead), on: found.timeline, within: found.limits)
            case .delete:
                guard isLoopSelected, playback?.loop.region != nil else { return false }
                deleteLoop()
            case .escape:
                guard isLoopSelected else { return false }
                isLoopSelected = false
            }
            return true
        }
    }

    private func exists(_ subject: Subject) -> Bool {
        switch subject {
        case .graphs(let id): links[id]?.keys.contains { project.components(of: $0) != nil } == true
        case .designer(let key): project.clipAndLayer(key.clipID, in: key.timelineID) != nil
        }
    }

    private func forget(_ key: Subject) {
        for observer in observers.removeValue(forKey: key) ?? [] {
            NotificationCenter.default.removeObserver(observer)
        }
        panels.removeValue(forKey: key)
        switch key {
        case .graphs(let id): links.removeValue(forKey: id)
        case .designer(let key): designerFocus.removeValue(forKey: key)
        }
        // The keys are only for panels; the next one to open listens again.
        // Kept, every editor that had opened one left a monitor that ran on
        // each key press for the rest of the session (code-review-notes.md,
        // F130).
        if panels.isEmpty, designerCard == nil {
            spaceMonitor?.stop()
            spaceMonitor = nil
        }
    }

    /// Whether the panels' key monitor is installed, for a test.
    var isListeningForKeys: Bool { spaceMonitor != nil }

    private func title(of subject: Subject) -> String {
        switch subject {
        case .graphs(let id):
            let titles = (links[id]?.keys ?? []).map { project.parameterTitle(of: $0) }
            return titles.count > 1 ? "Linked: \(titles.joined(separator: ", "))" : titles.first ?? "Graph"
        case .designer(let key):
            return "\(designerTone.name): \(project.clipName(key.clipID, in: key.timelineID))"
        }
    }

    /// Near the top right of the main window, each new panel stepped down
    /// from the last so none hides another.
    private func place(_ panel: NSPanel) {
        guard let window = NSApp.mainWindow ?? NSApp.keyWindow else {
            panel.center()
            return
        }
        let step = CGFloat(panels.count % 8) * 26
        let frame = window.frame
        panel.setFrameTopLeftPoint(NSPoint(
            x: frame.maxX - panel.frame.width - 40 - step,
            y: frame.maxY - 80 - step
        ))
    }
}

/// A graph editor's panel, which undoes with the editor window's undo
/// manager, as a timeline window does (`SharedUndoWindow`): its own had
/// nothing on it, so ⌘Z was greyed out until the main window was clicked.
private final class GraphPanel: NSPanel {
    var editorUndo: () -> UndoManager? = { nil }
    override var undoManager: UndoManager? { editorUndo() ?? super.undoManager }
}

/// Hosts a graph without letting a mouse down on it move the window: a
/// hosting view's see-through parts otherwise say it may, and the panel
/// then moves instead of the graph seeing the drag. The first click on a
/// panel that isn't in front goes to the graph too.
private final class GraphHostingView<Content: View>: NSHostingView<Content> {
    var input: GraphInput?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Scrolling moves the graph, which SwiftUI has no modifier for here.
    override func scrollWheel(with event: NSEvent) {
        guard let input else { return super.scrollWheel(with: event) }
        let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 10
        let point = convert(event.locationInWindow, from: nil)
        input.scroll = GraphInput.Scroll(
            dx: event.scrollingDeltaX * scale, dy: event.scrollingDeltaY * scale, phase: ScrollInputPhase(event),
            location: CGPoint(x: point.x, y: isFlipped ? point.y : bounds.height - point.y)
        )
    }
}

/// Hands the scrolling over a graph in the window's own views (the Keyframe
/// Designer's card) to the graph, as `GraphHostingView` does in a panel:
/// SwiftUI has no modifier for it. Only scrolling over its view, which
/// spans the graph and not the card's sidebar, whose scroll view keeps
/// its own.
struct GraphScrollMonitor: EventMonitoring {
    let input: GraphInput

    func update(_ view: MonitorView) { view.input = input }

    final class MonitorView: EventMonitorView {
        var input: GraphInput?

        override var pointerEvents: NSEvent.EventTypeMask { .scrollWheel }

        override func hear(_ event: NSEvent, in window: NSWindow) -> Bool {
            guard let input, let location = event.globalLocation, isUnder(event), !WindowInputBlock.isBlocked(self) else { return false }
            let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 10
            input.scroll = GraphInput.Scroll(
                dx: event.scrollingDeltaX * scale, dy: event.scrollingDeltaY * scale, phase: ScrollInputPhase(event), location: location
            )
            return true
        }
    }
}

/// Input a graph's panel hands to its graph.
@MainActor @Observable
final class GraphInput {
    struct Scroll: Equatable {
        let id = UUID()
        /// Points, positive rightward and downward as the content moves.
        var dx: CGFloat
        var dy: CGFloat
        /// For time's edge to know when to spring back.
        var phase = ScrollInputPhase.wheel
        /// Where the pointer is, from the panel's top left, for linked
        /// graphs to tell which one it is over.
        var location: CGPoint?
    }

    var scroll: Scroll?
}
