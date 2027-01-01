import CoreMedia
import SwiftUI

/// What the Clip menu shows of the clips selected: those picked together, or
/// the one selected. Where they differ a value is nil, and nothing is checked.
struct ClipMenuState: Equatable {
    var clips: Set<UUID>
    var color: BarColor?
    var hasMixedColors = false
    /// Whether any of them makes sound, and whether all that do are muted.
    var playsSound = false
    var isMuted = false
    /// Whether any plays footage or a timeline, which has a speed.
    var hasSpeed = false
    var speed: Double?
    var hasSpeedRamp = false
    /// Whether any is footage with a picture, which has frame blending and a
    /// shutter.
    var hasFrames = false
    var frameBlending: FrameBlending?
    var soundMode: SoundMode?
    var hasMotionBlur = false
    var hasTrails = false
    var canDetachAudio = false
    var hasLoop = false
    /// Whether any has a picture for a pattern to repeat.
    var canMakePattern = false
    /// The footage Show in Assets picks; nil but for one clip of media.
    var footage: MediaPiece?

    /// For `ids` in a timeline; nil with none there, or with one open in the
    /// Motion Designer (`locked`), which nothing else may change.
    static func make(
        clips ids: Set<UUID>, in timelineID: UUID, of project: EditingProject, locked: Set<UUID> = []
    ) -> ClipMenuState? {
        guard !ids.isEmpty, ids.isDisjoint(with: locked), let timeline = project.timeline(id: timelineID) else { return nil }
        let clips = timeline.layers.flatMap(\.clips).filter { ids.contains($0.id) }
        guard let first = clips.first else { return nil }
        let sounding = clips.filter(project.playsAudio)
        let pictured = clips.filter(project.hasEffectStack)
        let framed = pictured.filter { $0.footagePiece != nil }
        let timed = clips.filter { clip in
            if case .timeline = clip.source { true } else { clip.footagePiece != nil }
        }
        /// The value all of `clips` have; nil when they differ, or for none.
        func shared<Value: Equatable>(_ clips: [TimelineClip], _ value: (TimelineClip) -> Value) -> Value? {
            guard let found = clips.first.map(value), clips.allSatisfy({ value($0) == found }) else { return nil }
            return found
        }
        var state = ClipMenuState(clips: Set(clips.map(\.id)))
        state.hasMixedColors = !clips.allSatisfy { $0.color == first.color }
        state.color = state.hasMixedColors ? nil : first.color
        state.playsSound = !sounding.isEmpty
        state.isMuted = !sounding.isEmpty && sounding.allSatisfy(\.soundMuted)
        state.hasSpeed = !timed.isEmpty
        state.hasSpeedRamp = timed.contains { $0.time.speed.isAnimated }
        state.speed = state.hasSpeedRamp ? nil : shared(timed) { $0.time.speed.value }
        state.hasFrames = !framed.isEmpty
        state.frameBlending = shared(framed) { $0.time.frameBlending }
        state.soundMode = shared(sounding) { $0.time.sound }
        state.hasMotionBlur = !framed.isEmpty && framed.allSatisfy { $0.shutter.motionBlur != nil }
        state.hasTrails = !framed.isEmpty && framed.allSatisfy { $0.shutter.trails != nil }
        state.canDetachAudio = !timeline.isPattern && clips.contains(where: project.canDetachAudio)
        state.hasLoop = clips.contains { $0.loop != nil }
        state.canMakePattern = !pictured.isEmpty
        state.footage = clips.count == 1 ? first.footagePiece : nil
        return state
    }
}

/// What the Clip menu does in the timeline in front, to the clips it is given.
/// Equal to another that shows the same, so that an edit which changes none of
/// it doesn't rebuild the menu bar; the closures read the project as they run.
struct ClipActions: Equatable {
    var timelineID: UUID
    var state: ClipMenuState
    var edit: (Set<UUID>, (inout TimelineClip) -> Void) -> Void
    var editTime: (Set<UUID>, (inout ClipTime) -> Void) -> Void
    var pickColor: (Set<UUID>) -> Void
    /// Up a layer (-1) or down (1).
    var moveAcrossLayers: (Set<UUID>, Int) -> Void
    var detachAudio: (Set<UUID>) -> Void
    var breakApartLoops: (Set<UUID>) -> Void
    var removeLoops: (Set<UUID>) -> Void
    var nest: (Set<UUID>) -> Void
    /// New Pattern from Clips; nil while a pattern is being designed, which is
    /// finished before another is made.
    var makePattern: ((Set<UUID>, _ hidingOriginals: Bool) -> Void)?

