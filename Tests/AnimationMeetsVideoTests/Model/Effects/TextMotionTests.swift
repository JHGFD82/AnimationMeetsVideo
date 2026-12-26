import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The Text Designer's ready-made motions, and which text and motion it
/// works on (docs/text-designer.md, "Motions").
struct TextMotionTests {
    private struct Fixture {
        var project = EditingProject.empty
        let clipID: UUID
        let textID: UUID
        var main: UUID { project.rootTimelineID }
        var clip: TimelineClip { project.clipAndLayer(clipID, in: main)!.clip }

        init() throws {
            let added = project.addShapeLayer(.text, to: project.rootTimelineID)
            clipID = try #require(added).clipID
            textID = try #require(project.clipAndLayer(clipID, in: project.rootTimelineID)?.clip.effects.first { $0.kind == .text }).id
        }

        mutating func add(_ motion: TextMotion?, kind: EffectKind = .textBehavior) throws -> Effect {
            let id = project.addTextMotion(motion, kind: kind, toText: textID, ofClip: clipID, in: main)
            let added = try #require(id)
            return try #require(clip.effect(id: added))
        }
    }

    @Test(arguments: TextMotion.allCases) func eachMotionDoesSomethingToTheLetters(_ motion: TextMotion) throws {
        var fixture = try Fixture()
        let added = try fixture.add(motion)
        #expect(added.kind == motion.kind && added.kind.animatesText)
        let start = fixture.clip.trimStart
        let animator = try #require(TextOutline.Animator(added, at: start))
        if motion.arrives {
            // None of the letters to begin with, and all in place after.
            #expect(animator.shape.amount(unit: 0, of: 5, start: animator.start, end: animator.end) == 1)
            #expect(animator.opacity == 0)
            let later = try #require(TextOutline.Animator(added, at: CMTimeAdd(start, CMTime(value: 2, timescale: 1))))
            for unit in 0..<5 { #expect(later.shape.amount(unit: unit, of: 5, start: later.start, end: later.end) == 0) }
        } else {
            let behavior = try #require(animator.behavior)
            let looks = (0..<5).map { behavior.look(unit: $0, of: 5, start: 0, end: 1) }
            let turns = (0..<5).map { behavior.rotation(unit: $0, of: 5, start: 0, end: 1) }
            #expect(Set(turns).count > 1 || looks.contains { $0 != looks[0] })
            #expect(added.changesOnItsOwn == (motion != .fan))
        }
        #expect(!motion.name.isEmpty && !motion.summary.isEmpty)
    }

    /// Below the ones the text has, not after what is under them.
    @Test func aMotionGoesUnderTheTextsOthers() throws {
        var fixture = try Fixture()
        fixture.project.addEffect(.transform, toClip: fixture.clipID, in: fixture.main)
        let first = try fixture.add(.wave), second = try fixture.add(nil, kind: .textAnimator)
        #expect(fixture.clip.textAnimators(of: fixture.textID).map(\.id) == [first.id, second.id])
        let kinds = fixture.clip.effects.drop { $0.id != fixture.textID }.prefix(3).map(\.kind)
        #expect(kinds == [.text, .textBehavior, .textAnimator])
        let refused = fixture.project.addTextMotion(.wave, toText: first.id, ofClip: fixture.clipID, in: fixture.main)
        #expect(refused == nil)
    }

    @Test func theTextDesignedIsTheOnePicked() throws {
        var fixture = try Fixture()
        let motion = try fixture.add(.wave)
        let added = fixture.project.addEffect(.text, toClip: fixture.clipID, in: fixture.main)
        let other = try #require(added)
        #expect(fixture.clip.designedText(picked: nil)?.kind == .text)
        #expect(fixture.clip.designedText(picked: other)?.id == other)
        #expect(fixture.clip.designedText(picked: motion.id)?.id == fixture.textID)
        #expect(EffectDesignerKind.offered(for: fixture.clip).contains(.text))
        #expect(EffectDesignerKind.text.firstPick(in: fixture.clip, designing: fixture.textID, picked: nil) == motion.id)
        // Opened from the text's own row, on the text.
        #expect(EffectDesignerKind.text.firstPick(in: fixture.clip, designing: fixture.textID, picked: fixture.textID) == fixture.textID)

        var plain = EditingProject.empty
        let box = plain.addShapeLayer(.rectangle, to: plain.rootTimelineID)
        let boxID = try #require(box).clipID
        let clip = try #require(plain.clipAndLayer(boxID, in: plain.rootTimelineID)).clip
        #expect(!EffectDesignerKind.offered(for: clip).contains(.text))
    }

    @Test func slidingMovesThePatternAlong() throws {
        var fixture = try Fixture()
        let fan = try fixture.add(.wave)
        // Half the range along, three passes over it.
        fixture.project.slideTextMotion(fan.id, by: 0.5, from: fan, at: .zero, ofClip: fixture.clipID, in: fixture.main)
        #expect(fixture.clip.effect(id: fan.id)?.control(.behaviorOffset)?.values(at: .zero) == [1.5])
        let plain = try fixture.add(nil, kind: .textAnimator)
        fixture.project.slideTextMotion(plain.id, by: 0.25, from: plain, at: .zero, ofClip: fixture.clipID, in: fixture.main)
        #expect(fixture.clip.effect(id: plain.id)?.control(.animatorOffset)?.values(at: .zero) == [25])
        // Random has no pattern to slide.
        let jitter = try fixture.add(.jitter)
        fixture.project.slideTextMotion(jitter.id, by: 0.5, from: jitter, at: .zero, ofClip: fixture.clipID, in: fixture.main)
        #expect(fixture.clip.effect(id: jitter.id) == jitter)
    }

    @Test func theChartIsWhatTheMotionDoes() throws {
        var fixture = try Fixture()
        fixture.project.editEffect(fixture.textID, ofClip: fixture.clipID, in: fixture.main) { $0.text?.string = "SHAMPOO" }
        let key = KeyframeDesignerKey(timelineID: fixture.main, clipID: fixture.clipID)
        func plot(_ id: UUID) throws -> TextMotionPlot {
            try #require(TextMotionPlot(project: fixture.project, key: key, textID: fixture.textID, motionID: id, at: .zero))
        }
        let fan = try fixture.add(.fan), chart = try plot(fan.id)
        #expect(chart.names == "SHAMPOO".map(String.init))
        #expect(chart.units.first?.value == 0 && chart.units.last?.value == 1)
        #expect(chart.curve.count == 1 && chart.slides)
        let jitter = try fixture.add(.jitter)
        let random = try plot(jitter.id)
        #expect(random.curve.isEmpty && !random.slides)
        // A Ramp of two passes starts over once.
        fixture.project.editEffect(fan.id, ofClip: fixture.clipID, in: fixture.main) { effect in
            effect.changeControl(.behaviorPasses) { $0.setComponent(0, to: 2, at: .zero) }
        }
        let twice = try plot(fan.id)
        #expect(twice.curve.count == 2)
        #expect(twice.describe(1, isEnd: true) == "after O, 7 of 7, 100 percent")
        fixture.project.editEffect(fixture.textID, ofClip: fixture.clipID, in: fixture.main) { $0.text?.string = "" }
        #expect(TextMotionPlot(project: fixture.project, key: key, textID: fixture.textID, motionID: fan.id, at: .zero) == nil)
    }
}
