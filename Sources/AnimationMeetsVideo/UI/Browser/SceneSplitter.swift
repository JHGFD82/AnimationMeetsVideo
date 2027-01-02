import AppKit
import CoreMedia
import Observation
import SwiftUI

/// The scene splitter: a popover beside the browser, drawn in the editor
/// window (`WindowPopover`), for splitting an asset's scenes and merging
/// them, by hand at a frame or by the cut sensitivity of a
/// stretch. It shows what is selected in the browser, as an inspector
/// does, follows it, and has the browser show what is picked here. Every change is made at once as its own undo
/// step, and the timeline clips cut from those scenes are split and joined
/// with them (`EditingProject.followSceneCuts`); a change that would put
/// animated clips into timelines of their own asks first. See
/// docs/scene-cuts.md, "The scene splitter".
@MainActor
@Observable
final class SceneSplitter {
    /// What the splitter shows: a stretch of an asset's original time,
    /// filled out to the scenes that overlap it, so splitting or merging
    /// inside it never moves the view.
    struct Focus: Equatable {
        var assetID: UUID
        var start: CMTime
        var end: CMTime
    }

    /// A change that would put clips into timelines of their own, waiting
    /// for the person to agree to it.
    struct PendingEdit: Identifiable {
        let id = UUID()
        var clipCount: Int
        var change: (inout SceneEdits) -> Void
    }

    enum Side { case previous, next }

    /// What is picked here for the browser to show as picked too.
    struct Lead: Equatable {
        /// Goes up with each, so the same scenes picked again count.
        var count: Int
        /// Picked by the person, not carried through an edit.
        var isPick: Bool
        /// Whether the pick has a scene in it that wasn't picked before,
        /// for the browser to point out: a click on one lit already has not.
        var isNew: Bool
    }

    private(set) var project = EditingProject.empty
    private(set) var focus: Focus?
    private(set) var isOpen = false
    /// Every scene of the focused asset, with the sensitivity being
    /// dragged applied when there is one.
    private(set) var allScenes: [SceneRange] = []
    /// The scenes that overlap the focus, in order.
    private(set) var scenes: [SceneRange] = []
    /// Each scene's index in `allScenes`, by ID, worked out once per
    /// refresh: a scene's ID is a string made each time it is asked for,
    /// so finding one by searching was a cost paid at every redraw.
    @ObservationIgnored private var indexByID: [String: Int] = [:]
    /// The scenes picked in the panel, by ID, which Merge joins. Seeded
    /// from the browser's picks, and kept through edits by the footage
    /// picked (`held`): both halves of a scene that is split.
    private(set) var selection = BrowserSelection<String>()
    /// The last pick made here; nil while what is picked is what the
    /// browser had.
    private(set) var lead: Lead?
    @ObservationIgnored private var leadCount = 0
    /// The footage picked, in original time, however it is cut now.
    @ObservationIgnored private var held: [CMTimeRange] = []
    /// What the browser was last told or told this is picked.
    @ObservationIgnored private var mirrored: Set<String> = []
    /// Picks given that haven't been looked for among the scenes yet.
    @ObservationIgnored private var isSeeding = false
    /// Set when the one scene there was is picked, as nothing was given:
    /// whether the video's scenes had been found by then.
    @ObservationIgnored private var pickedOnly: Bool?
    /// The marker: the frame last clicked or stepped to, in the asset's
    /// original time. Skimming shows other frames without moving it; only
    /// a click, the arrow keys and playing do. Never saved.
    private(set) var marker: CMTime?
    /// Where the pointer is skimming, in seconds into the stretch shown;
    /// nil when it isn't over the strip.
    private(set) var skimming: Double?
    /// How far the strip is zoomed in: 1 fits the whole stretch.
    private(set) var zoom: Double = 1
    var pendingEdit: PendingEdit?
    /// The sensitivity under the pointer while its slider is dragged:
    /// shown, not applied until it is let go.
    private(set) var draftSensitivity: Double?
    /// Whether skimming and playing are heard. Kept between sessions.
    var isSoundOn: Bool {
        didSet {
            UserDefaults.standard.set(isSoundOn, forKey: Preferences.sceneSplitterSound)
            skim.soundOverride = isSoundOn
        }
    }

