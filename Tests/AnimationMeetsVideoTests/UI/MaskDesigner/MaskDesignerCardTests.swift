import Foundation
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// The Mask Designer's card: which mask it opens on, its ways out, and
/// that what the viewer shows for it never reaches the project
/// (docs/mask-designer.md, "The designer").
@MainActor
struct MaskDesignerCardTests {
    @MainActor private final class Fixture {
        let hud = KeyframeGraphHUDs()
        var project: EditingProject
        let history: ProjectHistory
        let undo = UndoManager()
        let key: KeyframeDesignerKey

        init() throws {
            var project = EditingProject.empty
            let timelineID = project.rootTimelineID
            let added = project.addShapeLayer(.rectangle, to: timelineID)
            let shape = try #require(added)
            project.addEffect(.transform, toClip: shape.clipID, in: timelineID)
            key = KeyframeDesignerKey(timelineID: timelineID, clipID: shape.clipID)
            self.project = project
            history = ProjectHistory(project: project)
            undo.groupsByEvent = false
            history.undoManager = undo
            history.current = { [unowned self] in self.project }
            history.restore = { [unowned self] in
                self.project = $0
                self.hud.update(project: $0)
            }
            hud.history = history
            hud.update(project: project)
            hud.onEdit = { [unowned self] change in
                change(&self.project)
                self.hud.update(project: self.project)
                self.history.projectDidChange(self.project)
            }
        }

        var clip: TimelineClip? { project.clipAndLayer(key.clipID, in: key.timelineID)?.clip }
        var masks: [Effect] { clip?.effects.filter { $0.kind == .combinedMask } ?? [] }

        func open(_ mask: UUID? = nil) -> Bool {
            hud.showMaskDesigner(key, mask: mask) { _, _ in EmptyView() }
        }

        func addPart() {
            guard let mask = hud.maskDesign?.maskID else { return }
            let key = key
            hud.onEdit { $0.addMaskPart(.pathMask, to: mask, ofClip: key.clipID, in: key.timelineID) }
        }

        func press(_ action: () -> Void) {
            undo.beginUndoGrouping()
            action()
            undo.endUndoGrouping()
        }
    }

    @Test func openingMakesAMaskWhichIsNotAStepAndDoneRecordsOne() throws {
        let f = try Fixture()
        let before = f.project
        #expect(f.open())
        #expect(f.masks.count == 1)
        let session = try #require(f.hud.designerSession)
        #expect(!session.canUndo)
        #expect(!f.hud.isDesignerChanged)
        let empty = f.project

        f.addPart()
        #expect(session.canUndo)
        session.undo()
        #expect(f.project == empty)
        #expect(!session.canUndo)
        session.redo()

        f.press { f.hud.closeDesigner() }
        #expect(f.hud.maskDesign == nil)
        #expect(f.undo.undoActionName == "Mask Designer")
        f.undo.undo()
        #expect(f.project == before)
        #expect(!f.undo.canUndo)
    }

    /// Done or Cancel with nothing done leaves no empty mask behind.
    @Test func aMaskLeftUntouchedIsNotKept() throws {
        for cancels in [false, true] {
            let f = try Fixture()
            let before = f.project
            #expect(f.open())
            f.press { if cancels { f.hud.cancelDesigner() } else { f.hud.closeDesigner() } }
            #expect(f.hud.designerCard == nil)
            #expect(f.project == before)
            #expect(!f.history.isInSession)
        }
    }

    @Test func cancellingChangesPutsTheClipBack() throws {
        let f = try Fixture()
        let before = f.project
        #expect(f.open())
        f.addPart()
        #expect(f.hud.isDesignerChanged)
        f.hud.discardDesignerChanges()
        #expect(f.project == before)
        #expect(!f.undo.canUndo)
    }

    @Test func itOpensOnTheMaskTheClipHas() throws {
        let f = try Fixture()
        let made = f.project.addEffect(.combinedMask, toClip: f.key.clipID, in: f.key.timelineID)
        f.hud.update(project: f.project)
        #expect(f.open())
        #expect(f.hud.maskDesign?.maskID == made)
        #expect(f.masks.count == 1)
        f.press { f.hud.closeDesigner() }
    }

    @Test func whatTheViewerShowsIsNotTheProjects() throws {
        let f = try Fixture()
        #expect(f.open())
        f.addPart()
        let design = try #require(f.hud.maskDesign)
        let id = f.key.timelineID
        let part = f.clip?.effects.maskParts(of: design.maskID).first?.id
        #expect(design.showing(picked: part, in: f.project, timelineID: id) == nil)
        design.isSolo = true
        // Solo is of a part: nothing with the mask itself picked.
        #expect(design.showing(picked: design.maskID, in: f.project, timelineID: id) == nil)
        design.view = .matte
        let kept = f.project
        let showing = try #require(design.showing(picked: part, in: f.project, timelineID: id))
        #expect(showing.solo == part)
        #expect(showing.applied(to: f.project, in: id) != f.project)
        #expect(f.project == kept)
        f.press { f.hud.closeDesigner() }
    }
}
