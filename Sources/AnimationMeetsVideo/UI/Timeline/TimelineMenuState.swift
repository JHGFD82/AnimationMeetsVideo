import CoreMedia
import SwiftUI

/// What the Playback, Clip, Timeline and View menus can do right now, so each
/// item is offered only when it would do something: a nudge with clips that
/// can move that way, a split where the playhead is in a clip, a step or jump
/// with somewhere to go, a zoom short of its limit.
/// `TimelineMenuStatePublisher` works it out.
struct TimelineMenuState: Equatable {
    var canPlay = false
    var canGoBack = false
    var canGoForward = false
    var hasPreviousEdit = false
    var hasNextEdit = false
    var canSplit = false
    var canSplitAll = false
    /// Add Freeze Frame: a clip of video footage is at the playhead (a
    /// selected one, when clips are selected), as
    /// `EditingProject.freezeFrameTarget` looks for.
    var canFreezeFrame = false
    var canNudgeEarlier = false
    var canNudgeLater = false
    /// The clips Turn Off or On acts on, and what it would do to them;
    /// nil with none.
    var enabledToggle: EnabledToggle?
    var canZoomIn = false
    var canZoomOut = false
    /// The loop region (docs/loop-region.md): Loop Playback is checked
    /// while it is on, and offered while there is one or one could be
    /// made; the Set items where they would change or make one.
    var hasLoop = false
    var isLooping = false
    var canToggleLoop = false
    var canSetLoopStart = false
    var canSetLoopEnd = false
    /// Markers: whether M would do something, and that it is to take the
    /// ones there away; whether there is one at the playhead, on anything,
    /// to name or nudge; and ones to go to.
    var canMark = false
    var removesMarker = false
    var hasMarkerHere = false
    var hasPreviousMarker = false
    var hasNextMarker = false
    /// What the timeline has none of, whose rows View doesn't list: areas,
    /// and with one picture the rows for its time.
    var absentAreas: Set<LayerKind> = []
    var isOnePicture = false

    enum EnabledToggle: Equatable {
        case turnOff(count: Int)
        case turnOn(count: Int)

        var title: String {
            switch self {
            case .turnOff(let count): count == 1 ? "Turn Clip Off" : "Turn Clips Off"
            case .turnOn(let count): count == 1 ? "Turn Clip On" : "Turn Clips On"
            }
        }
    }

    /// What depends on the selection, which the timeline's body already
    /// follows.
    struct Selection: Equatable {
        /// The clips a split, nudge or Turn Off acts on: those picked
        /// together, else the selected clip.
        var clips: Set<UUID>
        /// The sections picked, which a nudge moves with them.
        var sections: Set<UUID> = []
        /// Whether the Edit menu's Delete would remove anything.
        var canDelete: Bool
        /// What M marks (`TimelineView.markerOwners`).
        var markerOwners: [MarkerOwner] = [.timeline]
    }

