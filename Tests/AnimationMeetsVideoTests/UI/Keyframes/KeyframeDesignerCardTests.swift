import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The Keyframe Designer's ways out and its undo, as the motion
/// designer's: while it is open its changes reach the project but the
/// editor's history holds them back, and they are steps of its own; Done
/// records them as one step, and Cancel puts the clip back and leaves
/// none. Every designer asks the same question before discarding.
@MainActor
struct KeyframeDesignerCardTests {
    /// A shape with a Transform, its Position the control driven, in a
    /// project whose edits are recorded as the editor records them.
    @MainActor private final class Fixture {
        let hud = KeyframeGraphHUDs()
        var project: EditingProject
        let history: ProjectHistory
        let undo = UndoManager()
        let key: KeyframeDesignerKey
        let target: KeyframingTarget
        let otherClipID: UUID

        init() throws {
            var project = EditingProject.empty
            let timelineID = project.rootTimelineID
            let added = project.addShapeLayer(.rectangle, to: timelineID)
            let shape = try #require(added)
            let other = project.addShapeLayer(.ellipse, to: timelineID)
            otherClipID = try #require(other).clipID
            let effect = project.addEffect(.transform, toClip: shape.clipID, in: timelineID)
            let effectID = try #require(effect)
            let clip = try #require(project.clipAndLayer(shape.clipID, in: timelineID)?.clip)
            let control = try #require(clip.effect(id: effectID)?.control(.position))
            key = KeyframeDesignerKey(timelineID: timelineID, clipID: shape.clipID)
            target = .control(effectID: effectID, controlID: control.id)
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

        /// An edit, as the editor makes one. While the designer is open
        /// the history records none: one recorded here, with no undo group
        /// open, throws.
        func edit(_ change: @escaping (inout EditingProject) -> Void) {
            hud.onEdit(change)
        }

        func pickWiggler() {
            let target = target, key = key
            edit { $0.setKeyframing(.wiggler, driving: target, onClip: key.clipID, in: key.timelineID) }
        }

        func pickOscillator() {
            let target = target, key = key
            edit { $0.setKeyframing(.oscillator, driving: target, onClip: key.clipID, in: key.timelineID) }
        }

        func undoEditor() {
            undo.undo()
        }

        /// A press of Done, in an undo group as the editor's events are,
        /// for the step it records.
        func press(_ action: () -> Void) {
            undo.beginUndoGrouping()
            action()
            undo.endUndoGrouping()
        }
    }

    @Test func itsChangesAreStepsOfItsOwnAndDoneMakesThemOne() throws {
        let f = try Fixture()
        let opened = f.project
        f.hud.showDesigner(f.key, target: f.target)
        let session = try #require(f.hud.designerSession)

        f.pickWiggler()
        let wiggled = f.project
        f.pickOscillator()
        #expect(!f.undo.canUndo)
        #expect(session.canUndo)

        session.undo()
        #expect(f.project == wiggled)
        session.undo()
        #expect(f.project == opened)
        #expect(!session.canUndo)
        session.redo()
        session.redo()
        let designed = f.project
        #expect(designed != wiggled)

        f.press { f.hud.closeDesigner() }
        #expect(f.project == designed)
        #expect(f.undo.canUndo)
        #expect(f.undo.undoActionName == Design.ToolTone.keyframeDesigner.name)
        f.undoEditor()
        #expect(f.project == opened)
        #expect(!f.undo.canUndo)
    }

    /// The editor's undo, reached while the designer holds its changes
    /// back, took away the effect being designed. It waits instead.
    @Test func theEditorsUndoWaitsWhileTheDesignerIsOpen() async throws {
        let f = try Fixture()
        let clipID = f.key.clipID, timelineID = f.key.timelineID
        f.press { f.edit { $0.editClip(clipID, in: timelineID) { $0.volume = AnimatedValue(-6.0) } } }
        let opened = f.project
        f.hud.showDesigner(f.key, target: f.target)
        f.pickWiggler()
        let designed = f.project

        f.undoEditor()
        #expect(f.project == designed)
        // The step goes back once the undo has ended.
        f.undo.groupsByEvent = true
        try await waitUntil("the step to go back") { f.undo.canUndo }
        f.hud.designerSession?.undo()
        #expect(f.project == opened)
    }

