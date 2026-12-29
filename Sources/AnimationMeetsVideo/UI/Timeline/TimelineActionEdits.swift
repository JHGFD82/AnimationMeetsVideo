import CoreMedia
import Foundation

/// What a timeline's action does to the project.
struct TimelineEdit {
    /// Whether it may place clips: what it places is then attached to the
    /// music in the same write (`EditingProject.reattachedToMusic`).
    var placesClips = false
    let apply: (inout EditingProject) -> Void
}

// What an action does to the project and to the selection, for the
// timeline's owner to carry out. What it asks of the viewer and the panels
// is the owner's own (`TimelineEditorSurface.handle`).
extension TimelineAction {
    /// The edit it makes to the project, on the timeline it came from; nil
    /// for one that makes none. `sceneTracks` are the scene scores its
    /// edges stop at.
    func edit(in timelineID: UUID, sceneTracks: [UUID: ChangeScoreTrack]) -> TimelineEdit? {
        switch self {
        case .renameLayer(let layerID, let name):
            TimelineEdit { $0.renameLayer(layerID, in: timelineID, to: name) }
        case .moveLayer(let layerID, let offset):
            TimelineEdit { $0.moveLayer(layerID, in: timelineID, by: offset) }
        case .moveLayerTo(let layerID, let position):
            TimelineEdit { $0.moveLayer(layerID, in: timelineID, toPositionInKind: position) }
        case .moveClip(let layerID, let clipID, let targetLayerID, let newStart):
            TimelineEdit(placesClips: true) { $0.moveClip(clipID, in: timelineID, layer: layerID, onto: targetLayerID, to: newStart) }
        case .moveClipToNewLayer(let layerID, let clipID, let place, let start):
            TimelineEdit(placesClips: true) {
                _ = $0.moveClipToNewLayer(clipID, in: timelineID, layer: layerID, kind: place.kind, end: place.end, at: start)
            }
        case .applyJointEdit(let layerID, let clipID, let edit):
            TimelineEdit { $0.applyJointEdit(edit, at: clipID, in: timelineID, layer: layerID, sceneTracks: sceneTracks) }
        case .trimClipStart(let layerID, let clipID, let newTrimStart):
            TimelineEdit(placesClips: true) { $0.trimClipStart(clipID, in: timelineID, layer: layerID, to: newTrimStart, sceneTracks: sceneTracks) }
        case .trimClipEnd(let layerID, let clipID, let newTrimEnd):
            TimelineEdit(placesClips: true) { $0.trimClipEnd(clipID, in: timelineID, layer: layerID, to: newTrimEnd, sceneTracks: sceneTracks) }
        case .retimeClip(let layerID, let clipID, let edge, let time):
            TimelineEdit(placesClips: true) { $0.retimeClip(clipID, in: timelineID, layer: layerID, edge: edge, to: time) }
        case .loopClip(let layerID, let clipID, let edge, let time):
            TimelineEdit(placesClips: true) { $0.loopClip(clipID, in: timelineID, layer: layerID, edge: edge, to: time) }
        case .setIteration(let layerID, let clipID, let length):
            TimelineEdit(placesClips: true) {
                $0.setIteration(of: clipID, in: timelineID, layer: layerID, lasting: length, sceneTracks: sceneTracks)
            }
        case .editVolume(let layerID, let change):
            TimelineEdit { $0.editVolume(of: layerID, in: timelineID, change) }
        case .setTransition(let layerID, let clipID, let kind, let edge):
            TimelineEdit { $0.setTransition(kind, at: edge, of: clipID, in: timelineID, layer: layerID, sceneTracks: sceneTracks) }
        case .removeTransition(let layerID, let clipID, let edge):
            TimelineEdit { $0.removeTransition(at: edge, of: clipID, in: timelineID, layer: layerID) }
        case .setTransitionCurve(let layerID, let clipID, let edge, let curve):
            TimelineEdit { $0.setTransitionCurve(curve, at: edge, of: clipID, in: timelineID, layer: layerID) }
        case .setTransitionDuration(let layerID, let clipID, let edge, let duration):
            TimelineEdit { $0.setTransitionDuration(duration, at: edge, of: clipID, in: timelineID, layer: layerID, sceneTracks: sceneTracks) }
        case .detachAudio(let layerID, let clipIDs):
            TimelineEdit { $0.detachAudio(of: clipIDs, in: timelineID, layer: layerID) }
        case .deleteClip(let layerID, let clipID):
            TimelineEdit { $0.deleteClip(clipID, in: timelineID, layer: layerID) }
        case .deleteLayer(let layerID):
            TimelineEdit { $0.deleteLayer(layerID, in: timelineID) }
        case .bladeClip(let layerID, let clipID, let time):
            TimelineEdit { $0.split(clipID, in: timelineID, layer: layerID, atTimelineTime: time) }
        case .slipClip(let layerID, let clipID, let delta):
            TimelineEdit(placesClips: true) { $0.slipClip(clipID, in: timelineID, layer: layerID, by: delta, sceneTracks: sceneTracks) }
        case .trimEdit(let layerID, let clipID, let edit, let delta):
            TimelineEdit(placesClips: true) { $0.applyTrimEdit(edit, of: clipID, in: timelineID, layer: layerID, by: delta, sceneTracks: sceneTracks) }
        case .editProject(let change):
            TimelineEdit(placesClips: true, apply: change)
        case .scrub, .selectClip, .selectTransition, .selectLayer, .openTimeline, .trimPreview, .cutPreview, .setShowsEffects:
            nil
        }
    }

    /// What is selected after it, `selection` having been, with the project
    /// as its edit left it: as it was, if the edit was refused.
    func selection(
        after selection: TimelineSelection?, on timelineID: UUID, in project: @autoclosure () -> EditingProject
    ) -> TimelineSelection? {
        switch self {
        case .selectClip(let layerID, let clip):
            return TimelineSelection(timelineID: timelineID, layerID: layerID, timelineClipID: clip.id)
        case .selectTransition(let layerID, let clip, let edge):
            return TimelineSelection(timelineID: timelineID, layerID: layerID, timelineClipID: clip.id, transitionEdge: edge)
        case .selectLayer, .deleteClip:
            return nil
        case .deleteLayer(let layerID):
            return selection?.layerID == layerID ? nil : selection
        case .moveClip(_, let clipID, _, _), .moveClipToNewLayer(_, let clipID, _, _):
            // The selected clip is followed to the layer it is on now.
            guard var followed = selection, followed.timelineClipID == clipID,
                  let layer = project().clipAndLayer(clipID, in: timelineID)?.layer
            else { return selection }
            followed.layerID = layer.id
            return followed
        default:
            return selection
        }
    }
}
