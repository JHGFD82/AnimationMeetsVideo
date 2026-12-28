import CoreMedia
import SwiftUI
@testable import AnimationMeetsVideo

/// A row of three clips that meet, two seconds each at 100 points a second,
/// each playing the middle of a ten-second video, and what is
/// asked of it with the Trim tool out.
@MainActor
final class TrimRowFixture {
    var project = EditingProject.empty
    let layerID: UUID
    let a: UUID, b: UUID, c: UUID
    private(set) var edits: [(clipID: UUID, edit: TrimEdit, by: CMTime)] = []
    private(set) var slips: [CMTime] = []
    private(set) var picked: [TrimEdit] = []
    private(set) var selected: [UUID] = []
    /// Whether edits are taken; refused, the clips go back.
    var isAllowed = true

    init() {
        func frames(_ count: Int64) -> CMTime { CMTime(value: count, timescale: 24) }
        let media = MediaClip(
            name: "Take", kind: .video, url: nil, duration: frames(240), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        layerID = project.importClip(media, intoTimeline: project.rootTimelineID)!.layerID
        let source = ClipSource.media(project.clips[0].id)
        let clips = [0, 48, 96].map { TimelineClip(source: source, startOffset: frames($0), trimStart: frames(96), trimEnd: frames(144)) }
        (a, b, c) = (clips[0].id, clips[1].id, clips[2].id)
        project.timelines[0].layers[0].clips = clips
    }

    func view(editPoint: EditPoint? = nil) -> LayerClipRow {
        let layer = project.timelines[0].layers[0]
        return LayerClipRow(
            layer: layer, name: "Video", frameRate: 24, project: project, structure: project, timelineID: project.rootTimelineID,
            selection: nil, groupSelected: [], onToggleGroup: { _ in }, onSelectRange: { _ in },
            resolveGroupMove: { delta, _ in GroupMovePreview(delta: delta) }, onGroupMovePreview: { _ in },
            onMoveGroup: { _, _ in true }, onMoveLayers: { _, _ in }, onOpenTimeline: { _, _ in },
            pixelsPerSecond: 100, width: 600, height: 40, showsChannels: false, visibleX: 0...600,
            onSelectClip: { [self] in selected.append($0.id) },
            resolveMove: { _, _, start in ClipMovePreview(start: start, layerID: nil, offsetY: 0) },
            onMoveClip: { _, _, _ in true },
            onMoveClipToNewLayer: { _, _, _ in false }, onDraggingClip: { _ in }, pushed: [:], onMovePreview: { _ in },
            onDropScenes: { _, _ in false }, onEditJoint: { _ in },
            onTrimClipStart: { _, _ in true }, onTrimClipEnd: { _, _ in true },
            onRetimeClip: { _, _, _ in true }, onLoopClip: { _, _, _ in true }, onSetIteration: { _, _ in true }, sceneTracks: { [:] },
            onSetTransition: { _, _, _ in }, onRemoveTransition: { _, _ in },
            onSelectTransition: { _, _ in }, onSetTransitionCurve: { _, _, _ in }, onDetachAudio: { _ in }, tool: .trim, snap: { $0 },
            onBlade: { _, _ in },
            onSlip: { [self] _, delta in
                slips.append(delta)
                return isAllowed
            },
            onTrimEdit: { [self] clipID, edit, delta in
                edits.append((clipID, edit, delta))
                return isAllowed
            },
            onPickEditPoint: { [self] _, edit in picked.append(edit) },
            editPoint: editPoint,
            liveSnap: LiveSnapTargets(), snapTolerance: .zero,
            onSnapIndicator: { _ in }, onTrimPreview: { _, _ in }, onApplyJointEdit: { _, _ in }, onSetTransitionDuration: { _, _, _ in },
            onAddEffect: { _, _ in }, onApplyPreset: { _, _ in }, onPasteEffects: { _ in }, onClipboard: { _, _ in },
            onCopyClip: { _, _, _, _ in }, onDropFiles: { _, _ in }, onDropGenerator: { _, _ in }, onSetPassThrough: { _, _ in },
            showsVolumeLines: false, onEditTime: { _, _ in }, onEditClip: { _, _ in }, onSetReach: { _, _ in },
            onAttachToMusic: { _, _ in }, onMotionDesign: { _ in }, onMaskDesign: { _ in }, onConformTimeline: { _ in }
        )
    }
}
