import SwiftUI

/// What the menus can do in the timeline on screen (Playback, Timeline, View's
/// timeline section and Clip's playhead section), which publishes it with
/// `focusedSceneValue`. Nil while no timeline is shown, which dims them.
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
    /// Keeps the frame at the playhead of the clip of video there as a
    /// still in Assets (see `EditingProject.addFreezeFrame`).
    var addFreezeFrame: () -> Void
    /// Moves the selected clip a number of frames, earlier when negative.
    var nudge: (Int) -> Void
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
    /// Eases the keyframes at the playhead, saying so when there are none.
    var ease: (KeyframeEase.Preset) -> Void = { _ in }
    /// What the timeline's header adds: a layer with a generator, one for
    /// each SVG file chosen, an adjustment layer, or a take recorded.
    var addGenerator: (EffectKind) -> Void = { _ in }
    var chooseSVG: () -> Void = {}
    var addAdjustmentLayer: () -> Void = {}
    /// Opens the header's Record popover; nil in a pattern, which has no
    /// Sound layer for a take to go on.
    var record: (() -> Void)?
    /// ⇧L: the volume rows of the selected clip's layer, or of every layer.
    var toggleVolumeRows: () -> Void = {}
    /// U and UU: the filter over the parameter rows, and setting it.
    var parameterFilter: ParameterRowFilter?
    var setParameterFilter: (ParameterRowFilter?) -> Void = { _ in }
    /// Goes to the clip at the playhead on the nearest layer scrolled out
    /// of view past an end of its area, saying so when there is none.
    var goToHiddenClip: (LayerEnd) -> Void = { _ in }
}

extension TimelineActions: Equatable {
    /// Whether the menu would offer the same and the actions do the same:
    /// the same timeline and structure, which they act on (where clips are,
    /// the timeline's length), and the same snapping, tool, parameter filter
    /// and render state, which the menus show. The playhead, selection and zoom they
    /// read as they run. A new set for every redraw would rebuild the menu
    /// bar on every step of dragging a value, which changes none of these.
    nonisolated static func == (lhs: TimelineActions, rhs: TimelineActions) -> Bool {
        lhs.timelineID == rhs.timelineID && lhs.isSnapping == rhs.isSnapping && lhs.tool == rhs.tool
            && (lhs.renderNow == nil) == (rhs.renderNow == nil) && (lhs.record == nil) == (rhs.record == nil)
            && lhs.parameterFilter == rhs.parameterFilter && lhs.structure == rhs.structure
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

/// The Timeline menu: adding layers and takes, markers, the tools, snapping
/// and rendering. Playing and moving the playhead are in Playback, what acts on
/// the selected clips in Clip, and how the timeline looks in View.
struct TimelineCommands: Commands {
    @FocusedValue(\.timelineActions) private var actions
    @FocusedValue(\.timelineMenuState) private var state

    var body: some Commands {
        CommandMenu("Timeline") { TimelineMenuItems(actions: actions, state: state) }
    }
}

struct TimelineMenuItems: View {
    let actions: TimelineActions?
    /// Which items would do something now; each is offered only then.
    let state: TimelineMenuState?

    private func offers(_ item: KeyPath<TimelineMenuState, Bool>) -> Bool { state.offers(item, with: actions) }

    var body: some View {
        Section("Add at Playhead") {
            Menu("New Layer") {
                ForEach(EffectKind.all.filter(\.offeredAsGenerator)) { kind in
                    Button(kind.name) { actions?.addGenerator(kind) }
                }
                Button("SVG\u{2026}") { actions?.chooseSVG() }
                Divider()
                Button("Adjustment Layer") { actions?.addAdjustmentLayer() }
                    .help("Effects applied to the layers below it, over the whole timeline")
            }
            .disabled(actions == nil)
            // Gone in a pattern, which takes no sound of its own.
            if actions == nil || actions?.record != nil {
                Button("Record Audio\u{2026}") { actions?.record?() }
                    .disabled(actions?.record == nil)
                    .help("Record a take from a microphone or an app onto a new Sound layer")
            }
        }
        Section("Markers") {
            Button(state?.removesMarker == true ? "Delete Marker" : "Add Marker") { MenuKey.unlessTyped { actions?.toggleMarker() } }
                .menuKey("m")
                .disabled(!offers(\.canMark))
            Button("Rename Marker at Playhead\u{2026}") { actions?.renameMarker() }
                .disabled(!offers(\.hasMarkerHere))
            Button("Nudge Marker Earlier") { MenuKey.unlessTyped { actions?.nudgeMarker(-1) } }
                .menuKey(",", modifiers: .option)
                .disabled(!offers(\.hasMarkerHere))
            Button("Nudge Marker Later") { MenuKey.unlessTyped { actions?.nudgeMarker(1) } }
                .menuKey(".", modifiers: .option)
                .disabled(!offers(\.hasMarkerHere))
        }
        Section("Editing") {
            Menu("Tool") {
                ForEach(TimelineTool.allCases) { tool in
                    Toggle(tool.name, isOn: Binding(get: { actions?.tool == tool }, set: { _ in MenuKey.unlessTyped { actions?.setTool(tool) } }))
                        .menuKey(KeyEquivalent(tool.shortcutKey))
                        .help(tool.help)
                }
            }
            .disabled(actions == nil)
            Toggle("Snapping", isOn: Binding(get: { actions?.isSnapping ?? false }, set: { _ in MenuKey.unlessTyped { actions?.toggleSnapping() } }))
                .menuKey("n")
                .disabled(actions == nil)
        }
        Divider()
        Button("Render Now") { actions?.renderNow?() }
            .keyboardShortcut("r", modifiers: [.command, .option])
            .disabled(actions?.renderNow == nil)
    }
}

extension TimelineMenuState? {
    /// Whether an item is offered: a timeline is in front and the item
    /// would do something there.
    @MainActor
    func offers(_ item: KeyPath<TimelineMenuState, Bool>, with actions: TimelineActions?) -> Bool {
        guard actions != nil, let self else { return false }
        return self[keyPath: item]
    }
}
