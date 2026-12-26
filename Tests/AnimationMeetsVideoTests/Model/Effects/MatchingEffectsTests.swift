import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Two video clips picked together: `lead`, whose footage starts at 2 s,
/// which the effects panel shows, and `other`, whose starts at 5 s.
private struct PickedFixture {
    var project = EditingProject.empty
    let timelineID: UUID
    let lead: UUID
    let other: UUID

    init() {
        let a = MediaClip(name: "A.mov", kind: .video, url: URL(fileURLWithPath: "/dev/null"), duration: Self.second(20), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
        let b = MediaClip(name: "B.mov", kind: .video, url: URL(fileURLWithPath: "/dev/null"), duration: Self.second(20), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
        let first = project.importClip(a, intoTimeline: project.rootTimelineID)!
        let second = project.importClip(b, intoTimeline: project.rootTimelineID)!
        timelineID = project.rootTimelineID
        lead = first.clipID
        other = second.clipID
        project.editClip(lead, in: timelineID) { $0.trimStart = Self.second(2); $0.trimEnd = Self.second(12) }
        project.editClip(other, in: timelineID) { $0.trimStart = Self.second(5); $0.trimEnd = Self.second(15) }
    }

    static func second(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 24_000) }

    func clip(_ id: UUID) -> TimelineClip { project.clipAndLayer(id, in: timelineID)!.clip }

    /// Edits `effectID` of the lead as the panel does with clips picked.
    mutating func editLead(_ effectID: UUID, _ change: (inout Effect) -> Void) {
        let before = clip(lead).effect(id: effectID)!
        project.editEffect(effectID, ofClip: lead, in: timelineID, change)
        project.bringEffectChange(effectID, ofClip: lead, from: before, toClips: [lead, other], in: timelineID)
    }
}

@Suite struct MatchingEffectsTests {
    private func second(_ value: Double) -> CMTime { PickedFixture.second(value) }

    @Test func anEffectMatchesTheOneOfItsKindAtTheSamePlaceAmongThoseOfItsKind() {
        var f = PickedFixture()
        let color = Effect(kind: .color), first = Effect(kind: .transform), second = Effect(kind: .transform)
        let otherFirst = Effect(kind: .transform), otherColor = Effect(kind: .color), otherSecond = Effect(kind: .transform)
        f.project.editClip(f.lead, in: f.timelineID) { $0.effects = [color, first, second] }
        f.project.editClip(f.other, in: f.timelineID) { $0.effects = [otherFirst, otherColor, otherSecond] }
        let lead = f.clip(f.lead), other = f.clip(f.other)
        #expect(other.effect(matching: color.id, of: lead)?.id == otherColor.id)
        #expect(other.effect(matching: first.id, of: lead)?.id == otherFirst.id)
        #expect(other.effect(matching: second.id, of: lead)?.id == otherSecond.id)

        // With one Transform, the second has no match.
        f.project.editClip(f.other, in: f.timelineID) { $0.effects = [otherFirst] }
        #expect(f.clip(f.other).effect(matching: second.id, of: lead) == nil)
        #expect(f.clip(f.other).effect(matching: color.id, of: lead) == nil)
    }

    @Test func aChangedControlGoesToTheMatchAndTheRestStayItsOwn() throws {
        var f = PickedFixture()
        let mine = Effect(kind: .transform)
        var theirs = Effect(kind: .transform)
        theirs.controls[1].number = AnimatedValue(ComponentValue(values: [42]))
        f.project.editClip(f.lead, in: f.timelineID) { $0.effects = [mine] }
        f.project.editClip(f.other, in: f.timelineID) { $0.effects = [theirs] }

        f.editLead(mine.id) { $0.controls[0].number = AnimatedValue(ComponentValue(values: [7, -3])) }

        let changed = try #require(f.clip(f.other).effects.first)
        #expect(changed.id == theirs.id)
        #expect(changed.controls.map(\.id) == theirs.controls.map(\.id))
        #expect(changed.controls[0].number.value == ComponentValue(values: [7, -3]))
        // The control that didn't change keeps the other clip's value.
        #expect(changed.controls[1].number.value == ComponentValue(values: [42]))
    }