    nonisolated static func == (lhs: ClipActions, rhs: ClipActions) -> Bool {
        lhs.timelineID == rhs.timelineID && lhs.state == rhs.state && (lhs.makePattern == nil) == (rhs.makePattern == nil)
    }
}

private struct ClipActionsKey: FocusedValueKey { typealias Value = ClipActions }

extension FocusedValues {
    /// The Clip menu's, for the clips selected in the timeline on screen; nil
    /// with none.
    var clipActions: ClipActions? {
        get { self[ClipActionsKey.self] }
        set { self[ClipActionsKey.self] = newValue }
    }
}

extension TimelineView {
    /// What the Clip menu does in this timeline. See `ClipCommands`.
    var clipActions: ClipActions? {
        guard let state = ClipMenuState.make(clips: menuSelection.clips, in: timelineID, of: project, locked: lockedClipIDs) else { return nil }
        return ClipActions(
            timelineID: timelineID, state: state,
            edit: { editClips($0, $1) },
            editTime: { editTime(ofClips: $0, $1) },
            pickColor: { ids in
                let clips = host.readProject().timeline(id: timelineID)?.layers.flatMap(\.clips) ?? []
                if let first = clips.first(where: { ids.contains($0.id) }) { pickColor(ofClips: ids, like: first.id) }
            },
            moveAcrossLayers: { moveAcrossLayers($0, by: $1) },
            detachAudio: { detachAudio(of: $0) },
            breakApartLoops: { breakApartLoops(of: $0) },
            removeLoops: { removeLoops(of: $0) },
            nest: { nest($0) },
            makePattern: patternDesign.flatMap { $0.isActive ? nil : { makePattern(from: $0, hidingOriginals: $1) } }
        )
    }
}

/// The Clip menu: what a clip's own menu does and the playhead cuts, for the
/// clips selected, so it can be found from the menu bar too. Making a clip's
/// look is in Design.
struct ClipCommands: Commands {
    @FocusedValue(\.clipActions) private var clip
    @FocusedValue(\.timelineActions) private var actions
    @FocusedValue(\.timelineMenuState) private var state
    @FocusedValue(\.activePanel) private var activePanel

    var body: some Commands {
        CommandMenu("Clip") { ClipMenuItems(clip: clip, actions: actions, state: state, activePanel: activePanel) }
    }
}

struct ClipMenuItems: View {
    /// Nil with no clip selected, which dims what acts on one.
    let clip: ClipActions?
    let actions: TimelineActions?
    let state: TimelineMenuState?
    /// Whose the keys are; the timeline's when nil.
    var activePanel: EditorPanel?

    private var shown: ClipMenuState? { clip?.state }
    private var ids: Set<UUID> { shown?.clips ?? [] }
    private func offers(_ item: KeyPath<TimelineMenuState, Bool>) -> Bool { state.offers(item, with: actions) }

    var body: some View {
        Section("At Playhead") {
            Button("Split Clip") { activePanel.fromTimeline { actions?.splitAtPlayhead() } }
                .keyboardShortcut("b", modifiers: .command)
                .disabled(!offers(\.canSplit))
            Button("Split All Clips") { activePanel.fromTimeline { actions?.splitAllAtPlayhead() } }
                .keyboardShortcut("b", modifiers: [.command, .shift])
                .disabled(!offers(\.canSplitAll))
            // Whichever panel has the keys: it changes nothing there.
            Button("Add Freeze Frame") { actions?.addFreezeFrame() }
                .keyboardShortcut("f", modifiers: .option)
                .disabled(!offers(\.canFreezeFrame))
            Menu("Ease Keyframes") {
                KeyframeEasePresetItems { preset in activePanel.fromTimeline { actions?.ease(preset) } }
            }
            .disabled(actions == nil)
        }
        Section("Selection") {
            // Says what it would do: off, or on again when all are off.
            Button(state?.enabledToggle?.title ?? "Turn Clip Off") { MenuKey.unlessTyped { actions?.toggleEnabled() } }
                .menuKey("v")
                .disabled(actions == nil || state?.enabledToggle == nil)
            Button(shown?.isMuted == true ? "Unmute Sound" : "Mute Sound") {
                clip?.edit(ids) { [muted = shown?.isMuted != true] in $0.soundMuted = muted }
            }
            .disabled(shown?.playsSound != true)
            BarColorMenu(
                current: shown?.color, isMixed: shown?.hasMixedColors ?? true,
                onSet: { color in clip?.edit(ids) { $0.color = color } },
                onPickOther: { clip?.pickColor(ids) }
            )
            .disabled(clip == nil)
            moveMenu
        }
        Section("Time") {
            speedMenu
            blendingMenu
            shutterMenu
            if shown?.hasLoop == true {
                Button("Break Apart Loop") { clip?.breakApartLoops(ids) }
                    .help("Make each iteration a clip")
                Button("Remove Loop") { clip?.removeLoops(ids) }
                    .help("Keep one iteration")
            }
        }
        Section("Sound") {
            soundMenu
            Button("Detach Audio") { clip?.detachAudio(ids) }
                .disabled(shown?.canDetachAudio != true)
        }
        Divider()
        Button("Put in New Timeline") { clip?.nest(ids) }
            .disabled(clip == nil)
            .help("Move the selected clips into a timeline of their own, which stands in their place")
        Button("Show in Assets") {
            MenuKey.unlessTyped {
                if let piece = shown?.footage { NotificationCenter.default.post(name: .revealInBrowser, object: piece) }
            }
        }
        .menuKey("f", modifiers: .shift)
        .disabled(shown?.footage == nil)
    }

