import CoreMedia
import Testing
@testable import AnimationMeetsVideo

/// The ease templates and where they go (docs/ease-templates.md).
@Suite struct EaseTemplateTests {
    private func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }

    /// Keyframes a second apart, each eased both sides, so what a template
    /// leaves alone shows.
    private func value(_ count: Int = 4) -> AnimatedValue<Double> {
        AnimatedValue(0, keyframes: (0..<count).map {
            Keyframe(time: seconds(Double($0)), value: Double($0) * 10, easeIn: .easy, easeOut: .easy)
        })
    }

    /// The stretches of `value` that have `template`, by first keyframe.
    private func stretches(of value: AnimatedValue<Double>, with template: EaseTemplate) -> [Int] {
        value.keyframes.indices.dropLast().filter {
            value.keyframes[$0].easeOut == template.leaving && value.keyframes[$0 + 1].easeIn == template.arriving
        }
    }

    private let template = EaseTemplate.named("Linger")!

    @Test func eachHasItsOwnNameAndNoneAPresets() {
        let names = EaseTemplate.all.map(\.name)
        #expect(Set(names).count == names.count)
        #expect(Set(names).isDisjoint(with: KeyframeEase.Preset.allCases.map(\.name)))
    }

    @Test(arguments: EaseTemplate.all)
    func eachGoesFromOneKeyframeToTheOther(_ template: EaseTemplate) {
        #expect(abs(template.progress(0)) < 1e-9)
        #expect(abs(template.progress(1) - 1) < 1e-9)
        #expect(!template.detail.isEmpty)
    }

    @Test(arguments: EaseTemplate.between)
    func thoseForFootageNeverRunBackwards(_ template: EaseTemplate) {
        let samples = (0...200).map { template.progress(Double($0) / 200) }
        #expect(zip(samples, samples.dropFirst()).allSatisfy { $1 >= $0 - 1e-9 })
    }

    @Test func onlyThoseThatOvershootAreKeptFromFootage() {
        let left = EaseTemplate.all.filter { !$0.staysBetween }
        #expect(Set(left.map(\.name)) == ["Back, Speed Up", "Back, Slow Down", "Back, Both", "Nudge", "Pop", "Wind Up"])
    }

    @Test func oneKeyframeTakesTheStretchAfterItOrBefore() {
        #expect(EaseSide.after.stretches(picked: [1], count: 4) == [1])
        #expect(EaseSide.before.stretches(picked: [1], count: 4) == [0])
        // Where there is none on that side, the other.
        #expect(EaseSide.after.stretches(picked: [3], count: 4) == [2])
        #expect(EaseSide.before.stretches(picked: [0], count: 4) == [0])
        #expect(EaseSide.after.stretches(picked: [0], count: 1) == [])
        #expect(EaseSide.after.stretches(picked: [], count: 4) == [])
    }

    @Test func severalPickedTakeTheStretchesBetweenThem() {
        for side in [EaseSide.after, .before] {
            #expect(side.stretches(picked: [1, 2, 3], count: 5) == [1, 2])
        }
        // None beside another: each one's own.
        #expect(EaseSide.after.stretches(picked: [0, 2], count: 5) == [0, 2])
    }

    @Test func aTemplateLeavesTheOtherSidesAlone() {
        var value = value()
        value.applyEase(.template(template, .after), at: [seconds(1)])
        #expect(stretches(of: value, with: template) == [1])
        #expect(value.keyframes[1].easeIn == .easy)
        #expect(value.keyframes[2].easeOut == .easy)
        #expect(value.keyframes.map(\.value) == [0, 10, 20, 30])
    }

    @Test func aTemplateEndsTheHoldItReplaces() {
        var value = value()
        value.toggleHold(at: seconds(0))
        value.toggleHold(at: seconds(2))
        value.applyEase(.template(template, .after), at: [seconds(0)])
        #expect(value.keyframes.map(\.hold) == [false, false, true, false])
        // It now moves as the template does.
        #expect(abs(value.value(at: seconds(0.25)) - 10 * template.progress(0.25)) < 1e-6)
    }

    @Test func aPresetChosenGoesOnEachKeyframe() {
        var value = value()
        value.applyEase(.preset(.linear), at: [seconds(0), seconds(1)])
        #expect(value.keyframes.map { $0.easeOut == nil } == [true, true, false, false])
    }

    @Test(arguments: EaseTemplate.all)
    func aTransitionFollowsItTheSame(_ template: EaseTemplate) {
        let curve = TransitionCurve(template)
        for step in 0...20 {
            let time = Double(step) / 20
            #expect(abs(curve.value(at: time) - template.progress(time)) < 1e-6)
        }
    }

    @Test func aStretchOfFootageTakesIt() throws {
        var map = ClipTimeMap(trimStart: seconds(0), trimEnd: seconds(4), points: [TimePoint(source: seconds(2), time: seconds(2))])
        let middle = map.points[1].id
        map.apply(template, to: [middle], .after)
        let after = map.stretches[1], before = map.stretches[0]
        #expect(before.isStraight)
        for step in 0...10 {
            let fraction = Double(step) / 10
            #expect(abs(after.progress(fraction) - template.progress(fraction)) < 1e-6)
        }
        let both = try #require(EaseTemplate.named("Quart, Both"))
        map.apply(both, to: Set(map.points.map(\.id)), .after)
        #expect(map.stretches.allSatisfy { !$0.isStraight })
        // Stopping on both sides, its handles are in line.
        #expect(map.points[1].smooth)
    }
}