    @Test func keyframesKeepTheirDistanceFromTheStartOfEachClipsFootage() throws {
        var f = PickedFixture()
        let mine = Effect(kind: .transform)
        f.project.editClip(f.lead, in: f.timelineID) { $0.effects = [mine] }
        f.project.editClip(f.other, in: f.timelineID) { $0.effects = [Effect(kind: .transform)] }

        // One second into the lead's footage, which starts at 2 s.
        f.editLead(mine.id) { effect in
            effect.controls[0].number = AnimatedValue(ComponentValue(values: [0, 0]), keyframes: [
                Keyframe(time: second(3), value: ComponentValue(values: [1, 1])),
            ])
        }
        let keyframes = try #require(f.clip(f.other).effects.first).controls[0].number.keyframes
        // One second into the other's, which starts at 5 s.
        #expect(keyframes.map(\.time) == [second(6)])
    }

    @Test func turningAnEffectOffTurnsOffItsMatches() throws {
        var f = PickedFixture()
        let mine = Effect(kind: .color)
        f.project.editClip(f.lead, in: f.timelineID) { $0.effects = [mine] }
        f.project.editClip(f.other, in: f.timelineID) { $0.effects = [Effect(kind: .color)] }
        f.editLead(mine.id) { $0.enabled = false }
        #expect(try #require(f.clip(f.other).effects.first).enabled == false)
    }

    @Test func aControlTakenAwayGoesFromTheMatchToo() throws {
        var f = PickedFixture()
        let mine = Effect(kind: .transform)
        let theirs = Effect(kind: .transform)
        f.project.editClip(f.lead, in: f.timelineID) { $0.effects = [mine] }
        f.project.editClip(f.other, in: f.timelineID) { $0.effects = [theirs] }
        let removedKind = mine.controls[1].kind
        f.editLead(mine.id) { $0.removeControl(mine.controls[1].id) }
        let left = try #require(f.clip(f.other).effects.first).controls
        #expect(left.count == theirs.controls.count - 1)
        #expect(!left.contains { $0.id == theirs.controls[1].id })
        #expect(left.filter { $0.kind == removedKind }.count == theirs.controls.filter { $0.kind == removedKind }.count - 1)
    }

    @Test func aClipWithoutAMatchIsLeftAsItIs() {
        var f = PickedFixture()
        let mine = Effect(kind: .transform)
        let theirs = [Effect(kind: .color)]
        f.project.editClip(f.lead, in: f.timelineID) { $0.effects = [mine] }
        f.project.editClip(f.other, in: f.timelineID) { $0.effects = theirs }
        f.editLead(mine.id) { $0.enabled = false }
        #expect(f.clip(f.other).effects == theirs)
    }

    @Test func addingAndRemovingGoToEveryPickedClip() throws {
        var f = PickedFixture()
        let added = f.project.addEffect(.color, toClips: [f.lead, f.other], in: f.timelineID)
        #expect(added.count == 2)
        #expect(f.clip(f.lead).effects.map(\.kind) == [.color])
        #expect(f.clip(f.other).effects.map(\.kind) == [.color])

        let leadEffect = try #require(added[f.lead])
        f.project.removeEffects([leadEffect], fromClip: f.lead, andMatchesOn: [f.other], in: f.timelineID)
        #expect(f.clip(f.lead).effects.isEmpty)
        #expect(f.clip(f.other).effects.isEmpty)
    }

    @Test func theClipsOwnSettingsThatChangedGoToTheOthers() {
        var f = PickedFixture()
        f.project.editClip(f.other, in: f.timelineID) { $0.anchorPoint = AnimatedValue(Vector2(x: 5, y: 5)) }
        let before = f.clip(f.lead)
        f.project.editClip(f.lead, in: f.timelineID) { $0.shutter.motionBlur = MotionBlur() }
        f.project.bringClipChange(ofClip: f.lead, from: before, toClips: [f.other], in: f.timelineID)
        #expect(f.clip(f.other).shutter.motionBlur != nil)
        // The anchor didn't change on the lead, so the other keeps its own.
        #expect(f.clip(f.other).anchorPoint.value == Vector2(x: 5, y: 5))
    }
}
