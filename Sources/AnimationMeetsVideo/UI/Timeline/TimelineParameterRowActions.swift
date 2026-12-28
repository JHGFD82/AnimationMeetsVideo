import CoreMedia
import SwiftUI

// A layer's parameter rows (docs/parameter-rows.md): what each row shows
// at the playhead, and what its value field, stopwatch, keyframe buttons,
// arrow and diamonds do, for `TimelineAreas` to lay out beside the volume
// rows.
extension TimelineView {
    /// The rows of `block` in the names column, at the parked playhead.
    func parameterHeaders(of block: LayerBlock) -> some View {
        let layer = block.layer
        return PlayheadReader(playhead: playhead) { parked in
            let time = timeline.snappedToFrame(parked)
            ParameterRowHeaders(
                groups: block.parameterGroups,
                isClosed: { parameterRows.isClosed($0, on: layer.id) },
                onToggle: { key, all in toggleParameterGroup(key, of: block, all: all) },
                state: { parameterRowState($0, on: layer, at: time) },
                onSetComponent: { row, index, value in
                    editParameterRow(row, on: layer, at: time) { control, source in control.setComponent(index, to: value, at: source) }
                },
                onToggleAnimated: { row in
                    let animated = parameterRowState(row, on: layer, at: time).isAnimated
                    editParameterRow(row, on: layer, at: time) { control, source in control.number.setAnimated(!animated, at: source) }
                },
                onToggleKeyframe: { row in
                    editParameterRow(row, on: layer, at: time) { control, source in control.number.toggleKeyframe(at: source) }
                },
                onRemove: { row in viewMemory?.parameterRows.change(timelineID) { $0.remove([row.key], from: row.clips) } },
                onSeek: scrubAction,
                time: time,
                onCopyKeyframes: { copyKeyframes(of: $0, on: layer, at: time) },
                onPasteKeyframes: { row in
                    let acting = project.parameterActingClips(row, on: layer, selected: selectedClipIDs, at: time)
                    pasteKeyframes(onto: acting.compactMap { parameterKey(row, ofClip: $0.id) }, at: time)
                },
                onDesign: { row in
                    guard let (clipID, target) = designed(row, on: layer, at: time) else { return }
                    graphs?.showDesigner(KeyframeDesignerKey(timelineID: timelineID, clipID: clipID), target: target)
                },
                opensOnDoubleClick: !timeline.isPattern
            )
        }
    }

    /// The rows of `block` under its clips.
    func parameterLanes(of block: LayerBlock, pixelsPerSecond: CGFloat, width: CGFloat) -> some View {
        let layer = block.layer
        let timelineID = timelineID
        return PlayheadReader(playhead: playhead) { parked in
            ParameterRowLanes(
                groups: block.parameterGroups,
                isClosed: { parameterRows.isClosed($0, on: layer.id) },
                lane: { [project] row in
                    ParameterLaneMarks(row.key, of: layer.clips.filter { row.clips.contains($0.id) }, frame: timeline.frameDuration) {
                        project.clipName($0.id, in: timelineID)
                    }
                },
                currentTime: timeline.snappedToFrame(parked),
                pixelsPerSecond: pixelsPerSecond,
                width: width,
                snap: { timeline.snappedToFrame($0) },
                onSeek: scrubAction,
                onEdit: { row, clipID, change in
                    // The host applies the change before `dispatch`
                    // returns, so the action needn't keep it.
                    withoutActuallyEscaping(change) { change in
                        host.dispatch(TimelineAction.editProject { project in
                            guard let clip = project.clipAndLayer(clipID, in: timelineID)?.clip, let parameter = clip.parameter(row.key) else { return }
                            let controlID = parameter.control.id
                            project.editEffect(parameter.effect.id, ofClip: clipID, in: timelineID) { effect in
                                if let c = effect.controlIndex(controlID) { change(&effect.controls[c].number) }
                            }
                        })
                    }
                },
                clipboard: (
                    copy: { row, clipID, source in
                        guard let key = parameterKey(row, ofClip: clipID) else { return }
                        KeyframeClipboard.copy([key: [source]], in: project)
                    },
                    paste: { row, clipID in
                        pasteKeyframes(onto: parameterKey(row, ofClip: clipID).map { [$0] } ?? [], at: timeline.snappedToFrame(parked))
                    }
                )
            )
        }
    }

    /// The control `row` is on one clip, as a graph names it.
    private func parameterKey(_ row: TimelineParameterRow, ofClip clipID: UUID) -> ParameterKey? {
        guard let parameter = project.clipAndLayer(clipID, in: timelineID)?.clip.parameter(row.key) else { return nil }
        return ParameterKey(timelineID: timelineID, parameter: .control(
            parameter.control.kind, clipID: clipID, effectID: parameter.effect.id, controlID: parameter.control.id
        ))
    }

    /// Copies `row`'s keyframes on the first clip it acts on that has some.
    private func copyKeyframes(of row: TimelineParameterRow, on layer: TimelineLayer, at time: CMTime) {
        let keys = project.parameterActingClips(row, on: layer, selected: selectedClipIDs, at: time)
            .compactMap { parameterKey(row, ofClip: $0.id) }
        for key in keys {
            let times = project.components(of: key)?.keyframes.map(\.time) ?? []
            if !times.isEmpty {
                KeyframeClipboard.copy([key: times], in: project)
                return
            }
        }
        KeyframeClipboard.copy([:], in: project)
    }