    /// Its own player and sound grains, so the viewer and the browser's
    /// skimming are left alone.
    let skim = BrowserSkim()
    /// The detected scores of each asset (`AssetAnalysis.tracks`).
    @ObservationIgnored var sceneTracks: () -> [UUID: ChangeScoreTrack] = { [:] }
    @ObservationIgnored var onEdit: ((inout EditingProject) -> Void) -> Void = { _ in }
    /// Keeps a frame of a video, at a time of it, as a still.
    @ObservationIgnored var onFreezeFrame: (MediaClip, CMTime) -> Void = { _, _ in }
    /// How wide the strip is on screen, which sets how far it can zoom.
    @ObservationIgnored var stripWidth: CGFloat = 560
    /// The editor window it is drawn in, whose keys it takes while open.
    @ObservationIgnored weak var window: NSWindow?
    /// The window it has to itself, while it is in one
    /// (`SceneSplitterWindow`): the keys it takes are that one's then.
    weak var ownWindow: NSWindow?
    var isInOwnWindow: Bool { ownWindow != nil }
    @ObservationIgnored private var keyMonitor: EventMonitor?

    private static let skimItem = AnyHashable("sceneSplitter")
    /// The most the strip zooms in to: this many points a frame.
    static let widestFrame: Double = 24

    init() {
        isSoundOn = UserDefaults.standard.object(forKey: Preferences.sceneSplitterSound) as? Bool ?? true
        skim.soundOverride = isSoundOn
    }

    // MARK: - What it shows

    var media: MediaClip? { focus.flatMap { project.mediaClip(id: $0.assetID) } }
    var track: ChangeScoreTrack? { focus.flatMap { sceneTracks()[$0.assetID] } }

    /// From the start of the first scene shown to the end of the last.
    var span: (start: CMTime, end: CMTime)? { scenes.span }

    /// How long the stretch shown lasts, in seconds.
    var length: Double {
        guard let span else { return 0 }
        return max(CMTimeSubtract(span.end, span.start).seconds, 0)
    }

    var frameRate: Double {
        guard let rate = media?.frameRate, rate > 0 else { return 30 }
        return rate
    }

    /// Whether there is a picture of the footage to show.
    var isShowingPicture: Bool { isOpen && skim.isActive }

    private var isPlaying: Bool { skim.isPlaying && skim.target?.item == Self.skimItem }

    /// The marker in seconds into the stretch; while playing, where play
    /// has reached, since the marker rides along.
    var markerSeconds: Double? {
        if isPlaying { return skim.seconds }
        guard let span, let marker else { return nil }
        return CMTimeSubtract(marker, span.start).seconds
    }

    /// The frame the picture shows, in seconds into the stretch: the one
    /// skimmed to, else the marker's.
    var shownSeconds: Double? {
        isPlaying ? markerSeconds : (skimming ?? markerSeconds)
    }

    func time(atSeconds seconds: Double) -> CMTime {
        CMTimeAdd(span?.start ?? .zero, CMTime(seconds: seconds, preferredTimescale: 6000))
    }

    var markerTime: CMTime? { markerSeconds.map(time(atSeconds:)) }

    /// The scene a moment is in; the last one for the very end.
    func scene(at time: CMTime) -> SceneRange? {
        scenes.last { CMTimeCompare($0.start, time) <= 0 } ?? scenes.first
    }

    /// A scene's number among all of its asset's, as the browser counts.
    func number(of scene: SceneRange) -> Int? {
        indexByID[scene.id].map { $0 + 1 }
    }

    /// The sensitivity the slider shows: the one being dragged, or the one
    /// in force at the middle of the stretch.
    var sensitivity: Double {
        if let draftSensitivity { return draftSensitivity }
        guard let span, let edits = media?.sceneEdits else { return project.defaultSensitivity }
        let middle = CMTimeMultiplyByRatio(CMTimeAdd(span.start, span.end), multiplier: 1, divisor: 2)
        return SceneDetector.sensitivity(at: middle, defaultSensitivity: project.defaultSensitivity, edits: edits)
    }

    /// The frame the picture shows, as a still in Assets (⌥F).
    func addFreezeFrame() {
        guard let media, let shownSeconds else { return }
        onFreezeFrame(media, time(atSeconds: shownSeconds))
    }

    // MARK: - Opening