    /// Works out the state for `timeline` with the playhead at `time`;
    /// nil, with no time to go by, offers every playhead item. `locked`
    /// are clips the motion designer has open, which nothing here may
    /// change (`ProjectState.lockedClipIDs`): an item that would touch one
    /// isn't offered. `loop` is the timeline's loop region. `freezable`
    /// are the clips that play video footage, which a freeze frame can be
    /// made from.
    static func make(
        timeline: Timeline, selection: Selection, parkedAt time: CMTime?,
        zoomFraction: Double, isFitted: Bool, locked: Set<UUID> = [], loop: LoopRegion? = nil,
        freezable: Set<UUID> = []
    ) -> TimelineMenuState {
        var state = TimelineMenuState()
        let hasLength = timeline.duration > .zero
        state.canPlay = hasLength
        let clips = timeline.layers.flatMap(\.clips)
        let chosen = clips.filter { selection.clips.contains($0.id) }
        let touchesLocked = chosen.contains { locked.contains($0.id) }
        /// A split cuts every clip it finds, so one locked clip among them
        /// refuses it whole.
        func canSplit(_ found: [(layerID: UUID, clipID: UUID)]) -> Bool {
            !found.isEmpty && !found.contains { locked.contains($0.clipID) }
        }
        if let time {
            let now = timeline.snappedToFrame(time)
            let end = timeline.snappedToFrame(timeline.duration)
            state.canGoBack = now > .zero
            state.canGoForward = now < end
            let edges = clips.flatMap { [$0.startOffset, $0.endOffset] }.map { timeline.snappedToFrame($0) } + [end]
            state.hasPreviousEdit = edges.contains { $0 < now }
            state.hasNextEdit = edges.contains { $0 > now }
            state.canSplit = canSplit(timeline.clipsToSplit(at: now, selected: selection.clips, everyClip: false))
            state.canSplitAll = canSplit(timeline.clipsToSplit(at: now, selected: selection.clips, everyClip: true))
            state.canFreezeFrame = clips.contains { clip in
                freezable.contains(clip.id) && !locked.contains(clip.id) && clip.startOffset <= now && now < clip.endOffset
                    && (selection.clips.isEmpty || selection.clips.contains(clip.id))
            }
            let owners = selection.markerOwners.filter { timeline.canMark($0, at: now) }
            let placed = timeline.placedMarkers()
            let here = placed.filter { timeline.snappedToFrame($0.time) == now }
            state.canMark = !owners.isEmpty && !owners.contains { owner in
                if case .clip(let id) = owner { locked.contains(id) } else { false }
            }
            let marked = Set(here.map(\.id.owner))
            state.removesMarker = !owners.isEmpty && marked.isSuperset(of: owners)
            state.hasMarkerHere = !here.isEmpty
            state.hasPreviousMarker = placed.first.map { timeline.snappedToFrame($0.time) < now } ?? false
            state.hasNextMarker = placed.last.map { timeline.snappedToFrame($0.time) > now } ?? false
            state.canSetLoopStart = timeline.loopSettingStart(of: loop, to: now) != nil
            state.canSetLoopEnd = timeline.loopSettingEnd(of: loop, to: now) != nil
        } else {
            state.canGoBack = hasLength
            state.canGoForward = hasLength
            state.hasPreviousEdit = hasLength
            state.hasNextEdit = hasLength
            state.canSplit = clips.contains { !locked.contains($0.id) }
            state.canSplitAll = state.canSplit
            state.canFreezeFrame = !freezable.subtracting(locked).isEmpty
            state.canMark = true
            state.hasMarkerHere = !timeline.placedMarkers().isEmpty
            state.hasPreviousMarker = state.hasMarkerHere
            state.hasNextMarker = state.hasMarkerHere
            state.canSetLoopStart = hasLength
            state.canSetLoopEnd = hasLength
        }
        state.hasLoop = loop != nil
        state.isLooping = loop?.isOn ?? false
        state.canToggleLoop = loop != nil || timeline.defaultLoop(over: selection.clips) != nil
        if !touchesLocked, !chosen.isEmpty || !selection.sections.isEmpty {
            // Clips move no further back than the timeline's start, and
            // sections no further than those around them.
            let room = timeline.moveBounds(ofSections: selection.sections, with: selection.clips)
            state.canNudgeEarlier = room.earliest < .zero && chosen.allSatisfy { $0.startOffset > .zero }
            state.canNudgeLater = room.latest > .zero && !timeline.isOnePicture
        }
        if !chosen.isEmpty, !touchesLocked {
            state.enabledToggle = chosen.allSatisfy { !$0.enabled }
                ? .turnOn(count: chosen.count)
                : .turnOff(count: chosen.count)
        }
        state.canZoomIn = hasLength && !timeline.isOnePicture && zoomFraction < 1 - 1e-6
        state.canZoomOut = !timeline.isOnePicture && !isFitted
        state.absentAreas = timeline.absentAreas
        state.isOnePicture = timeline.isOnePicture
        return state
    }
}

private struct TimelineMenuStateKey: FocusedValueKey {
    typealias Value = TimelineMenuState
}

extension FocusedValues {
    var timelineMenuState: TimelineMenuState? {
        get { self[TimelineMenuStateKey.self] }
        set { self[TimelineMenuStateKey.self] = newValue }
    }
}

/// Publishes the menus' state from a view of its own, which
/// follows the playhead and the zoom so the timeline's body doesn't have
/// to: only this is worked out again on a scrub, and the menu bar is
/// rebuilt only when an item would turn on or off.
///
/// While playing it checks the playing time once a frame, so Split and
/// the jumps are offered exactly where they would act, mid-playback too.
/// PERFORMANCE NOTE: this is the one place the menu follows playback. If
/// playback or the menu bar feels slow, try lowering `playingChecksPerSecond`
/// (or check only while a menu is open) before looking elsewhere; see
/// docs/loose-ends.md.
struct TimelineMenuStatePublisher: View {
    let timeline: Timeline
    let selection: TimelineMenuState.Selection
    let playhead: PlayheadState
    /// Its loop is read here, not by the timeline, so the menu follows
    /// the loop without the timeline's body.
    let playback: PlaybackModel
    let viewportModel: TimelineViewportModel
    let viewport: () -> TimelineViewport
    /// Clips open in the motion designer, which no item may touch.
    let locked: Set<UUID>
    /// Clips of video footage, which Add Freeze Frame can act on.
    var freezable: Set<UUID> = []

    /// How often the playing time is checked: once a frame, at most 60.
    private var playingChecksPerSecond: Double { min(60, max(1, timeline.frameRate)) }

    var body: some View {
        if playback.isPlaying {
            SwiftUI.TimelineView(.periodic(from: .now, by: 1 / playingChecksPerSecond)) { _ in
                published(at: playhead.actionTime)
            }
        } else {
            published(at: playhead.time)
        }
    }

    private func published(at time: CMTime) -> some View {
        let state = TimelineMenuState.make(
            timeline: timeline, selection: selection, parkedAt: time,
            zoomFraction: viewport().zoomFraction,
            isFitted: viewportModel.zoomedPixelsPerSecond == nil,
            locked: locked, loop: playback.loop.region, freezable: freezable
        )
        return Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .focusedSceneValueUnlessDrafting(\.timelineMenuState, state)
    }
}
