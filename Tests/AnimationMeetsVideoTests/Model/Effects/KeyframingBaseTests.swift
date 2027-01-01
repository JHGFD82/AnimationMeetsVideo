import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

private func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 24_000) }

/// Editing what a Keyframe Designer method starts from, in its graph and by
/// dragging in the viewer (docs/keyframing-effects.md, "Base and Result").
@Suite struct KeyframingBaseTests {
    private func key(_ f: KeyframingFixture, _ kind: ControlKind, isBase: Bool = true) -> ParameterKey {
        ParameterKey(
            timelineID: f.timelineID, parameter: .control(kind, clipID: f.clipID, effectID: f.transformID, controlID: f.control(kind).id), isBase: isBase
        )
    }

    /// Drags a Transform control by `move` at `time`, as the viewer would:
    /// writing the clip with the control where it was dragged.
    private func drag(_ f: inout KeyframingFixture, _ kind: ControlKind, by move: Double, at time: Double) {
        let start = f.clip
        var edited = start
        let e = edited.effects.index(of: f.transformID)!, c = edited.effects[e].controls.firstIndex { $0.kind == kind }!
        edited.effects[e].controls[c].setComponent(0, to: f.value(kind, at: time) + move, at: seconds(time))
        let context = HandleContext(
            clip: start, sourceTime: seconds(time), frameSize: CGSize(width: 1920, height: 1080), pictureRect: CGRect(x: 0, y: 0, width: 1920, height: 1080)
        )
        f.project.editHandledClip(context, to: edited, in: f.timelineID) { $0 = edited }
    }

    @Test func editingTheBaseKeepsTheWigglersSettingsAndMovesItsResult() throws {
        var f = KeyframingFixture()
        let id = f.add(.wiggler)
        f.point(id, at: .position)
        let before = f.project, controls = f.effect(id).controls
        let was = [0.25, 1, 2.5].map { f.value(.position, at: $0) }
        f.project.editComponents(of: key(f, .position)) { $0.value.values[0] += 300 }
        for (time, old) in zip([0.25, 1, 2.5], was) { #expect(abs(f.value(.position, at: time) - old - 300) < 0.5) }
        #expect(f.effect(id).controls == controls)
        #expect(f.project.components(of: key(f, .position))?.value.values[0] == 300)
        // Not an edit by hand of what it made, which is refused.
        #expect(f.project.drivenKeyframesEdit(since: before) == nil)
        #expect(f.project.keyframingFreshness(of: f.effect(id), in: f.clip, of: f.project.timeline(id: f.timelineID)!) == .current)
        // None leaves the control as the base now has it.
        f.project.setKeyframing(nil, driving: f.target(.position), onClip: f.clipID, in: f.timelineID)
        #expect(f.control(.position).number.value.values[0] == 300 && !f.control(.position).isAnimated)
    }

    @Test func aDragMovesAStillBaseWhole() {
        var f = KeyframingFixture()
        let id = f.add(.oscillator)
        f.point(id, at: .position)
        let was = [0.25, 1.6, 3].map { f.value(.position, at: $0) }, before = f.project
        drag(&f, .position, by: 120, at: 1.6)
        for (time, old) in zip([0.25, 1.6, 3], was) { #expect(abs(f.value(.position, at: time) - old - 120) < 0.5) }
        #expect(f.effect(id).keyframing?.base?.isAnimated == false)
        #expect(f.project.drivenKeyframesEdit(since: before) == nil)
    }

    /// Letting go writes the drag's last step over the clip as its steps
    /// left it, which mustn't pass for keyframes changed by hand.
    @Test func lettingGoOfADragWritesItAgain() {
        var f = KeyframingFixture()
        let id = f.add(.oscillator)
        f.point(id, at: .position)
        let start = f.clip, was = f.value(.position, at: 1)
        var edited = start
        let e = edited.effects.index(of: f.transformID)!, c = edited.effects[e].controls.firstIndex { $0.kind == .position }!
        edited.effects[e].controls[c].setComponent(0, to: was + 90, at: seconds(1))
        let context = HandleContext(clip: start, sourceTime: seconds(1), frameSize: CGSize(width: 1920, height: 1080), pictureRect: .zero)
        f.project.editHandledClip(context, to: edited, in: f.timelineID) { $0 = edited }
        let stepped = f.clip
        #expect(abs(f.value(.position, at: 1) - was - 90) < 0.5)
        f.project.editHandledClip(context, to: edited, in: f.timelineID) { $0 = $0.applyingDrag(from: start, to: edited) }
        #expect(f.clip == stepped)
    }

    @Test func aDragOfAMovingBaseSetsOneKeyframeThere() {
        var f = KeyframingFixture()
        f.keyframe(.position, [(0, 0), (4, 100)])
        let id = f.add(.oscillator)
        f.point(id, at: .position, component: 0)
        let was = f.value(.position, at: 2)
        drag(&f, .position, by: 80, at: 2)
        #expect(f.effect(id).keyframing?.base?.keyframes.map(\.time) == [.zero, seconds(2), seconds(4)])
        #expect(abs(f.value(.position, at: 2) - was - 80) < 1.5)
    }

    /// What is scaled lands where it was dragged, whatever it is scaled by.
    @Test func aDragUnderMultiplyLandsWhereItWasDragged() {
        var f = KeyframingFixture()
        let id = f.add(.oscillator)
        f.point(id, at: .scale, combine: .multiply)
        f.set(id, .amplitude, to: 50)
        let was = f.value(.scale, at: 0.25)
        #expect(abs(was - 150) < 1)
        drag(&f, .scale, by: 30, at: 0.25)
        #expect(abs(f.value(.scale, at: 0.25) - was - 30) < 1)
        #expect(abs((f.effect(id).keyframing?.base?.value.values[0] ?? 0) - 120) < 1)
    }

    @Test func aBaseThatDoesNotCountIsntOffered() {
        var f = KeyframingFixture()
        let id = f.add(.oscillator)
        f.point(id, at: .position, combine: .replace)
        #expect(!f.effect(id).showsBase(width: 2) && f.clip.driverRefusingDrags(of: f.target(.position)) != nil)
        // One component left alone shows it, as does time out of the range.
        f.point(id, at: .position, component: 0, combine: .replace)
        #expect(f.effect(id).showsBase(width: 2) && !f.effect(id).showsBase(width: 1))
        f.point(id, at: .position)
        #expect(f.effect(id).showsBase(width: 2) && f.clip.driverRefusingDrags(of: f.target(.position)) == nil)
        // A Smoother has a base to edit, but makes something else of a drag.
        let smoother = f.add(.smoother)
        #expect(f.effect(smoother).showsBase(width: 2) && !f.effect(smoother).carriesDrags)
    }

    @Test func aBaseEditIsNamedForItsControl() throws {
        var f = KeyframingFixture()
        let id = f.add(.wiggler)
        f.point(id, at: .position)
        let before = f.project
        f.project.editComponents(of: key(f, .position)) { $0.value.values[0] = 40 }
        let step = try #require(ProjectChange.step(from: before, to: f.project))
        #expect(step.name.contains("Transform Position Base"), "\(step.name)")
    }
}
