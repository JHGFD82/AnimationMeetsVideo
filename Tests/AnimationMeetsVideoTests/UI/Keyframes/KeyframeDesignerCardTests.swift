import Testing
@testable import AnimationMeetsVideo

/// The Keyframe Designer's ways out, as the other designers': Done keeps
/// its changes, already in the project; Cancel puts the clip back as it
/// was when it opened, and closes at once when nothing changed. Every
/// designer asks the same question before discarding.
@MainActor
struct KeyframeDesignerCardTests {
    @MainActor private struct Fixture {
        let hud = KeyframeGraphHUDs()
        var project: EditingProject
        let key: KeyframeDesignerKey
        let target: KeyframingTarget

        init() throws {
            var project = EditingProject.empty
            let timelineID = project.rootTimelineID
            let added = project.addShapeLayer(.rectangle, to: timelineID)
            let shape = try #require(added)
            let effect = project.addEffect(.transform, toClip: shape.clipID, in: timelineID)
            let effectID = try #require(effect)
            let clip = try #require(project.clipAndLayer(shape.clipID, in: timelineID)?.clip)
            let control = try #require(clip.effect(id: effectID)?.control(.position))
            key = KeyframeDesignerKey(timelineID: timelineID, clipID: shape.clipID)
            target = .control(effectID: effectID, controlID: control.id)
            self.project = project
        }
    }

    /// Opens the designer, with edits going to `box`'s project.
    private func open(_ f: Fixture) -> Box {
        let box = Box(project: f.project)
        f.hud.update(project: box.project)
        f.hud.onEdit = { [weak hud = f.hud] change in
            change(&box.project)
            hud?.update(project: box.project)
        }
        f.hud.showDesigner(f.key, target: f.target)
        return box
    }

    private final class Box {
        var project: EditingProject
        init(project: EditingProject) { self.project = project }
    }

    @Test func cancelPutsTheClipBackAsItOpened() throws {
        let f = try Fixture()
        let box = open(f)
        let opened = box.project
        f.hud.onEdit { $0.setKeyframing(.wiggler, driving: f.target, onClip: f.key.clipID, in: f.key.timelineID) }
        #expect(f.hud.isDesignerChanged)
        #expect(box.project != opened)

        f.hud.discardDesignerChanges()
        #expect(f.hud.designerCard == nil)
        #expect(box.project == opened)
    }

    @Test func doneKeepsTheChanges() throws {
        let f = try Fixture()
        let box = open(f)
        f.hud.onEdit { $0.setKeyframing(.wiggler, driving: f.target, onClip: f.key.clipID, in: f.key.timelineID) }
        let changed = box.project

        f.hud.closeDesigner()
        #expect(f.hud.designerCard == nil)
        #expect(box.project == changed)
    }

    @Test func cancelWithNothingChangedClosesWithoutAsking() throws {
        let f = try Fixture()
        _ = open(f)
        #expect(!f.hud.isDesignerChanged)
        f.hud.cancelDesigner()
        #expect(f.hud.designerCard == nil)
    }

    @Test func everyDesignerAsksTheSameQuestion() {
        for name in ["Beat Match", "Motion Designer", Design.ToolTone.keyframeDesigner.name] {
            let question = DraftCard.discardQuestion(name: name)
            #expect(question.message == "Discard your changes in \(name)?")
            #expect(question.detail == "Everything \(name) changed goes back to how it was before it opened.")
        }
    }
}