    /// Pastes the keyframes copied last onto `keys` at timeline `time`, as
    /// one edit.
    private func pasteKeyframes(onto keys: [ParameterKey], at time: CMTime) {
        guard !keys.isEmpty else { return }
        KeyframeClipboard.paste(onto: keys, in: project, at: time) { change in
            // As for `onEdit`, the action needn't keep the change.
            withoutActuallyEscaping(change) { host.dispatch(TimelineAction.editProject($0)) }
        }
    }

    /// Copying and pasting from the keyframes on a layer's volume row.
    func volumeClipboard(of layerID: UUID, at time: CMTime) -> KeyframeLaneClipboard {
        let key = ParameterKey(timelineID: timelineID, parameter: .layerVolume(layerID: layerID))
        return KeyframeLaneClipboard(
            copy: { KeyframeClipboard.copy([key: [$0.time]], in: project) },
            paste: { _ in pasteKeyframes(onto: [key], at: time) }
        )
    }

    /// The volume row's menu in the names column.
    @ViewBuilder
    func volumeRowMenu(of layer: TimelineLayer) -> some View {
        let key = ParameterKey(timelineID: timelineID, parameter: .layerVolume(layerID: layer.id))
        Button("Copy Keyframes") { KeyframeClipboard.copy([key: layer.volume.keyframes.map(\.time)], in: project) }
            .disabled(!layer.volume.isAnimated)
        KeyframeClipboardMenuItems(count: 0, onCopy: {}, onPaste: {
            pasteKeyframes(onto: [key], at: playheadTime)
        })
    }

    /// What `row` shows at timeline `time`: the value of the clips it acts
    /// on, whether they are keyframed, and every keyframe on the row.
    func parameterRowState(_ row: TimelineParameterRow, on layer: TimelineLayer, at time: CMTime) -> ParameterRowState {
        let acting = project.parameterActingClips(row, on: layer, selected: selectedClipIDs, at: time)
        let clips = layer.clips.filter { row.clips.contains($0.id) }
        let kind = clips.lazy.compactMap { $0.parameter(row.key)?.control.kind }.first
        return ParameterRowState(
            values: acting.isEmpty ? nil : project.parameterValue(row.key, of: acting, at: time, frame: project.timeline(id: timelineID)?.frameDuration ?? .zero),
            actingClipCount: acting.count,
            canDesign: designed(row, on: layer, at: time) != nil,
            isAnimated: acting.contains { $0.parameter(row.key)?.control.isAnimated == true },
            keyframeTimes: ParameterLaneMarks(row.key, of: clips, frame: project.timeline(id: timelineID)?.frameDuration ?? .zero) { _ in "" }.marks.map(\.time),
            unit: kind?.unit ?? "",
            dragStep: kind?.dragStep ?? 1,
            range: kind?.range,
            componentNames: kind?.componentNames ?? []
        )
    }

    /// What the Keyframe Designer opens on for `row`: its control on the
    /// first clip it acts on at `time`, or with none there, the first clip
    /// that has it. Nil for one no method can drive.
    func designed(_ row: TimelineParameterRow, on layer: TimelineLayer, at time: CMTime) -> (clipID: UUID, target: KeyframingTarget)? {
        let acting = project.parameterActingClips(row, on: layer, selected: selectedClipIDs, at: time).first
        guard let clip = acting ?? layer.clips.first(where: { row.clips.contains($0.id) }), project.hasEffectStack(clip),
              let parameter = clip.parameter(row.key), parameter.control.isDrivable
        else { return nil }
        return (clip.id, .control(effectID: parameter.effect.id, controlID: parameter.control.id))
    }

    /// Changes `row`'s control on each clip it acts on at `time`, at the
    /// playhead's time in each, as one edit; a driven control refuses it,
    /// as every hand edit of one is refused.
    func editParameterRow(
        _ row: TimelineParameterRow, on layer: TimelineLayer, at time: CMTime, _ change: @escaping (inout EffectControl, CMTime) -> Void
    ) {
        let clips = project.parameterActingClips(row, on: layer, selected: selectedClipIDs, at: time).map(\.id)
        guard !clips.isEmpty else { return }
        let timelineID = timelineID
        host.dispatch(TimelineAction.editProject { $0.editParameter(row.key, of: clips, in: timelineID, change, at: time) })
    }

    /// Opens or closes an effect's rows on a layer; with `all`, every one
    /// of its effects as this one goes.
    func toggleParameterGroup(_ effectKey: String, of block: LayerBlock, all: Bool) {
        let layerID = block.layer.id
        let closes = !parameterRows.isClosed(effectKey, on: layerID)
        let keys = all ? block.parameterGroups.map(\.effectKey) : [effectKey]
        viewMemory?.parameterRows.change(timelineID) { rows in
            for key in keys { rows.setClosed(closes, key, on: layerID) }
        }
    }
}