    @Test func cancelPutsTheClipBackAndLeavesNoStep() throws {
        let f = try Fixture()
        let opened = f.project
        f.hud.showDesigner(f.key, target: f.target)
        f.pickWiggler()
        #expect(f.hud.isDesignerChanged)

        f.hud.discardDesignerChanges()
        #expect(f.hud.designerCard == nil)
        #expect(f.project == opened)
        #expect(!f.undo.canUndo)
        #expect(!f.history.isInSession)
    }

    /// An edit made elsewhere meanwhile is kept, whether the designer's
    /// changes are kept or cancelled, and Done records it as a step of its
    /// own under them, as the motion designer does, though both land in
    /// Done's event: undoing the designer's keeps it (F144).
    @Test func anEditElsewhereIsKeptWhetherDoneOrCancelled() throws {
        for cancels in [false, true] {
            let f = try Fixture()
            let opened = f.project
            f.hud.showDesigner(f.key, target: f.target)
            f.pickWiggler()
            let other = f.otherClipID, timelineID = f.key.timelineID
            f.edit { $0.editClip(other, in: timelineID) { $0.volume = AnimatedValue(-6.0) } }
            let elsewhere = f.project.clipAndLayer(other, in: timelineID)?.clip
            let designed = f.project.clipAndLayer(f.key.clipID, in: timelineID)?.clip

            f.press { _ = cancels ? f.hud.discardDesignerChanges() : f.hud.closeDesigner() }
            #expect(f.project.clipAndLayer(other, in: timelineID)?.clip == elsewhere)
            #expect(f.hud.isDesignerChanged == false)
            if !cancels {
                #expect(f.undo.undoActionName == Design.ToolTone.keyframeDesigner.name)
                #expect(f.project.clipAndLayer(f.key.clipID, in: timelineID)?.clip == designed)
                f.undoEditor()
                #expect(f.project.clipAndLayer(other, in: timelineID)?.clip == elsewhere)
                #expect(f.project.clipAndLayer(f.key.clipID, in: timelineID)?.clip == opened.clipAndLayer(f.key.clipID, in: timelineID)?.clip)
            }
            #expect(f.undo.canUndo)
            f.undoEditor()
            #expect(f.project == opened)
            #expect(!f.undo.canUndo)
        }
    }

    @Test func cancelWithNothingChangedClosesWithoutAsking() throws {
        let f = try Fixture()
        f.hud.showDesigner(f.key, target: f.target)
        #expect(!f.hud.isDesignerChanged)
        f.hud.cancelDesigner()
        #expect(f.hud.designerCard == nil)
        #expect(!f.undo.canUndo)
    }

    /// The same edit to the same things soon after the last is one step,
    /// as in the editor.
    @Test func quickRepeatsOfOneEditAreOneStep() throws {
        var project = EditingProject.empty
        let added = project.addShapeLayer(.rectangle, to: project.rootTimelineID)
        let clipID = try #require(added).clipID
        let session = KeyframeDesignSession(
            key: KeyframeDesignerKey(timelineID: project.rootTimelineID, clipID: clipID),
            opened: try #require(project.clipAndLayer(clipID, in: project.rootTimelineID).map { KeyframeDesignSession.Parts(of: $0.clip) }),
            write: { _ in }
        )
        let step = ProjectChange.Step(name: "Change Volume", identity: 7)
        let start = Date()
        for (index, level) in [0.1, 0.2, 0.3].enumerated() {
            project.editClip(clipID, in: project.rootTimelineID) { $0.volume = AnimatedValue(level) }
            session.record(project, step: step, now: start.addingTimeInterval(Double(index) * 0.1))
        }
        #expect(session.canUndo)
        session.undoManager.undo()
        #expect(!session.canUndo)
    }

    @Test func everyDesignerAsksTheSameQuestion() {
        for name in ["Beat Match", "Motion Designer", Design.ToolTone.keyframeDesigner.name] {
            let question = DraftCard.discardQuestion(name: name)
            #expect(question.message == "Discard your changes in \(name)?")
            #expect(question.detail == "Everything \(name) changed goes back to how it was before it opened.")
        }
    }
}
