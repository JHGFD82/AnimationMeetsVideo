import CoreMedia
import Foundation
import Observation

/// Where each timeline shown in a window was left (`ViewState`), for
/// opening it there again: its playhead and the clip selected, kept by the
/// editor surface, and its zoom and scroll, kept by the timeline. Each
/// keeps its part as a timeline is left, and says how to read the part of
/// the timeline open now (`capture`), for saving. The browser keeps what
/// it remembers here too (`ViewState.Browser`), so it outlasts switching
/// the browser's tabs, and hiding and showing the browser.
///
/// The project window's comes from its session, which reads and writes it
/// in the package (`ViewStateFile`); a window without one (a second window
/// on a timeline, the external display) keeps its own until it closes.
@MainActor
final class TimelineViewMemory {
    private(set) var state = ViewState()
    /// Read the open timeline's parts into `state`, keyed by who keeps
    /// them, so registering again replaces.
    private var captures: [String: () -> Void] = [:]
    /// What was last read or written, so an unchanged state isn't written.
    private var written = ViewState()
    /// The package it is saved in; nil for one that is never saved.
    private(set) var packageURL: URL?
    /// Which parameters each clip has in the timeline's rows, which the
    /// timeline and the effects panel both change (see
    /// docs/parameter-rows.md).
    let parameterRows = ParameterRowsStore()

    init(_ state: ViewState = ViewState()) {
        self.state = state
        written = state
        parameterRows.take(state)
    }

    // MARK: Keeping

    /// Changes what is kept for `timelineID`.
    func update(_ timelineID: UUID, _ change: (inout ViewState.Timeline) -> Void) {
        change(&state.timelines[timelineID, default: ViewState.Timeline()])
    }

    /// What the browser remembers of how it was left.
    var browser: ViewState.Browser { state.browser }

    /// Changes what the browser remembers.
    func updateBrowser(_ change: (inout ViewState.Browser) -> Void) {
        change(&state.browser)
    }

    func noteOpen(_ timelineID: UUID) {
        state.openTimelineID = timelineID
    }

    /// Has `key`'s part of the open timeline read by `capture` before
    /// `snapshot()`.
    func register(_ key: String, capture: @escaping () -> Void) {
        captures[key] = capture
    }

    /// Everything kept, with the open timeline as it is now.
    func snapshot() -> ViewState {
        for capture in captures.values { capture() }
        for (id, rows) in parameterRows.byTimeline { state.timelines[id, default: ViewState.Timeline()].parameterRows = rows }
        return state
    }

    // MARK: Reading back

    func parked(_ timelineID: UUID) -> ViewState.Timeline? {
        state.timelines[timelineID]
    }

    /// The timeline open when the window was left, if the project still has it.
    func openTimeline(in project: EditingProject) -> UUID? {
        state.openTimelineID.flatMap { project.timeline(id: $0) != nil ? $0 : nil }
    }

    /// The playhead `timelineID` was left at, held back to its end if an
    /// edit since shortened it; its start the first time it is shown. On a
    /// frame: a timeline left while playing, or saved before stopping put
    /// the playhead on one, was left between two.
    func time(in timelineID: UUID, of project: EditingProject) -> CMTime {
        guard let time = parked(timelineID)?.time, time.isNumeric,
              let timeline = project.timeline(id: timelineID)
        else { return .zero }
        let held = CMTimeMaximum(.zero, CMTimeMinimum(time, timeline.duration))
        return PlaybackModel.frameRest(atSeconds: held.seconds, frameRate: timeline.frameRate)
    }

    /// The clip selected when `timelineID` was left, if it is still there;
    /// its transition only if that is still there too.
    func selection(in timelineID: UUID, of project: EditingProject) -> TimelineSelection? {
        guard var selection = parked(timelineID)?.selection, selection.timelineID == timelineID,
              let clip = project.timelineClip(of: selection)
        else { return nil }
        if let edge = selection.transitionEdge, clip.transition(at: edge) == nil { selection.transitionEdge = nil }
        return selection
    }

    // MARK: Saving

    /// Takes up what `packageURL` holds, as a project opens, and saves
    /// there from then on.
    func load(from packageURL: URL) {
        state = ViewStateFile.read(from: packageURL)
        written = state
        parameterRows.take(state)
        self.packageURL = packageURL
    }

    /// Saves into `packageURL` from now on, as the project was saved there
    /// (Save As), writing everything there at the next save.
    func move(to packageURL: URL) {
        self.packageURL = packageURL
        written = ViewState()
    }

    /// Writes the state, with the open timeline as it is now, into its
    /// package when it changed since it was read or written, leaving out
    /// timelines `project` no longer has (deleted, or the empty project a
    /// window shows before its own opens), and what the browser remembers
    /// of media and timelines it no longer has. Nothing for one with no
    /// package.
    func save(for project: EditingProject) {
        guard let packageURL else { return }
        var state = snapshot()
        state.timelines = state.timelines.filter { project.timeline(id: $0.key) != nil }
        // Rows of clips and layers that are gone are let go.
        for timeline in project.timelines {
            guard let rows = state.timelines[timeline.id]?.parameterRows else { continue }
            state.timelines[timeline.id]?.parameterRows = rows.kept(in: project.withProjectMusic(timeline))
        }
        if let open = state.openTimelineID, project.timeline(id: open) == nil { state.openTimelineID = nil }
        state.browser = state.browser.kept(in: project)
        self.state = state
        guard state != written else { return }
        do {
            try ViewStateFile.write(state, to: packageURL)
            written = state
        } catch {
            // Only where things were left: the next save tries again.
            NSLog("Couldn't save the view state: %@", error.localizedDescription)
        }
    }
}

extension EditingProject {
    /// The clip `selection` picks, if the project still has it there. One
    /// of the project's music can be picked in any timeline.
    func timelineClip(of selection: TimelineSelection) -> TimelineClip? {
        guard let timeline = timeline(id: selection.timelineID) else { return nil }
        let layer = timeline.layer(id: selection.layerID)
            ?? self.timeline(id: rootTimelineID)?.layer(id: selection.layerID).flatMap { $0.kind == .music ? $0 : nil }
        return layer?.clips.first { $0.id == selection.timelineClipID }
    }
}

/// Which parameters each clip has in the timeline's rows, by timeline, for
/// the views that show and change them (see docs/parameter-rows.md). Part
/// of the window's view state (`TimelineViewMemory`), so changing it is no
/// edit of the project.
@MainActor @Observable
final class ParameterRowsStore {
    private(set) var byTimeline: [UUID: TimelineParameterRows] = [:]

    func rows(of timelineID: UUID) -> TimelineParameterRows {
        byTimeline[timelineID] ?? TimelineParameterRows()
    }

    func change(_ timelineID: UUID, _ change: (inout TimelineParameterRows) -> Void) {
        change(&byTimeline[timelineID, default: TimelineParameterRows()])
    }

    /// Takes up the rows `state` keeps, as a project opens.
    func take(_ state: ViewState) {
        byTimeline = state.timelines.compactMapValues { $0.parameterRows.isEmpty ? nil : $0.parameterRows }
    }
}
