import SwiftUI

/// What the Design menu opens each designer on: worked out from what is
/// selected, by the rules of the items in a clip's own menu. Nil, or empty,
/// where that designer has nothing to open on.
struct DesignTargets: Equatable {
    var timelineID: UUID
    /// The clips for the Motion Designer: those picked together, on one
    /// layer, or the selected one. Not songs, nor clips playing backwards.
    var motion: Set<UUID> = []
    var keyframes: Keyframes?
    /// The clip for the Mask Designer.
    var mask: UUID?
    /// The clip for each designer that works on one effect, and the effect.
    var effects: [EffectDesignerKind: EffectTarget] = [:]
    /// The clip and the end of its transition for the Transition Designer.
    var transition: TransitionTarget?
    /// The song of the Music clip for Beat Match.
    var song: UUID?
    var pattern: Pattern?

    struct Keyframes: Equatable {
        var clipID: UUID
        /// The control selected in the effects panel, or one of its effect's;
        /// nil for the designer to pick.
        var control: KeyframingTarget?
    }

    struct EffectTarget: Equatable {
        var clipID: UUID
        /// The effect selected in the effects panel, if any.
        var picked: UUID?
    }

    struct TransitionTarget: Equatable {
        var clipID: UUID
        var edge: TransitionEdge
    }

    /// A pattern, by the clip that shows it.
    struct Pattern: Equatable {
        var timelineID: UUID
        var clipID: UUID
    }

    /// For `clips` selected in a timeline, with an effect or a control of
    /// the clip's selected in the effects panel, or its transition at
    /// `edge` on the timeline. `locked` are clips open in
    /// the Motion Designer, which nothing else may open.
    static func make(
        clips ids: Set<UUID>, effect: UUID? = nil, control: UUID? = nil, edge: TransitionEdge? = nil, in timelineID: UUID, of project: EditingProject, locked: Set<UUID> = []
    ) -> DesignTargets {
        var targets = DesignTargets(timelineID: timelineID)
        guard !ids.isEmpty, ids.isDisjoint(with: locked), let timeline = project.timeline(id: timelineID) else { return targets }
        let layers = timeline.layers.filter { layer in layer.clips.contains { ids.contains($0.id) } }
        guard layers.count == 1, let layer = layers.first else { return targets }
        let clips = layer.clips.filter { ids.contains($0.id) }
        if layer.kind != .music, clips.allSatisfy({ !$0.isReversed }) { targets.motion = Set(clips.map(\.id)) }
        // The rest work on one clip.
        guard clips.count == 1, let clip = clips.first else { return targets }
        if project.hasEffectStack(clip) {
            targets.mask = clip.id
            for kind in EffectDesignerKind.offered(for: clip) { targets.effects[kind] = EffectTarget(clipID: clip.id, picked: effect) }
            let controls = project.keyframingTargets(in: clip)
            if !controls.isEmpty {
                targets.keyframes = Keyframes(clipID: clip.id, control: picked(effect: effect, control: control, among: controls, in: clip, of: project))
            }
        }
        targets.transition = clip.designedTransition(picked: edge).map { TransitionTarget(clipID: clip.id, edge: $0) }
        switch clip.source {
        case .media(let assetID) where layer.kind == .music && project.mediaClip(id: assetID)?.url != nil:
            targets.song = assetID
        case .timeline(let nestedID) where project.timeline(id: nestedID)?.isPattern == true:
            targets.pattern = Pattern(timelineID: nestedID, clipID: clip.id)
        default: break
        }
        return targets
    }

    /// The control selected, or of the effect selected the first one a
    /// method drives, or else its first (as its ⋯ menu's item picks).
    private static func picked(
        effect: UUID?, control: UUID?, among controls: [KeyframingTarget], in clip: TimelineClip, of project: EditingProject
    ) -> KeyframingTarget? {
        guard let effect else { return nil }
        if let control, controls.contains(.control(effectID: effect, controlID: control)) { return .control(effectID: effect, controlID: control) }
        let own = controls.filter { if case .control(effect, _) = $0 { true } else { false } }
        return own.first { project.keyframingEffect(driving: $0, in: clip) != nil } ?? own.first
    }
}

/// What the Design menu does in the window in front. Equal to another that
/// opens the same things, so that an edit which changes none of them
/// doesn't rebuild the menu bar; the closures read the project as they run.
struct DesignActions: Equatable {
    var targets: DesignTargets
    var openMotion: (Set<UUID>) -> Void
    var openKeyframes: (DesignTargets.Keyframes) -> Void
    var openMask: (_ clipID: UUID) -> Void
    var openEffect: (EffectDesignerKind, DesignTargets.EffectTarget) -> Void
    var openTransition: (DesignTargets.TransitionTarget) -> Void
    var openBeatMatch: (_ assetID: UUID) -> Void
    var openPattern: (DesignTargets.Pattern) -> Void

    nonisolated static func == (lhs: DesignActions, rhs: DesignActions) -> Bool { lhs.targets == rhs.targets }
}

private struct DesignActionsKey: FocusedValueKey { typealias Value = DesignActions }

extension FocusedValues {
    var designActions: DesignActions? {
        get { self[DesignActionsKey.self] }
        set { self[DesignActionsKey.self] = newValue }
    }
}

/// Publishes the Design menu's actions from a view of its own, which follows
/// what is selected in the effects panel so the timeline's body doesn't
/// have to. None while a designer is open.
struct DesignMenuPublisher: View {
    let project: EditingProject
    let timelineID: UUID
    /// The clips picked together, else the one selected.
    let clips: Set<UUID>
    /// The transition selected on it, rather than the clip.
    var edge: TransitionEdge?
    let effects: EffectsPanelState
    let openTimeline: (_ id: UUID, _ clipID: UUID) -> Void