    /// Opens the popover on `focus` with `selecting` (scene IDs) picked,
    /// or turns it there if it is open.
    func show(_ focus: Focus?, selecting ids: [String] = []) {
        if let focus { setFocus(focus, selecting: ids) }
        if !isOpen {
            isOpen = true
            watchKeys()
        }
        refresh()
    }

    func close() {
        guard isOpen else { return }
        keyMonitor?.stop()
        keyMonitor = nil
        isOpen = false
        pendingEdit = nil
        draftSensitivity = nil
        skimming = nil
        skim.end()
    }

    /// Closes it where it is over the editor, which a click in the browser
    /// goes back to; in a window of its own it is in nobody's way.
    func putAway() {
        if !isInOwnWindow { close() }
    }

    /// Shows `focus` as if open, without taking keys, for a picture of the
    /// view (`UISnapshots`) and tests.
    func openForPreview(_ focus: Focus, selecting ids: [String] = []) {
        setFocus(focus, selecting: ids)
        isOpen = true
        refresh()
    }

    /// Shows what the browser has picked: `focus`, with the scenes
    /// `selecting` picked here too. Nil, or anything but video, leaves the
    /// splitter on what it showed.
    func follow(_ focus: Focus?, selecting ids: [String] = []) {
        guard let focus else { return }
        setFocus(focus, selecting: ids)
        refresh()
    }

    private func setFocus(_ focus: Focus, selecting ids: [String]) {
        if focus != self.focus {
            self.focus = focus
            marker = focus.start
            zoom = 1
            draftSensitivity = nil
            pendingEdit = nil
            skimming = nil
        }
        var picked = BrowserSelection<String>()
        for id in ids { picked.commandClick(id) }
        selection = picked
        lead = nil
        isSeeding = true
    }

    /// The stretches of the scenes picked, for the browser to pick its
    /// clips of them.
    var pickedStretches: [CMTimeRange] {
        scenes.filter { selection.contains($0.id) }.map { CMTimeRange(start: $0.start, end: $0.end) }
    }

    private func leadBrowser(isPick: Bool, isNew: Bool = false) {
        mirrored = selection.items
        leadCount += 1
        lead = Lead(count: leadCount, isPick: isPick, isNew: isNew)
    }

    /// Settles what is picked among the scenes as they are now: those just
    /// given, or those the footage picked is in since an edit.
    private func settleSelection(tracked: Bool) {
        if let before = pickedOnly, before != tracked { isSeeding = true; selection = BrowserSelection() }
        if isSeeding {
            isSeeding = false
            pickedOnly = nil
            selection.keep(only: scenes.map(\.id))
            // A video of one scene is picked in the browser as itself.
            if selection.items.isEmpty, scenes.count == 1 {
                selection.click(scenes[0].id)
                pickedOnly = tracked
            }
            held = pickedStretches
            mirrored = selection.items
            return
        }
        let ids = scenes.filter { scene in
            held.contains { CMTimeCompare(scene.start, $0.end) < 0 && CMTimeCompare(scene.end, $0.start) > 0 }
        }.map(\.id)
        selection.mirror(ids)
        // A sensitivity being dragged makes no scenes the browser has.
        if draftSensitivity == nil, selection.items != mirrored { leadBrowser(isPick: false) }
    }

    /// Keeps it current with the project, after any edit, undo or redo.
    /// The scenes are worked out again only when what they come from
    /// changed: the asset (its edits) or the project's default sensitivity.
    func update(project: EditingProject) {
        let old = self.project
        self.project = project
        guard let focus else { return }
        let media = project.mediaClip(id: focus.assetID)
        if media == nil { self.focus = nil }
        if media != old.mediaClip(id: focus.assetID) || project.defaultSensitivity != old.defaultSensitivity {
            refresh()
        }
    }

    private var skimTarget: BrowserSkim.Target? {
        guard let media, let span else { return nil }
        return BrowserSkim.Target(item: Self.skimItem, clip: media, start: span.start, duration: CMTimeSubtract(span.end, span.start))
    }