    private var moveMenu: some View {
        Menu("Move") {
            Button("One Frame Earlier") { MenuKey.unlessTyped { actions?.nudge(-1) } }
                .menuKey(",")
                .disabled(!offers(\.canNudgeEarlier))
            Button("One Frame Later") { MenuKey.unlessTyped { actions?.nudge(1) } }
                .menuKey(".")
                .disabled(!offers(\.canNudgeLater))
            Button("Ten Frames Earlier") { MenuKey.unlessTyped { actions?.nudge(-10) } }
                .menuKey(",", modifiers: .shift)
                .disabled(!offers(\.canNudgeEarlier))
            Button("Ten Frames Later") { MenuKey.unlessTyped { actions?.nudge(10) } }
                .menuKey(".", modifiers: .shift)
                .disabled(!offers(\.canNudgeLater))
            Divider()
            Button("Up a Layer") { MenuKey.unlessTyped { clip?.moveAcrossLayers(ids, -1) } }
                .menuKey(.upArrow, modifiers: .option)
            Button("Down a Layer") { MenuKey.unlessTyped { clip?.moveAcrossLayers(ids, 1) } }
                .menuKey(.downArrow, modifiers: .option)
        }
        .disabled(clip == nil)
    }

    private var speedMenu: some View {
        Menu("Speed") {
            ForEach([25.0, 50, 100, 200, 400], id: \.self) { percent in
                Toggle(percent == 100 ? "Normal (100%)" : "\(Int(percent))%", isOn: Binding(
                    get: { shown?.speed == percent },
                    set: { _ in clip?.editTime(ids) { $0.speed = AnimatedValue(percent) } }
                ))
            }
            if shown?.hasSpeedRamp == true {
                Divider()
                Button("Remove Speed Ramp") { clip?.editTime(ids) { $0.speed = AnimatedValue(100) } }
            }
        }
        .disabled(shown?.hasSpeed != true)
    }

    private var blendingMenu: some View {
        Menu("Frame Blending") {
            ForEach(FrameBlending.allCases) { mode in
                Toggle(mode.name, isOn: Binding(
                    get: { shown?.frameBlending == mode },
                    set: { _ in clip?.editTime(ids) { $0.frameBlending = mode } }
                ))
            }
        }
        .disabled(shown?.hasFrames != true)
    }

    private var shutterMenu: some View {
        Menu("Shutter") {
            Toggle("Motion Blur", isOn: Binding(
                get: { shown?.hasMotionBlur ?? false },
                set: { on in clip?.edit(ids) { $0.shutter.motionBlur = on ? MotionBlur() : nil } }
            ))
            Toggle("Trails", isOn: Binding(
                get: { shown?.hasTrails ?? false },
                set: { on in clip?.edit(ids) { $0.shutter.trails = on ? Trails(count: 4, delay: CMTime(value: 1, timescale: 12), decay: 0.6) : nil } }
            ))
        }
        .disabled(shown?.hasFrames != true)
    }

    private var soundMenu: some View {
        Menu("Sound at Other Speeds") {
            ForEach(SoundMode.allCases) { mode in
                Toggle(mode.name, isOn: Binding(
                    get: { shown?.soundMode == mode },
                    set: { _ in clip?.editTime(ids) { $0.sound = mode } }
                ))
            }
        }
        .disabled(shown?.playsSound != true)
    }
}
