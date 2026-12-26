import Foundation
import Observation

/// The Mask Designer's mask while it is open, and how the viewer shows it:
/// settings of the picture alone, never of the project
/// (`EditingProject.viewingMask`).
@MainActor @Observable
final class MaskDesign {
    let clipID: UUID
    let maskID: UUID
    var view = SubjectMaskView.result
    /// Only the part picked shows, with what is in it.
    var isSolo = false
    /// The shot's drawings, for the strip of them.
    let drawings = MaskDrawings()

    init(clipID: UUID, maskID: UUID) {
        self.clipID = clipID
        self.maskID = maskID
    }

    /// What the viewer is asked for, which it draws again when this changes.
    struct Showing: Equatable {
        var clipID: UUID
        var maskID: UUID
        var view: SubjectMaskView
        var solo: UUID?

        func applied(to project: EditingProject, in timelineID: UUID) -> EditingProject {
            project.viewingMask(maskID, as: view, solo: solo, ofClip: clipID, in: timelineID)
        }
    }

    /// Nil while it shows the project as it is.
    func showing(picked: UUID?, in project: EditingProject, timelineID: UUID) -> Showing? {
        let part = picked.flatMap { project.clipAndLayer(clipID, in: timelineID)?.clip.effect(id: $0) }
        let solo = isSolo && part?.part?.mask == maskID ? part?.id : nil
        guard view != .result || solo != nil else { return nil }
        return Showing(clipID: clipID, maskID: maskID, view: view, solo: solo)
    }
}