    /// Works out the scenes again, and keeps the picture on the stretch
    /// shown, at the marker. Called too when an asset's scenes are found
    /// while the panel is open. Nothing is worked out while it is closed:
    /// opening it does that.
    func refresh() {
        guard isOpen else { return }
        guard let focus, media != nil else {
            allScenes = []
            scenes = []
            // The video went (removed, or undone away): its picture and
            // sound, playing or not, go with it.
            skimming = nil
            skim.end()
            return
        }
        let track = sceneTracks()[focus.assetID]
        var all = project.scenes(ofAsset: focus.assetID, track: track)
        if let draftSensitivity, let committed = Self.overlapping(all, focus).span {
            all = project.scenesPreviewing(ofAsset: focus.assetID, track: track, applying: {
                $0.applySensitivity(draftSensitivity, from: committed.start, to: committed.end)
            })
        }
        allScenes = all
        indexByID = Dictionary(all.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        scenes = Self.overlapping(all, focus)
        settleSelection(tracked: track != nil)
        guard let span, let target = skimTarget else { return }
        if marker.map({ CMTimeCompare($0, span.start) < 0 || CMTimeCompare($0, span.end) > 0 }) ?? true {
            marker = span.start
        }
        zoom = min(zoom, maximumZoom)
        guard skim.target != target, let seconds = shownSeconds else { return }
        skim.skim(target, at: seconds, audible: false)
    }

    private static func overlapping(_ scenes: [SceneRange], _ focus: Focus) -> [SceneRange] {
        scenes.filter { CMTimeCompare($0.end, focus.start) > 0 && CMTimeCompare($0.start, focus.end) < 0 }
    }

    // MARK: - The marker and skimming

    /// The pointer over the strip at `seconds` into the stretch, or gone
    /// from it (nil): the picture and its line follow it from frame to
    /// frame, and go back to the marker when it leaves. Play isn't
    /// interrupted.
    func hover(atSeconds seconds: Double?) {
        guard !isPlaying, let target = skimTarget else { return }
        let onFrame = seconds.map(secondsOnFrame)
        // Still over the same frame: nothing to show again.
        guard onFrame == nil || onFrame != skimming || skim.target != target else { return }
        skimming = onFrame
        if let skimming {
            skim.skim(target, at: skimming)
        } else if let markerSeconds {
            skim.skim(target, at: markerSeconds, audible: false)
        }
    }

    /// A click on the strip: the marker goes to the frame clicked, and the
    /// scene there is picked as a click, Shift-click or Command-click picks.
    func click(atSeconds seconds: Double, modifiers: NSEvent.ModifierFlags = []) {
        placeMarker(atSeconds: seconds)
        guard let marker, let scene = scene(at: marker) else { return }
        pick(scene, modifiers: modifiers)
    }

    /// Moves the marker without changing what is picked: a click on the
    /// ruler, or a drag along the strip.
    func placeMarker(atSeconds seconds: Double) {
        stopPlaying()
        skimming = nil
        marker = snapped(time(atSeconds: seconds.clamped(between: 0, and: length)))
        showMarker(audible: true)
    }

    /// Picks the scene the marker is in, from the keyboard (Return).
    func pickAtMarker(modifiers: NSEvent.ModifierFlags = []) {
        guard let marker, let scene = scene(at: marker) else { return }
        pick(scene, modifiers: modifiers)
    }

    private func pick(_ scene: SceneRange, modifiers: NSEvent.ModifierFlags) {
        let before = selection.items
        if modifiers.contains(.command) {
            selection.commandClick(scene.id)
        } else if modifiers.contains(.shift) {
            selection.shiftClick(scene.id, in: scenes.map(\.id))
        } else {
            selection.click(scene.id)
        }
        pickedOnly = nil
        held = pickedStretches
        leadBrowser(isPick: true, isNew: !selection.items.isSubset(of: before))
    }

    /// Steps the marker `frames` frames, a frame being the footage's.
    func step(frames: Int) {
        stopPlaying()
        guard let base = marker, let span else { return }
        let moved = CMTimeAdd(base, CMTime(seconds: Double(frames) / frameRate, preferredTimescale: 6000))
        let clamped = CMTimeMaximum(span.start, CMTimeMinimum(span.end, moved))
        marker = snapped(clamped)
        skimming = nil
        showMarker(audible: true)
    }

    /// Plays from the frame shown: where the pointer is over the strip, or
    /// else the marker. The marker goes there and rides along; pausing
    /// leaves it where play reached.
    func togglePlay() {
        if isPlaying {
            stopPlaying()
            return
        }
        if let skimming { marker = snapped(time(atSeconds: skimming)) }
        skimming = nil
        showMarker(audible: false)
        skim.togglePlay()
    }

    /// Leaves the marker where play reached, when play stops by itself at
    /// the stretch's end or is stopped.
    func playDidStop() {
        guard !skim.isPlaying, skim.target?.item == Self.skimItem, span != nil else { return }
        marker = snapped(time(atSeconds: skim.seconds))
    }

    private func stopPlaying() {
        guard isPlaying else { return }
        let reached = skim.seconds
        skim.togglePlay()
        marker = snapped(time(atSeconds: reached))
    }

    /// Moves the marker to the previous or next cut in the stretch, or its
    /// start or end.
    func jumpToCut(_ side: Side) {
        stopPlaying()
        guard let marker, let span else { return }
        let edges = scenes.map(\.start) + [span.end]
        let target = side == .previous
            ? edges.last { CMTimeCompare($0, marker) < 0 }
            : edges.first { CMTimeCompare($0, marker) > 0 }
        guard let target else { return }
        self.marker = target
        skimming = nil
        showMarker(audible: true)
    }

    private func showMarker(audible: Bool) {
        guard let target = skimTarget, let markerSeconds else { return }
        skim.skim(target, at: markerSeconds, audible: audible)
    }

    /// `seconds` into the stretch, on the nearest frame within it.
    private func secondsOnFrame(_ seconds: Double) -> Double {
        let time = snapped(time(atSeconds: seconds.clamped(between: 0, and: length)))
        return CMTimeSubtract(time, span?.start ?? .zero).seconds.clamped(between: 0, and: length)
    }

    /// A time snapped to a real frame of the file, or to the footage's
    /// frame grid before its scores are in.
    private func snapped(_ time: CMTime) -> CMTime {
        guard let media else { return time }
        if let track { return track.nearestFrameTime(toOriginal: time, mapping: media.timeMapping) }
        return CMTime(seconds: (time.seconds * frameRate).rounded() / frameRate, preferredTimescale: 6000)
    }

    // MARK: - Zooming

    /// The furthest in the strip zooms: until a frame is `widestFrame`
    /// points wide.
    var maximumZoom: Double {
        max(1, length * frameRate * Self.widestFrame / Double(max(stripWidth, 1)))
    }

    func setZoom(_ value: Double) {
        zoom = value.clamped(between: 1, and: maximumZoom)
    }

    func zoom(by factor: Double) { setZoom(zoom * factor) }

    // MARK: - Editing

    /// The cut Split would make: the frame the picture shows (the marker's,
    /// unless the pointer is skimming), snapped to a real frame of the file,
    /// when that is inside its scene and not at its start.
    var splitTime: CMTime? {
        guard let shownSeconds, let media else { return nil }
        let position = time(atSeconds: shownSeconds)
        guard let scene = scene(at: position) else { return nil }
        let inside = CMTimeRange(start: scene.start, end: scene.end)
        let time: CMTime
        if let track {
            time = track.nearestFrameTime(toOriginal: position, mapping: media.timeMapping, within: inside)
        } else {
            time = CMTime(seconds: (position.seconds * frameRate).rounded() / frameRate, preferredTimescale: 6000)
        }
        guard CMTimeCompare(time, scene.start) > 0, CMTimeCompare(time, scene.end) < 0 else { return nil }
        return time
    }

    /// Starts a new scene, and so a new clip, at the frame shown.
    func split() {
        guard let time = splitTime else { return }
        edit { $0.addCut(at: time) }
    }

    /// The picked scenes, in order, when there are two or more side by
    /// side with nothing between them: what Merge joins. Nil otherwise.
    var mergeable: [SceneRange]? {
        let indices = selection.items.compactMap { indexByID[$0] }.sorted()
        guard indices.count > 1, indices.count == selection.items.count,
              let first = indices.first, indices.last == first + indices.count - 1
        else { return nil }
        let picked = indices.map { allScenes[$0] }
        for (a, b) in zip(picked, picked.dropFirst()) where CMTimeCompare(a.end, b.start) != 0 { return nil }
        return picked
    }

    /// Joins the picked scenes into one, taking away the cuts between them.
    func merge() {
        guard let picked = mergeable else { return }
        let cuts = picked.dropFirst().map { SceneCut(time: $0.start, origin: $0.origin) }
        // Taking cuts away adds none, so nothing can be embedded.
        edit(addsCuts: false) { edits in
            for cut in cuts { edits.removeCut(cut) }
        }
    }

    /// Shows the scenes `value` would make while its slider is dragged.
    func drag(sensitivity value: Double) {
        draftSensitivity = value
        refresh()
    }

    /// Sets the cut sensitivity between the outer edges of the stretch
    /// (see `SceneEdits.applySensitivity`).
    func applySensitivity(_ value: Double) {
        guard let focus, let span = Self.overlapping(project.scenes(ofAsset: focus.assetID, track: track), focus).span else { return }
        edit { $0.applySensitivity(value, from: span.start, to: span.end) }
    }

    /// Makes a change, unless it would put clips into timelines of their
    /// own: that waits in `pendingEdit` for the person to agree. Finding
    /// out means working the scenes out twice, so it is skipped for a
    /// change that adds no cuts, and when no clip of the asset is animated.
    private func edit(addsCuts: Bool = true, _ change: @escaping (inout SceneEdits) -> Void) {
        guard let focus else { return }
        guard addsCuts, project.hasAnimatedClips(ofAsset: focus.assetID) else {
            commit(change)
            return
        }
        let cuts = project.sceneCutChange(ofAsset: focus.assetID, track: track, applying: change)
        let animated = project.clipsAnimated(across: cuts.added, ofAsset: focus.assetID)
        guard animated.isEmpty else {
            pendingEdit = PendingEdit(clipCount: animated.count, change: change)
            return
        }
        commit(change)
    }

    func confirmPendingEdit() {
        guard let pending = pendingEdit else { return }
        pendingEdit = nil
        commit(pending.change)
    }

    func cancelPendingEdit() {
        pendingEdit = nil
        draftSensitivity = nil
        refresh()
    }

    /// Makes the change; the project coming back through `update` shows
    /// it. A dragged sensitivity's preview is put away even if nothing
    /// changed.
    private func commit(_ change: @escaping (inout SceneEdits) -> Void) {
        guard let focus else { return }
        let track = track
        let wasDragging = draftSensitivity != nil
        draftSensitivity = nil
        onEdit { $0.editScenesFollowingClips(ofAsset: focus.assetID, track: track, change) }
        if wasDragging { refresh() }
    }

    // MARK: - Keys

    /// While it is open and no text field has the keyboard: ← and →
    /// step the marker a frame (ten with Shift), ↑ and ↓ take it to the
    /// previous or next cut, Return picks the scene it is in (Shift and
    /// Command as clicks do), Space plays from the pointer or the marker, S splits, M merges, = and - zoom,
    /// \ fits, as on the timeline, and Escape closes. The editor's own
    /// keys wait meanwhile (`keys`, which the popover claims).
    private func watchKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = EventMonitor(.keyDown) { [weak self] event in
            guard let self, isOpen, let window = ownWindow ?? self.window, event.window === window,
                  window.attachedSheet == nil, !(window.firstResponder is NSText), pendingEdit == nil
            else { return false }
            return handle(event)
        }
    }

