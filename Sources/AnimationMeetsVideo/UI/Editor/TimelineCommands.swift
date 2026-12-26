import AppKit
import SwiftUI

/// What the Timeline menu can do in the timeline on screen, which publishes
/// it with `focusedSceneValue`. Nil while no timeline is shown, which
/// disables the menu.
struct TimelineActions {
    var togglePlayback: () -> Void
    /// J and L: plays backward or forward, faster each time (see
    /// `PlaybackModel.shuttle`).
    var shuttle: (_ forward: Bool) -> Void
    /// K: stops playing.
    var pause: () -> Void
    /// Moves the playhead a number of frames, back when negative.
    var step: (Int) -> Void
    var goToStart: () -> Void
    var goToEnd: () -> Void
    var previousEdit: () -> Void
    var nextEdit: () -> Void
    /// Splits the selected clips at the playhead (every clip there when
    /// none is selected), and every clip there.
    var splitAtPlayhead: () -> Void
    var splitAllAtPlayhead: () -> Void
    /// Holds the frame at the playhead of the clip of video there for a
    /// while, pushing the rest of the clip later (see
    /// `EditingProject.insertFreezeFrame`).
    var addFreezeFrame: () -> Void
    /// Moves the selected clip a number of frames, earlier when negative.
    var nudge: (Int) -> Void
    var deleteSelection: () -> Void
    /// Turns the selected clips off, or on again when all are off.
    var toggleEnabled: () -> Void
    var isSnapping: Bool
    var toggleSnapping: () -> Void
    /// The loop region: on or off (made when there is none), an end set
    /// to the playhead, and taken away. Whether each would do something
    /// is in `TimelineMenuState`, which follows the playhead.
    var toggleLoop: () -> Void
    var setLoopStart: () -> Void
    var setLoopEnd: () -> Void
    var removeLoop: () -> Void
    var tool: TimelineTool
    var setTool: (TimelineTool) -> Void
    var zoomIn: () -> Void
    var zoomOut: () -> Void
    var zoomToFit: () -> Void
    /// Renders what still needs it now; nil when nothing does.
    var renderNow: (() -> Void)?
    /// The timeline the actions work in, and the structure of the project
    /// (`EditingProject.structure`) as the timeline had it when it made
    /// them: what they read that may since have changed (see `==`).
    var timelineID: UUID
    var structure: EditingProject
    /// M: marks what is selected at the playhead, or takes the marker there
    /// away; naming it, moving it a number of frames with the playhead, and
    /// going to the next one or the one before.
    var toggleMarker: () -> Void = {}
    var renameMarker: () -> Void = {}
    var jumpToMarker: (_ forward: Bool) -> Void = { _ in }
    var nudgeMarker: (Int) -> Void = { _ in }
}

extension TimelineActions: Equatable {
    /// Whether the menu would offer the same and the actions do the same:
    /// the same timeline and structure, which they act on (where clips are,
    /// the timeline's length), and the same snapping, tool and render
    /// state, which the menu shows. The playhead, selection and zoom they
    /// read as they run. A new set for every redraw would rebuild the menu
    /// bar on every step of dragging a value, which changes none of these.
    nonisolated static func == (lhs: TimelineActions, rhs: TimelineActions) -> Bool {
        lhs.timelineID == rhs.timelineID && lhs.isSnapping == rhs.isSnapping && lhs.tool == rhs.tool
            && (lhs.renderNow == nil) == (rhs.renderNow == nil) && lhs.structure == rhs.structure
    }
}

private struct TimelineActionsKey: FocusedValueKey {
    typealias Value = TimelineActions
}

extension FocusedValues {
    var timelineActions: TimelineActions? {
        get { self[TimelineActionsKey.self] }
        set { self[TimelineActionsKey.self] = newValue }
    }
}

/// The Timeline menu: playback, the loop region, moving the playhead,
/// splitting, tools, snapping, skimming and zoom, so they can be found
/// and not only remembered.
///
/// Most of these keys have no modifier, and a menu key equivalent without
/// one would take the key from a text field or list being typed in. The
/// timeline's own key handling (`TimelineView.handleKey`) leaves those
/// alone, so here the key is written after the name instead, as the
/// keyframe ease menu does. The two splits and Previous Marker have
/// Command and are real shortcuts.
struct TimelineCommands: Commands {
    @FocusedValue(\.timelineActions) private var actions
    /// Which items would do something now; each is offered only then.
    @FocusedValue(\.timelineMenuState) private var state
    @FocusedValue(\.activePanel) private var activePanel
    /// The person's, not a timeline's, so they work with no timeline in
    /// front.
    @AppStorage(Preferences.timelineSkimming) private var skimming = true
    @AppStorage(Preferences.scrubAudio) private var scrubAudio = true

    /// Whether an item is offered: a timeline is in front and the item
    /// would do something there.
    private func offers(_ item: KeyPath<TimelineMenuState, Bool>) -> Bool {
        guard actions != nil, let state else { return false }
        return state[keyPath: item]
    }

    /// Does what a shortcut is for, unless it was pressed while the keys are
    /// another panel's, which says so. Chosen from the menu it always does.
    private func fromTimeline(_ action: () -> Void) {
        if let activePanel, !activePanel.hasTimelineKeys, let event = NSApp.currentEvent, event.type == .keyDown,
           !event.modifierFlags.isDisjoint(with: [.command, .option]) {
            return RefusalNotice.shared.tell("That shortcut is the timeline\u{2019}s. Click the timeline first to use it.")
        }
        action()
    }