    @Environment(KeyframeGraphHUDs.self) private var graphs: KeyframeGraphHUDs?
    @Environment(MotionDesignController.self) private var motionDesign: MotionDesignController?
    @Environment(BeatMatchController.self) private var beatMatch: BeatMatchController?
    @Environment(PatternDesignController.self) private var patternDesign: PatternDesignController?
    @Environment(ProjectState.self) private var projectState: ProjectState?
    @Environment(\.musicView) private var musicView

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .focusedSceneValueUnlessDrafting(\.designActions, patternDesign?.isActive == true ? nil : actions)
    }

    private var actions: DesignActions {
        // The project as it is when an item is picked, which may have
        // changed since these were made (see `DesignActions`).
        let drawn = projectState == nil ? project : nil
        let live = { [projectState, musicView] () -> EditingProject in
            guard let stored = projectState?.value else { return drawn ?? .empty }
            return musicView.map { stored[musicIn: $0] } ?? stored
        }
        return DesignActions(
            targets: .make(
                clips: clips, effect: effects.selectedEffectID, control: effects.selectedControlID, edge: edge,
                in: timelineID, of: project, locked: projectState?.lockedClipIDs ?? []
            ),
            openMotion: { [motionDesign, live, timelineID] in motionDesign?.open(clips: $0, in: timelineID, of: live()) },
            openKeyframes: { [graphs, timelineID] in
                graphs?.showDesigner(KeyframeDesignerKey(timelineID: timelineID, clipID: $0.clipID), target: $0.control)
            },
            openMask: { [graphs, timelineID] in graphs?.openMaskDesigner(KeyframeDesignerKey(timelineID: timelineID, clipID: $0)) },
            openEffect: { [graphs, timelineID] kind, target in
                graphs?.openEffectDesigner(kind, KeyframeDesignerKey(timelineID: timelineID, clipID: target.clipID), effect: target.picked)
            },
            openTransition: { [graphs, timelineID] in
                graphs?.openTransitionDesigner(KeyframeDesignerKey(timelineID: timelineID, clipID: $0.clipID), edge: $0.edge)
            },
            openBeatMatch: { [beatMatch, live] in beatMatch?.open(assetID: $0, in: live()) },
            openPattern: { openTimeline($0.timelineID, $0.clipID) }
        )
    }
}

/// The Design menu's items: each designer, opened on what is selected, so
/// that they can be found from the menu bar and not only in the menus of the
/// clips and effects they work on. One with nothing to open on is dimmed, and
/// its help says what to select.
struct DesignMenuItems: View {
    let actions: DesignActions?
    /// New Pattern; nil with no project in front.
    let newPattern: FileMenuAction?
    /// New Pattern from Clips, for the clips selected (`ClipActions`).
    let clip: ClipActions?

    private var targets: DesignTargets? { actions?.targets }

    var body: some View {
        Section("Motion and Music") {
            let motion = targets?.motion ?? []
            Button(motion.count > 1 ? "Motion Designer for Selection…" : "Motion Designer…") { actions?.openMotion(motion) }
                .disabled(motion.isEmpty)
                .help("Retime clips to the music. Select a clip, or several on one layer.")
            Button("Keyframe Designer…") { if let keyframes = targets?.keyframes { actions?.openKeyframes(keyframes) } }
                .disabled(targets?.keyframes == nil)
                .help("Make keyframes from a sound, the beats, a wiggle and more. Select a clip with an effect, or the control itself in the effects panel.")
            Button("\(Design.ToolTone.transitionDesigner.name)…") { if let transition = targets?.transition { actions?.openTransition(transition) } }
                .disabled(targets?.transition == nil)
                .help("Pick a transition from pictures of each, shape its curve and set where it opens. Select a transition, or a clip with one.")
            Button("Beat Match…") { if let song = targets?.song { actions?.openBeatMatch(song) } }
                .disabled(targets?.song == nil)
                .help("Find a song's beats and set its tempo. Select a clip on the Music layer.")
        }
        Section("Picture") {
            Button("Mask Designer…") { if let mask = targets?.mask { actions?.openMask(mask) } }
                .disabled(targets?.mask == nil)
                .help("Draw a mask and combine its parts. Select a clip with a picture.")
            ForEach(EffectDesignerKind.allCases) { kind in
                Button("\(kind.name)…") { if let target = targets?.effects[kind] { actions?.openEffect(kind, target) } }
                    .disabled(targets?.effects[kind] == nil)
                    .help(kind.help)
            }
        }
        Section("Patterns") {
            Button("Edit in Pattern Designer") { if let pattern = targets?.pattern { actions?.openPattern(pattern) } }
                .disabled(targets?.pattern == nil)
                .help("Select a pattern's clip.")
            Button("New Pattern") { newPattern?() }
                .disabled(newPattern == nil)
                .help("Make an empty pattern and open it in the Pattern Designer.")
            Menu((clip?.state.clips.count ?? 0) > 1 ? "New Pattern from Clips" : "New Pattern from Clip") {
                Button("Keep Originals") { makePattern(hidingOriginals: false) }
                Button("Hide Originals") { makePattern(hidingOriginals: true) }
            }
            .disabled(clip?.makePattern == nil || clip?.state.canMakePattern != true)
        }
    }

    private func makePattern(hidingOriginals: Bool) {
        if let clip { clip.makePattern?(clip.state.clips, hidingOriginals) }
    }
}
