import AppKit
import CoreMedia
import SwiftUI

/// The effects panel's rows for the clip's anchor point and each of its
/// effects: an effect's header and ⋯ menu, its controls in order, and the
/// rows of the clip's own that sit among them.
extension EffectsPanel {
    // MARK: Anchor point

    func anchorRow(_ c: RowContext) -> some View {
        let clip = c.clip
        let animated = clip.anchorPoint.isAnimated
        // A viewer handle moving the anchor shows here as it goes
        // (`ProjectState.heldParts`); only then is the held project read,
        // within the clip rows' own `StackRow`.
        let held = projectState.flatMap { $0.heldParts.contains(clip.id) ? $0.held : nil }
        let shown = held?.clipAndLayer(clip.id, in: timelineID)?.clip.anchorPoint ?? clip.anchorPoint
        let value = shown.value(at: c.sourceNow(animated: animated))
        let key = ParameterKey(timelineID: timelineID, parameter: .anchorPoint(clipID: clip.id))
        return labelled(
            ParameterRow(
                name: "Anchor",
                components: [value.x, value.y],
                unit: " px",
                componentNames: ["X", "Y"],
                isAnimated: clip.anchorPoint.isAnimated,
                isSelected: false,
                keyframeTimes: shown.keyframes.map { clip.timelineTime(forShownSourceTime: $0.time, frame: c.timeline.frameDuration) },
                playhead: c.frameTime(animated: animated),
                onReset: {
                    editClip(clip.id) { $0.anchorPoint = AnimatedValue(Vector2.zero) }
                },
                showsReset: { [state = projectState, timelineID] in
                    let current = state?.held?.clipAndLayer(clip.id, in: timelineID)?.clip.anchorPoint ?? clip.anchorPoint
                    return current != AnimatedValue(Vector2.zero)
                },
                onSelect: {},
                onSetComponent: { index, newValue in
                    editClip(clip.id) { clip in
                        var vector = clip.anchorPoint.value(at: c.now.sourceNow)
                        if index == 0 { vector.x = newValue } else { vector.y = newValue }
                        clip.anchorPoint.set(vector, at: c.now.sourceNow)
                    }
                },
                onToggleAnimated: { editClip(clip.id) { $0.anchorPoint.setAnimated(!$0.anchorPoint.isAnimated, at: c.now.sourceNow) } },
                onToggleKeyframe: { editClip(clip.id) { $0.anchorPoint.toggleKeyframe(at: c.now.sourceNow) } },
                onSeek: onSeek,
                onShowGraph: graphs.map { graphs in { graphs.show(key) } }
            ) {
                Button("Reset") { editClip(clip.id) { $0.anchorPoint = AnimatedValue(Vector2.zero) } }
                    .disabled(clip.anchorPoint == AnimatedValue(Vector2.zero))
            },
            lane: ParameterLane(
                id: key, marks: shown.marks, geometry: c.geometry, playhead: c.frameTime(animated: animated),
                height: EffectsPanelMetrics.rowHeight, onSeek: onSeek,
                edits: LaneKeyframeEdits { (change: @escaping (inout AnimatedValue<Vector2>) -> Void) in editClip(clip.id) { change(&$0.anchorPoint) } }
            )
        )
        .help(clip.source == .graphic
              ? "Where scale and rotation turn about, from the middle of the first shape. It is the top of the stack, so it applies to every step."
              : "Where scale and rotation turn about, from the center of the picture. It is the top of the stack, so it applies to every step.")
    }

    // MARK: Effects