    var body: some Commands {
        CommandMenu("Timeline") {
            Button("Play/Pause  Space") { actions?.togglePlayback() }
                .disabled(!offers(\.canPlay))
            Button("Play Backward  J") { actions?.shuttle(false) }
                .disabled(!offers(\.canPlay))
            Button("Stop  K") { actions?.pause() }
                .disabled(!offers(\.canPlay))
            Button("Play Forward  L") { actions?.shuttle(true) }
                .disabled(!offers(\.canPlay))

            Divider()

            Toggle("Loop Playback  C", isOn: Binding(
                get: { state?.isLooping ?? false },
                set: { _ in actions?.toggleLoop() }
            ))
            .disabled(!offers(\.canToggleLoop))
            Button("Set Loop Start to Playhead  [") { actions?.setLoopStart() }
                .disabled(!offers(\.canSetLoopStart))
            Button("Set Loop End to Playhead  ]") { actions?.setLoopEnd() }
                .disabled(!offers(\.canSetLoopEnd))
            Button("Delete Loop Region") { actions?.removeLoop() }
                .disabled(!offers(\.hasLoop))

            Divider()

            Button("Back One Frame  ←") { actions?.step(-1) }
                .disabled(!offers(\.canGoBack))
            Button("Forward One Frame  →") { actions?.step(1) }
                .disabled(!offers(\.canGoForward))
            Button("Back Ten Frames  ⇧←") { actions?.step(-10) }
                .disabled(!offers(\.canGoBack))
            Button("Forward Ten Frames  ⇧→") { actions?.step(10) }
                .disabled(!offers(\.canGoForward))
            Button("Previous Edit  ↑") { actions?.previousEdit() }
                .disabled(!offers(\.hasPreviousEdit))
            Button("Next Edit  ↓") { actions?.nextEdit() }
                .disabled(!offers(\.hasNextEdit))
            Button("Go to Start  Home") { actions?.goToStart() }
                .disabled(!offers(\.canGoBack))
            Button("Go to End  End") { actions?.goToEnd() }
                .disabled(!offers(\.canGoForward))

            Divider()

            Button("\(state?.removesMarker == true ? "Delete Marker" : "Add Marker")  M") { actions?.toggleMarker() }
                .disabled(!offers(\.canMark))
            Button("Rename Marker at Playhead…") { actions?.renameMarker() }
                .disabled(!offers(\.hasMarkerHere))
            Button("Previous Marker") { fromTimeline { actions?.jumpToMarker(false) } }
                .keyboardShortcut("m", modifiers: [.command, .shift])
                .disabled(!offers(\.hasPreviousMarker))
            Button("Next Marker  ⇧M") { actions?.jumpToMarker(true) }
                .disabled(!offers(\.hasNextMarker))
            Button("Nudge Marker Earlier  ⌥,") { actions?.nudgeMarker(-1) }
                .disabled(!offers(\.hasMarkerHere))
            Button("Nudge Marker Later  ⌥.") { actions?.nudgeMarker(1) }
                .disabled(!offers(\.hasMarkerHere))

            Divider()

            Button("Split Clip at Playhead") { fromTimeline { actions?.splitAtPlayhead() } }
                .keyboardShortcut("b", modifiers: .command)
                .disabled(!offers(\.canSplit))
            Button("Split All Clips at Playhead") { fromTimeline { actions?.splitAllAtPlayhead() } }
                .keyboardShortcut("b", modifiers: [.command, .shift])
                .disabled(!offers(\.canSplitAll))
            Button("Add Freeze Frame") { fromTimeline { actions?.addFreezeFrame() } }
                .keyboardShortcut("f", modifiers: .option)
                .disabled(!offers(\.canFreezeFrame))
            Button("Nudge Clip Earlier  ,") { actions?.nudge(-1) }
                .disabled(!offers(\.canNudgeEarlier))
            Button("Nudge Clip Later  .") { actions?.nudge(1) }
                .disabled(!offers(\.canNudgeLater))
            Button("Delete Selection  ⌫") { actions?.deleteSelection() }
                .disabled(!offers(\.canDelete))
            // Says what it would do: off, or on again when all are off.
            Button("\(state?.enabledToggle?.title ?? "Turn Clip Off")  V") { actions?.toggleEnabled() }
                .disabled(actions == nil || state?.enabledToggle == nil)

            Divider()

            Picker("Tool", selection: Binding(
                get: { actions?.tool ?? .arrow },
                set: { actions?.setTool($0) }
            )) {
                ForEach(TimelineTool.allCases) { tool in
                    Text("\(tool.name)  \(String(tool.shortcutKey).uppercased())").tag(tool)
                }
            }
            .disabled(actions == nil)
            Toggle("Snapping  N", isOn: Binding(
                get: { actions?.isSnapping ?? false },
                set: { _ in actions?.toggleSnapping() }
            ))
            .disabled(actions == nil)
            Toggle("Skimming", isOn: $skimming)
            Toggle("Scrub Audio", isOn: $scrubAudio)

            Divider()

            Button("Zoom In  =") { actions?.zoomIn() }
                .disabled(!offers(\.canZoomIn))
            Button("Zoom Out  −") { actions?.zoomOut() }
                .disabled(!offers(\.canZoomOut))
            Button("Zoom to Fit  \\") { actions?.zoomToFit() }
                .disabled(!offers(\.canZoomOut))

            Divider()

            Button("Render Now") { actions?.renderNow?() }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(actions?.renderNow == nil)
        }
    }
}