    /// The keys it takes, which the editor's own key monitors leave to it
    /// while it is open (`KeyClaim`).
    static let keys: Set<KeyEquivalent> = [
        .leftArrow, .rightArrow, .upArrow, .downArrow, .return, .space, .escape,
        "s", "m", "=", "+", "-", "\\",
    ]

    private func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let shift = flags == .shift
        if event.keyCode == 36, flags.isDisjoint(with: [.control, .option]) {
            pickAtMarker(modifiers: flags)
            return true
        }
        if flags == .option, event.charactersIgnoringModifiers?.lowercased() == "f" {
            addFreezeFrame()
            return true
        }
        guard flags.isEmpty || shift else { return false }
        switch event.keyCode {
        case 123: step(frames: shift ? -10 : -1)
        case 124: step(frames: shift ? 10 : 1)
        case 126 where !shift: jumpToCut(.previous)
        case 125 where !shift: jumpToCut(.next)
        case 49 where !shift: togglePlay()
        case 53 where !shift: close()
        default:
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "s" where !shift: split()
            case "m" where !shift: merge()
            case "=", "+": zoom(by: 1.5)
            case "-" where !shift: zoom(by: 1 / 1.5)
            case "\\" where !shift: setZoom(1)
            default: return false
            }
        }
        return true
    }
}