    /// An effect's rows: its header, notes, and its controls under their
    /// sections' headers. A graphic clip's drawing (`isDrawing`) is the
    /// clip's own content rather than an effect: its header has no handle,
    /// checkbox or thumbnail, and its menu neither moves, copies, turns
    /// off nor deletes it.
    @ViewBuilder
    func effectRows(_ effect: Effect, _ c: RowContext, isDrawing: Bool = false) -> some View {
        let clip = c.clip
        let collapsed = state.isCollapsed(effect.id)
        // Sound effects are in a stack of their own, and have no notes
        // about what the picture effects around them do.
        let stack = clip.stack(holding: effect.id) ?? \.effects
        let index = clip[keyPath: stack].index(of: effect.id) ?? 0
        let note = effect.kind.isAudio ? nil : project.note(forEffectAt: index, in: clip, on: c.layer, of: c.timeline)
        // Faded only when it is off or can't apply; one at its defaults is
        // as ready to adjust as any.
        let dimmed = !effect.enabled || note?.dims == true
        // The whole effect, its controls included, is outlined while it is
        // selected: it is what Delete and Copy take. A selected control is
        // outlined on its own instead, as Delete takes only the control.
        let headerKey = EffectHeaderKey(
            timelineID: timelineID, clip: clip, effect: effect, note: note, collapsed: collapsed, dimmed: dimmed,
            thumbnail: isDrawing ? nil : thumbnails[effect.id].map(ObjectIdentifier.init),
            isRenaming: renamingEffectID == effect.id, showUpTo: state.showUpTo,
            canPaste: EditorClipboard.shared.hasEffects,
            showsLanes: showsKeyframeLanes, lane: LaneKey(c.geometry), frameSize: c.timeline.frameSize
        )
        VStack(alignment: .leading, spacing: 0) {
            StackRow(key: headerKey) {
                labelled(
                    EffectHeaderRow(
                        effect: effect,
                        isCollapsed: collapsed,
                        isSelected: false,
                        clipID: clip.id,
                        thumbnail: isDrawing ? nil : thumbnails[effect.id],
                        isDrawing: isDrawing,
                        accessibilitySummary: nil,
                        isDimmed: dimmed,
                        isFlagged: !effect.pasteChanges.isEmpty,
                        onToggleCollapsed: { state.toggleCollapsed(effect.id) },
                        onSetEnabled: { value in editEffect(effect.id, in: clip) { $0.enabled = value } },
                        onSelect: { state.click(effect: effect.id, in: rowOrder(clip)) },
                        onRename: { name in editEffect(effect.id, in: clip) { $0.name = name } },
                        isRenaming: Binding(
                            get: { renamingEffectID == effect.id },
                            // A missing effect keeps the name it was saved with.
                            set: { renamingEffectID = $0 && effect.missing == nil ? effect.id : nil }
                        )
                    ) {
                        if isDrawing { drawingMenu(effect, in: clip) } else { effectMenu(effect, in: clip) }
                    },
                    lane: emptyLane(c)
                )
            }
            .equatable()
            if let note {
                besideLane(EffectNoteRow(note: note))
            }
            ForEach(effect.pasteChanges) { change in
                pasteChangeRow(change, of: effect, in: clip)
            }
            if !collapsed {
                if effect.kind == .equalizer {
                    PlayheadReader(playhead: playhead) { _ in
                        besideLane(
                            equalizerGraph(effect, of: clip, at: c.sourceNow(animated: true), dimmed: dimmed) {
                                expandedEqualizer = ExpandedEqualizer(clipID: clip.id, effectID: effect.id)
                            }
                            .frame(height: EqualizerGraph.panelHeight)
                        )
                    }
                }
                if let graph = effect.kind.toneGraph { toneGraphRow(effect, graph, c, effectDimmed: dimmed) }
                if effect.kind == .waveform {
                    waveformGraphRow(effect, c, effectDimmed: dimmed)
                }
                controlSections(effect, c, effectDimmed: dimmed)
                if effect.kind == .combinedMask { maskPartRows(effect, c, effectDimmed: dimmed) }
                if effect.kind == .subjectMask {
                    PlayheadReader(playhead: playhead) { _ in besideLane(subjectMaskSection(effect, c)) }
                }
                if effect.kind.readsAgainst {
                    againstRow(effect, c, effectDimmed: dimmed)
                }
                if effect.kind.takesInput {
                    inputRow(effect, c, effectDimmed: dimmed)
                }
                if onlyEffect == nil, effect.kind.cutsPicture, effect.missing == nil, clip.lineRestorer(of: effect.id) == nil {
                    besideLane(RestoreLinesRow { restoreLines(cutBy: effect, in: clip) })
                }
            }
        }
        .modifier(SelectedLaneRow(
            isSelected: state.isPicked(effect.id), showsLanes: showsKeyframeLanes, goesAcross: !collapsed && effect.kind.toneGraph != nil
        ))
        .rowPicking(isSelected: state.isPicked(effect.id), onToggle: { state.click(effect: effect.id, in: rowOrder(clip), as: .toggle) })
        // A drawing isn't a place in the stack to drop at or move.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(EffectStackLayout.space)) } action: { frame in
            if isDrawing { stackLayout.effects[effect.id] = nil } else { stackLayout.effects[effect.id] = frame }
        }
    }

    /// An effect's controls the panel lists (`Effect.panelSections`): each
    /// section under its header, a Text effect's font axes after its
    /// Character controls. A section with nothing to show has no header.
    @ViewBuilder
    func controlSections(_ effect: Effect, _ c: RowContext, effectDimmed: Bool) -> some View {
        let axes = effect.kind == .text ? effect.text.map { FontCatalog.axes(of: $0.fontName) } ?? [] : []
        let groups = effect.panelSections()
        // Controls move only where the order is theirs alone: a sectioned
        // effect lists them in its sections' order.
        let movable = effect.kind.sections.isEmpty
        ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
            let groupAxes = group.section?.holdsFontAxes == true ? axes : []
            if let section = group.section, !group.controls.isEmpty || !groupAxes.isEmpty {
                labelled(ControlSectionHeader(name: section.name), lane: emptyLane(c))
            }
            ForEach(group.controls.filter { !effect.isOfAnotherChannel($0, than: state.shownChannel(of: effect.id)) }) { control in
                controlRow(control, of: effect, c, effectDimmed: effectDimmed, movable: movable)
            }
            ForEach(groupAxes) { axis in
                variationRow(axis, of: effect, c, effectDimmed: effectDimmed)
            }
        }
        // Letters styled apart, each run under a header of its letters,
        // with the settings it has its own of.
        if effect.kind == .text, let text = effect.text {
            ForEach(text.runs.filter { !$0.style.ownSettings.isEmpty }, id: \.start) { run in
                labelled(ControlSectionHeader(name: "Letters", detail: text.quotedLetters(of: run)), lane: emptyLane(c))
                ForEach(run.style.ownSettings, id: \.self) { setting in
                    runRow(setting, of: run, in: effect, c, effectDimmed: effectDimmed)
                }
            }
        }
    }
    /// What a Blending step blends with, or a package's look reads: the
    /// backdrop, or for a look its input or nothing; or the clip's own
    /// picture as it was before one of the effects above it.
    private func againstRow(_ effect: Effect, _ c: RowContext, effectDimmed: Bool) -> some View {
        let clip = c.clip
        let index = clip.effects.index(of: effect.id) ?? 0
        let above = clip.effects.effectsAbove(index)
        // Blending reads the backdrop by default; a look its input, if it
        // takes one (Displace's map).
        let blends = effect.kind == .blending
        let unset = blends ? "Backdrop" : effect.kind.takesInput ? "Its Input" : "None"
        var options: [(id: String, name: String)] = [("backdrop", unset)]
        options += above.map { ($0.id.uuidString, "Before \($0.displayName)") }
        // An effect that is gone, or has been moved below the step, can't be
        // read; the step does nothing until it points somewhere else.
        if let against = effect.against, !above.contains(where: { $0.id == against }) {
            options.append((against.uuidString, "Unavailable"))
        }
        return labelled(
            ChoiceRow(
                name: "Against",
                indent: EffectsPanelMetrics.controlIndent - 12,
                options: options,
                selected: effect.against?.uuidString ?? "backdrop",
                isSelected: false,
                dragHandle: nil,
                showsMenu: false,
                isDimmed: effectDimmed,
                onSelect: {},
                onChoose: { choice in editEffect(effect.id, in: clip) { $0.against = UUID(uuidString: choice) } },
                menu: { EmptyView() }
            ),
            lane: emptyLane(c)
        )
        .help(blends
              ? "What the clip is blended with: the backdrop, or its own picture before an earlier effect"
              : "What it reads besides the picture reaching it: its input, or the clip's own picture before an earlier effect")
    }

    /// Duplicate, Copy, Save as Preset and Delete act on all the effects
    /// picked with this one; the rest only on this one.
    @ViewBuilder
    private func effectMenu(_ effect: Effect, in clip: TimelineClip) -> some View {
        let actedOn = effectsActedOn(effect, in: clip)
        let several = actedOn.count > 1
        Button(several ? "Duplicate \(actedOn.count) Effects" : "Duplicate") { for effect in actedOn { duplicate(effect, in: clip) } }
            .keyboardShortcut("d", modifiers: .command)
        // A missing effect can be turned off, moved, copied and deleted,
        // but what it holds can't be read, so not changed.
        if effect.missing == nil {
            Button("Reset") { editEffect(effect.id, in: clip) { $0.reset(in: timeline?.frameSize) } }
                .disabled(effect.controls.allSatisfy { $0.isNoOp && !$0.isAnimated } && effect.controls.count == effect.kind.controlKinds.count)
            Button("Rename") { renamingEffectID = effect.id }
        }
        convertToPathItem(effect, in: clip)
        lineSnapItems(effect, in: clip)
        maskItems(effect, actedOn: actedOn, in: clip)
        if effect.kind.cutsPicture, effect.missing == nil {
            Button("Restore Lines") { restoreLines(cutBy: effect, in: clip) }
                .disabled(clip.lineRestorer(of: effect.id) != nil)
                .help(RestoreLinesRow.help)
        }
        Button(effect.enabled ? "Disable" : "Enable") { editEffect(effect.id, in: clip) { $0.enabled.toggle() } }
        keyframeDesignerItem(effect, in: clip)
        effectDesignerItems(effect, in: clip)
        if !effect.kind.isAudio, effect.missing == nil {
            Toggle("Show Up to Here", isOn: Binding(
                get: { state.showUpTo == EffectsPanelState.ShowUpTo(clipID: clip.id, effectID: effect.id) },
                set: { state.showUpTo = $0 ? EffectsPanelState.ShowUpTo(clipID: clip.id, effectID: effect.id) : nil }
            ))
        }
        if effect.kind == .transform {
            Toggle("Moves Anchor", isOn: Binding(
                get: { effect.movesAnchor },
                set: { value in editEffect(effect.id, in: clip) { $0.movesAnchor = value } }
            ))
        }
        let addable = effect.missingControlKinds.filter { effect.kind.panelLists($0) }
        if !addable.isEmpty {
            Menu("Add Control") {
                ForEach(addable) { kind in
                    Button(kind.name) { editEffect(effect.id, in: clip) { $0.addControl(kind) } }
                }
            }
        }
        ParameterRowMenuItems(timelineID: timelineID, clip: clip, effectID: effect.id)
        Divider()
        Button(several ? "Copy \(actedOn.count) Effects" : "Copy") { copy(actedOn, from: clip) }
            .keyboardShortcut("c", modifiers: .command)
        Button("Paste") { paste(in: clip, below: effect) }
            .keyboardShortcut("v", modifiers: .command)
            .disabled(!EditorClipboard.shared.hasEffects)
        Button(several ? "Save \(actedOn.count) Effects as Preset…" : "Save as Preset…") {
            askPresetName(for: Set(actedOn.map(\.id)), in: clip, suggesting: several ? "\(project.clipName(clip.id, in: timelineID)) look" : effect.displayName)
        }
        Button("Save Whole Stack as Preset…") { askPresetName(for: nil, in: clip, suggesting: "\(project.clipName(clip.id, in: timelineID)) look") }
        Divider()
        Button(several ? "Delete \(actedOn.count) Effects" : "Delete", role: .destructive) { delete(actedOn, from: clip) }
    }

    /// Keyframe Designer…, which opens the clip's designer on `control`, or
    /// else this effect's first control a method drives, or its first
    /// numeric one. Not for one with no numeric controls, nor a clip with
    /// no picture stack to hold the method.
    @ViewBuilder
    func keyframeDesignerItem(_ effect: Effect, in clip: TimelineClip, control: EffectControl? = nil) -> some View {
        let controls = EditingProject.designableControls(of: effect)
        if let graphs, !controls.isEmpty, project.hasEffectStack(clip) {
            let targets = controls.map { KeyframingTarget.control(effectID: effect.id, controlID: $0.id) }
            let target = control.map { KeyframingTarget.control(effectID: effect.id, controlID: $0.id) }
                ?? targets.first { project.keyframingEffect(driving: $0, in: clip) != nil } ?? targets[0]
            Button("Keyframe Designer…") {
                graphs.showDesigner(KeyframeDesignerKey(timelineID: timelineID, clipID: clip.id), target: target)
            }
            .help("Make this control's keyframes from a sound, the beats, a wiggle, a wave and more, against its graph")
        }
    }

    /// Snap Mask to Lines, for a Path Mask, wherever it is listed, and the
    /// same at each keyframe of one that has several.
    @ViewBuilder
    func lineSnapItems(_ effect: Effect, in clip: TimelineClip) -> some View {
        if effect.kind == .pathMask, effect.missing == nil {
            let isDriven = effect.control(.path).map { project.keyframingEffect(driving: .control(effectID: effect.id, controlID: $0.id), in: clip) != nil } ?? true
            Button("Snap Mask to Lines") { snapToLines(effect, in: clip, .shown) }
                .disabled(isDriven || state.lineSnap.isWorking)
                .help("Clean up the mask: move its outline onto the drawn lines near it, in this clip or the layers below. What has no line near it stays as you drew it.")
            if let path = effect.control(.path), path.isAnimated, path.number.keyframes.count > 1 {
                Button("Snap All Keyframes to Lines") { snapToLines(effect, in: clip, .everyKeyframe) }
                    .disabled(isDriven || state.lineSnap.isWorking)
                    .help("Do that at each of its \(path.number.keyframes.count) keyframes, on the drawing there")
            }
        }
    }

    private func snapToLines(_ effect: Effect, in clip: TimelineClip, _ extent: LineSnapModel.Extent) {
        state.lineSnap.snap(
            .init(effectID: effect.id, clipID: clip.id, timelineID: timelineID, time: playhead.time, extent: extent),
            in: $project, copies: renderer?.viewerCopies.index
        ) { history?.nameNextStep("Snap Mask to Lines") }
    }

    /// Keyframe Designer… for a Path Mask's Path, which has no graph of its
    /// own: it opens on the mask's Scale, with its Position and Rotation
    /// beside it (docs/mask-path-keyframes.md).
    @ViewBuilder
    func pathDesignerItem(_ control: EffectControl, of effect: Effect, in clip: TimelineClip) -> some View {
        if let design = designPath(control, of: effect, in: clip) {
            Button("Keyframe Designer…", action: design)
                .help("Move, size or turn the whole mask from a sound, the beats, a wiggle, a wave and more")
        }
    }

    private func designPath(_ control: EffectControl, of effect: Effect, in clip: TimelineClip) -> (() -> Void)? {
        guard graphs != nil, onlyEffect == nil, control.kind.isPath, effect.kind == .pathMask, project.hasEffectStack(clip) else { return nil }
        return {
            // One deleted, or a mask from before it had any, gets it back.
            let scale = effect.control(.maskScale) ?? EffectControl(kind: .maskScale)
            if effect.control(.maskScale) == nil {
                editEffect(effect.id, in: clip) { if $0.control(.maskScale) == nil { $0.controls.append(scale) } }
            }
            openDesigner(on: .control(effectID: effect.id, controlID: scale.id), of: clip)
        }
    }

    /// The designers this effect is worked on in: a Text effect's or a
    /// Text Behavior's Text Designer…. Not in a designer.
    @ViewBuilder
    func effectDesignerItems(_ effect: Effect, in clip: TimelineClip) -> some View {
        if let graphs, onlyEffect == nil, project.hasEffectStack(clip) {
            ForEach(EffectDesignerKind.allCases.filter { $0.works(on: effect, in: clip) }) { kind in
                Button("\(kind.name)…") {
                    graphs.openEffectDesigner(kind, KeyframeDesignerKey(timelineID: timelineID, clipID: clip.id), effect: effect.id)
                }
                .help(kind.help)
            }
        }
    }

    /// The badge for the method making a control's keyframes, if one does.
    func methodBadge(_ target: KeyframingTarget, _ c: RowContext) -> KeyframeMethodBadgeInfo? {
        KeyframeMethodBadgeInfo(driving: target, in: c.clip, of: c.timeline, project: project)
    }

    /// Opens the clip's Keyframe Designer on a control.
    func openDesigner(on target: KeyframingTarget, of clip: TimelineClip) {
        graphs?.showDesigner(KeyframeDesignerKey(timelineID: timelineID, clipID: clip.id), target: target)
    }

    /// What a double-click on a control's name does: the Keyframe Designer
    /// on it, as its menu's item. Not inside another designer.
    func designOnDoubleClick(_ control: EffectControl, of effect: Effect, in clip: TimelineClip) -> (() -> Void)? {
        if control.kind.isPath { return designPath(control, of: effect, in: clip) }
        guard graphs != nil, onlyEffect == nil, control.isDrivable, !effect.kind.isKeyframing, project.hasEffectStack(clip) else { return nil }
        return { openDesigner(on: .control(effectID: effect.id, controlID: control.id), of: clip) }
    }

    /// Convert to Path, for a Rectangle, Ellipse, Polygon or Star: the same
    /// shape as a Path, in its place in the stack, its points the shape's
    /// at the playhead, to edit with the pen (see docs/pen-tool.md).
    @ViewBuilder
    private func convertToPathItem(_ effect: Effect, in clip: TimelineClip) -> some View {
        if Effect.convertibleToPath.contains(effect.kind) {
            Button("Convert to Path") {
                // Read as it acts: the panel isn't drawn again as the
                // playhead moves.
                let time = clip.shownSourceTime(atTimelineTime: playhead.time, frame: timeline?.frameDuration ?? .zero)
                guard let path = effect.convertedToPath(at: time) else {
                    // A size or radius of zero there: no outline to keep.
                    return RefusalNotice.shared.tell("\u{201C}\(effect.displayName)\u{201D} has no size at the playhead, so there is no outline to make a path from.")
                }
                editClip(clip.id) { clip in
                    guard let index = clip.effects.index(of: effect.id) else { return }
                    clip.effects[index] = path
                }
                // A method writing to the shape's outline has nothing left
                // to write to.
                project.removeOrphanedKeyframing(onClip: clip.id, in: timelineID)
                state.select(effect: path.id)
            }
            .help("Turn the shape into a path of points, to edit with the pen")
        }
    }

    /// A Waveform's kind of graph, as the inspector's Graph picks it
    /// (`WaveformGraph`): a pop-up over its settings, reading Custom while
    /// they match none.
    private func waveformGraphRow(_ effect: Effect, _ c: RowContext, effectDimmed: Bool) -> some View {
        let current = WaveformGraph.current(of: effect)
        let custom = "custom"
        let options = WaveformGraph.allCases.map { ($0.rawValue, $0.name) } + (current == nil ? [(custom, "Custom")] : [])
        return labelled(
            ChoiceRow(
                name: "Graph",
                indent: EffectsPanelMetrics.controlIndent - 12,
                options: options,
                selected: current?.rawValue ?? custom,
                isSelected: false,
                showsMenu: false,
                isDimmed: effectDimmed,
                onSelect: { state.select(effect: effect.id) },
                onChoose: { picked in
                    guard let graph = WaveformGraph(rawValue: picked) else { return }
                    editEffect(effect.id, in: c.clip) { graph.apply(to: &$0) }
                },
                menu: { EmptyView() }
            ),
            lane: emptyLane(c)
        )
    }

    /// A Subject Mask's mattes at the playhead, and its fixes.
    func subjectMaskSection(_ effect: Effect, _ c: RowContext) -> SubjectMaskSection {
        let time = c.now.frameTime
        let maker = renderer?.subjectMasks
        // Read so the section follows the mattes as they are made.
        _ = maker?.version
        let followed = SubjectFixAiming.followed(by: c.clip, in: c.timeline, at: time, project: project, follows: effect.subjectFollows)
        let made = followed.map { SubjectMaskStore.shared.frames(of: $0.url).contains($0.frame) } ?? false
        let note = followed != nil && maker?.workingOn == followed?.url ? maker?.progressNote : nil
        let status: String
        if followed == nil {
            status = c.clip.source == .adjustment
                ? "No footage under it here, so it cuts nothing."
                : "It cuts only video footage, and freeze frames added from it."
        } else if let note {
            let percent = Int((note.progress * 100).rounded())
            status = made
                ? "Finding the subject again with the fixes: \(percent)%."
                : "Finding the subject in \(note.name): \(percent)%. Nothing is cut here until it is found."
        } else if made {
            status = "Found for this frame. With Show Handles on, click in the viewer to add an area to the subject; Option-click to remove one."
        } else if let followed, maker?.waitsForCopy(of: followed.url) == true {
            status = "Waiting for the ProRes copy of this footage, which the subject is found in. Nothing is cut here until it is."
        } else {
            status = "Not found for this frame yet. Nothing is cut here until it is."
        }
        let fixes = effect.subjectFixes
        func isHere(_ fix: SubjectFix) -> Bool { fix.assetID == followed?.assetID && fix.frame == followed?.frame }
        return SubjectMaskSection(
            status: status, isWorking: note != nil, canFix: made,
            fixCount: fixes.count, fixesHere: fixes.filter(isHere).count,
            hardFrames: followed.map { hardFrames(of: $0, c) } ?? [],
            onFix: { kind in
                guard let fix = SubjectFixAiming.atFixPoint(
                    of: effect.id, on: c.clip, in: timelineID, at: time, project: project, kind: kind
                ) else { return }
                editEffect(effect.id, in: c.clip) { $0.subjectFixes.append(fix) }
            },
            onBrush: state.paintWithBrush.map { paint in { paint(c.clip.id, effect.id) } },
            onRemoveFixesHere: { editEffect(effect.id, in: c.clip) { $0.subjectFixes.removeAll(where: isHere) } },
            onRemoveAllFixes: { editEffect(effect.id, in: c.clip) { $0.subjectFixes = [] } },
            onGo: onSeek
        )
    }

    /// The frames of `followed`'s footage that its clip shows and whose
    /// mattes were repaired or are unsure, in timeline order.
    private func hardFrames(of followed: SubjectFixAiming.Followed, _ c: RowContext) -> [SubjectMaskSection.HardFrame] {
        SubjectMaskStore.shared.outcomes(of: followed.url).compactMap { frame, outcome in
            guard let outcome = SubjectMasker.Outcome(rawValue: outcome), outcome == .repaired || outcome == .unsure,
                  let time = SubjectFixAiming.time(of: frame, in: followed, timeline: c.timeline, project: project)
            else { return nil }
            return SubjectMaskSection.HardFrame(time: time, timecode: SubjectMaskSection.short(time.timecode(frameRate: c.timeline.frameRate)), outcome: outcome)
        }
        .sorted { $0.time < $1.time }
    }

    /// The ⋯ menu of a graphic clip's drawing: what changes its settings,
    /// not what would treat it as an effect in the stack.
    @ViewBuilder
    private func drawingMenu(_ effect: Effect, in clip: TimelineClip) -> some View {
        keyframeDesignerItem(effect, in: clip)
        effectDesignerItems(effect, in: clip)
        convertToPathItem(effect, in: clip)
        fitToFrameItem(effect, in: clip)
        Button("Reset") { editEffect(effect.id, in: clip) { $0.reset(in: timeline?.frameSize) } }
            .disabled(effect.controls.allSatisfy { $0.isNoOp && !$0.isAnimated } && effect.controls.count == effect.kind.controlKinds.count)
        let addable = effect.missingControlKinds.filter { effect.kind.panelLists($0) }
        if !addable.isEmpty {
            Menu("Add Control") {
                ForEach(addable) { kind in
                    Button(kind.name) { editEffect(effect.id, in: clip) { $0.addControl(kind) } }
                }
            }
        }
        ParameterRowMenuItems(timelineID: timelineID, clip: clip, effectID: effect.id)
    }

    // MARK: Effect headers

    /// What an effect's header row and its ⋯ menu show, so they are redrawn
    /// only when that changes (see `StackRow`).
    private struct EffectHeaderKey: Equatable {
        var timelineID: UUID
        var clip: TimelineClip
        var effect: Effect
        var note: EffectNote?
        var collapsed: Bool
        var dimmed: Bool
        var thumbnail: ObjectIdentifier?
        var isRenaming: Bool
        var showUpTo: EffectsPanelState.ShowUpTo?
        var canPaste: Bool
        var showsLanes: Bool
        var lane: LaneKey
        var frameSize: CGSize
    }

    // MARK: Clip rows

    /// What the rows of the clip's own (time, anchor, shutter, sound) show,
    /// so they are redrawn only when that changes (see `StackRow`): the
    /// clip, where its lane is, and the playhead only while the value the
    /// row shows is animated.
    private struct ClipRowsKey: Equatable {
        var timelineID: UUID
        var clip: TimelineClip
        var layerID: UUID
        var showsLanes: Bool
        var lane: LaneKey
        var frameSize: CGSize
        var playsVideo: Bool
        var playsAudio: Bool
        var speedBlocked: Bool
        var collapsedSections: Set<EffectsPanelState.ClipSection>
    }

    func clipRows<Content: View>(_ c: RowContext, @ViewBuilder content: @escaping () -> Content) -> some View {
        let key = ClipRowsKey(
            timelineID: timelineID, clip: c.clip, layerID: c.layer.id, showsLanes: showsKeyframeLanes,
            lane: LaneKey(c.geometry), frameSize: c.timeline.frameSize,
            playsVideo: project.playsVideo(c.clip), playsAudio: project.playsAudio(c.clip),
            speedBlocked: speedBlockedClipID == c.clip.id, collapsedSections: state.collapsedSections
        )
        return StackRow(key: key, content: content).equatable()
    }
}
