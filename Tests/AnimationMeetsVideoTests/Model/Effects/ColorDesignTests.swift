import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// What the Color Designer does to a clip (docs/color-designer.md).
@Suite struct ColorDesignTests {
    /// A solid clip of an orange cast, with `kinds` on it.
    static func solid(_ color: [Double] = [0.6, 0.55, 0.5, 1], _ kinds: [EffectKind] = [.color]) throws -> (project: EditingProject, clipID: UUID, ids: [UUID]) {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        project.timelines[0].frameSize = CGSize(width: 320, height: 180)
        let added = project.addShapeLayer(.solid, to: main)
        let clipID = try #require(added).clipID
        project.editClip(clipID, in: main) { clip in
            guard let at = clip.effects.firstIndex(where: { $0.kind == .solid }) else { return }
            clip.effects[at].changeControl(.solidColor) { $0.number = AnimatedValue(ComponentValue(values: color)) }
        }
        var ids: [UUID] = []
        for kind in kinds {
            let id = project.addEffect(kind, toClip: clipID, in: main)
            ids.append(try #require(id))
        }
        return (project, clipID, ids)
    }

    private func kind(_ id: String) throws -> EffectKind { try #require(EffectKind(rawValue: id)) }

    @Test func theWheelsAreOfTheColorPickedOrTheLast() throws {
        let made = try Self.solid([0.6, 0.55, 0.5, 1], [.color, kind("curves"), .color])
        let clip = try #require(made.project.clipAndLayer(made.clipID, in: made.project.rootTimelineID)?.clip)
        #expect(clip.designedColor(picked: nil)?.id == made.ids[2])
        #expect(clip.designedColor(picked: made.ids[0])?.id == made.ids[0])
        #expect(clip.designedColor(picked: made.ids[1])?.id == made.ids[2])
        #expect(clip.corrections.map(\.id) == made.ids)
        // Opened from Curves, its settings are what show.
        #expect(EffectDesignerKind.color.effect(in: clip, picked: made.ids[1]) == made.ids[2])
        #expect(EffectDesignerKind.color.firstPick(in: clip, designing: made.ids[2], picked: made.ids[1]) == made.ids[1])
        #expect(EffectKind.corrections.first == .color)
        #expect(EffectKind.corrections.contains(try kind("levels")))
    }

    /// The eyedropper from the picture to the setting: what was picked is
    /// gray once it is set, with an Exposure ahead of it and the clip moved
    /// by a Transform below.
    @Test func aPickedColorIsMadeGray() async throws {
        var (project, clipID, ids) = try Self.solid([0.6, 0.55, 0.5, 1], [.color, .transform])
        let main = project.rootTimelineID, colorID = ids[0]
        project.setNumbers([-0.5], of: .exposure, ofEffect: colorID, clip: clipID, in: main, at: .zero)
        project.setNumbers([80, 0], of: .position, ofEffect: ids[1], clip: clipID, in: main, at: .zero)
        let placed = project.placingFirst(before: colorID, ofClip: clipID, in: main)
        #expect(placed.clipAndLayer(clipID, in: main)?.clip.effects.map(\.kind) == [.solid, .transform, .color])
        let source = try #require(MaskPicture(before: colorID, ofClip: clipID, in: main, of: placed))
        let picture = try #require(await source.image(at: .zero))
        let color = try #require(picture.color(at: CGPoint(x: 0.75, y: 0.5)))
        #expect(abs(color.x - 0.6) < 0.02 && abs(color.z - 0.5) < 0.02, "\(color)")
        let note = project.setPicked(color, for: .whiteBalance, ofEffect: colorID, clip: clipID, in: main, at: .zero)
        #expect(note == nil)
        let effect = try #require(project.clipAndLayer(clipID, in: main)?.clip.effect(id: colorID))
        let light = ColorMath.light(of: color, after: effect.colorOps(at: .zero), in: .rec709)
        #expect(light.max() - light.min() < 0.01, "\(light)")
    }

    @Test func aPickSetsGrayPointsGrayAndHueRangesHue() throws {
        var (project, clipID, ids) = try Self.solid([0.6, 0.55, 0.5, 1], [kind("grayPoint"), kind("hueRange")])
        let main = project.rootTimelineID
        func value(_ index: Int, _ name: String) -> [Double]? {
            project.clipAndLayer(clipID, in: main)?.clip.effect(id: ids[index])?.controls.first { $0.kind.savedName == name }?.values(at: .zero)
        }
        let green = SIMD3(0.2, 0.8, 0.2)
        var note = project.setPicked(green, for: .grayPoint, ofEffect: ids[0], clip: clipID, in: main, at: .zero)
        #expect(note == nil && value(0, "neutralColor")?.prefix(3).elementsEqual([0.2, 0.8, 0.2]) == true)
        note = project.setPicked(green, for: .hue, ofEffect: ids[1], clip: clipID, in: main, at: .zero)
        #expect(note == nil && value(1, "rangeCenter") == [120])
        // A gray has no hue, and changes nothing.
        let before = project
        note = project.setPicked(SIMD3(repeating: 0.5), for: .hue, ofEffect: ids[1], clip: clipID, in: main, at: .zero)
        #expect(note != nil && project == before)
        let effects = try #require(project.clipAndLayer(clipID, in: main)?.clip.effects)
        #expect(PickedColorUse(effects.first { $0.id == ids[0] }) == .grayPoint)
        #expect(PickedColorUse(effects.first { $0.id == ids[1] }) == .hue)
        #expect(PickedColorUse(nil) == .whiteBalance)
    }

    @Test func theShotsBesideAreTheCutsNeighbors() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let video = MediaClip(
            name: "Clip", kind: .video, duration: CMTime(value: 10, timescale: 1), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        project.addMedia(video)
        let piece = MediaPiece(assetID: video.id, start: .zero, end: CMTime(value: 2, timescale: 1))
        let placed = project.addPieces([piece, piece, piece], intoTimeline: main)
        let ids = try #require(placed).clipIDs
        let timeline = try #require(project.timeline(id: main))
        #expect(timeline.shot(.before, of: ids[1])?.id == ids[0] && timeline.shot(.after, of: ids[1])?.id == ids[2])
        #expect(timeline.shot(.before, of: ids[0]) == nil && timeline.shot(.after, of: ids[2]) == nil)
    }

    // MARK: The wheels

    @Test(arguments: WheelBalance.Wheel.allCases)
    func aLeanGoesOnTheWheelAndBack(wheel: WheelBalance.Wheel) {
        let none = WheelBalance(wheel, wheel.kind.defaultValues)
        #expect(none.isNeutral && none.place == .zero)
        let leant = none.leaning(to: SIMD2(0.3, -0.4))
        #expect(abs(leant.place.x - 0.3) < 0.01 && abs(leant.place.y + 0.4) < 0.01)
        #expect(leant.values[0] == none.values[0])
        // Past the edge it stays on it, the way it was dragged.
        let far = none.leaning(to: SIMD2(3, -4))
        #expect(abs(far.place.x - 0.6) < 0.01 && abs(far.place.y + 0.8) < 0.01)
        #expect(leant.leaning(to: .zero).isNeutral)
        // Nor does going round it leave anything behind.
        var round = none
        for degrees in stride(from: 0.0, to: 720, by: 7) {
            round = round.leaning(to: SIMD2(cos(degrees * .pi / 180), sin(degrees * .pi / 180)) * 0.7)
        }
        #expect(round.leaning(to: .zero).isNeutral, "\(round.values)")
    }

    /// What the channels share is kept when the lean changes, as is All.
    @Test func whatTheChannelsShareStays() {
        let balance = WheelBalance(.gain, [1.5, 1.3, 1.3, 1.3])
        #expect(balance.place == .zero || abs(balance.place.x) + abs(balance.place.y) < 1e-9)
        let leant = balance.leaning(to: SIMD2(0, 1))
        #expect(leant.values[0] == 1.5 && leant.values[1] > 1.6)
        #expect(abs(leant.values.dropFirst().reduce(0, +) / 3 - 1.3) < 0.002)
        #expect(leant.text.hasPrefix("toward red") || leant.text.hasPrefix("toward magenta"))
        #expect(balance.text == "no lean")
    }

    @Test func aSliderGoesByDoublingsButForLift() {
        #expect(WheelBalance.Wheel.gain.slider(2) == 1 && WheelBalance.Wheel.gain.value(slider: -1) == 0.5)
        #expect(WheelBalance.Wheel.lift.slider(0.1) == 0.1 && WheelBalance.Wheel.lift.value(slider: 0.1) == 0.1)
    }
}
