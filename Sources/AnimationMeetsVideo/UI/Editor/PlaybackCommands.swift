import SwiftUI

/// The Playback menu: playing, the loop region, moving the playhead, and what
/// is seen and heard as it moves.
///
/// Most of these keys have no modifier, so the timeline hears them
/// (`TimelineView.handleKey`) and the menu only shows them (`MenuKey`).
/// Previous Marker has Command and is a real shortcut.
struct PlaybackCommands: Commands {
    @FocusedValue(\.timelineActions) private var actions
    @FocusedValue(\.timelineMenuState) private var state
    @FocusedValue(\.activePanel) private var activePanel

    var body: some Commands {
        CommandMenu("Playback") { PlaybackMenuItems(actions: actions, state: state, activePanel: activePanel) }
    }
}

struct PlaybackMenuItems: View {
    let actions: TimelineActions?
    /// Which items would do something now; each is offered only then.
    let state: TimelineMenuState?
    /// Whose the keys are; the timeline's when nil.
    var activePanel: EditorPanel?
    /// The person's, not a timeline's, so they work with no timeline in
    /// front.
    @AppStorage(Preferences.timelineSkimming) private var skimming = true
    @AppStorage(Preferences.scrubAudio) private var scrubAudio = true
    @AppStorage(Preferences.followsPlayhead) private var followsPlayhead = true

    private func offers(_ item: KeyPath<TimelineMenuState, Bool>) -> Bool { state.offers(item, with: actions) }

    var body: some View {
        Group {
            Button("Play/Pause") { actions?.togglePlayback() }
                .menuKey(.space)
            Button("Play Backward") { actions?.shuttle(false) }
                .menuKey("j")
            Button("Stop") { actions?.pause() }
                .menuKey("k")
            Button("Play Forward") { actions?.shuttle(true) }
                .menuKey("l")
        }
        .disabled(!offers(\.canPlay))

        Section("Loop Region") {
            Toggle("Loop Playback", isOn: Binding(get: { state?.isLooping ?? false }, set: { _ in actions?.toggleLoop() }))
                .menuKey("c")
                .disabled(!offers(\.canToggleLoop))
            Button("Set Loop Start to Playhead") { actions?.setLoopStart() }
                .menuKey("[")
                .disabled(!offers(\.canSetLoopStart))
            Button("Set Loop End to Playhead") { actions?.setLoopEnd() }
                .menuKey("]")
                .disabled(!offers(\.canSetLoopEnd))
            Button("Delete Loop Region") { actions?.removeLoop() }
                .disabled(!offers(\.hasLoop))
        }

        Section("Playhead") {
            Menu("Step") {
                Button("Back One Frame") { actions?.step(-1) }
                    .menuKey(.leftArrow)
                    .disabled(!offers(\.canGoBack))
                Button("Forward One Frame") { actions?.step(1) }
                    .menuKey(.rightArrow)
                    .disabled(!offers(\.canGoForward))
                Button("Back Ten Frames") { actions?.step(-10) }
                    .menuKey(.leftArrow, modifiers: .shift)
                    .disabled(!offers(\.canGoBack))
                Button("Forward Ten Frames") { actions?.step(10) }
                    .menuKey(.rightArrow, modifiers: .shift)
                    .disabled(!offers(\.canGoForward))
            }
            Menu("Go To") {
                Button("Start") { actions?.goToStart() }
                    .menuKey(.home)
                    .disabled(!offers(\.canGoBack))
                Button("End") { actions?.goToEnd() }
                    .menuKey(.end)
                    .disabled(!offers(\.canGoForward))
                Divider()
                Button("Previous Edit") { actions?.previousEdit() }
                    .menuKey(.upArrow)
                    .disabled(!offers(\.hasPreviousEdit))
                Button("Next Edit") { actions?.nextEdit() }
                    .menuKey(.downArrow)
                    .disabled(!offers(\.hasNextEdit))
                Divider()
                Button("Previous Marker") { activePanel.fromTimeline { actions?.jumpToMarker(false) } }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
                    .disabled(!offers(\.hasPreviousMarker))
                Button("Next Marker") { actions?.jumpToMarker(true) }
                    .menuKey("m", modifiers: .shift)
                    .disabled(!offers(\.hasNextMarker))
            }
        }

        Section("While Moving") {
            Toggle("Skimming", isOn: $skimming)
                .help("While paused, show the frame under the pointer in the viewer as it moves over the timeline")
            Toggle("Scrub Audio", isOn: $scrubAudio)
                .help("Play a moment of the mix where the playhead is moved, or the pointer skims, while paused")
            Toggle("Follow Playhead", isOn: $followsPlayhead)
                .help("When zoomed in, turn the timeline a page each time playback runs off its edge")
        }
    }
}
