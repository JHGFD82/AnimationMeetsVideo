import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Which outlines of a mask are snapped, to whose lines, and how they are
/// kept (docs/mask-designer.md, "Snapping a mask to lines").
@Suite struct LineSnapToolTests {
    private let square = FreePath(
        vertices: [CGPoint(x: -20, y: -20), CGPoint(x: 20, y: -20), CGPoint(x: 20, y: 20), CGPoint(x: -20, y: 20)].map { .init($0) }, closed: true
    )
    private func time(_ frame: Int64) -> CMTime { CMTime(value: frame, timescale: 24) }

    private struct Rig {
        var project = EditingProject.empty
        let clipID: UUID
        let mask: UUID
        var id: UUID { project.rootTimelineID }

        init(_ path: FreePath) throws {
            let id = project.rootTimelineID
            let added = project.addShapeLayer(.rectangle, to: id)
            clipID = try #require(added).clipID
            let made = project.addEffect(.pathMask, toClip: clipID, in: id)
            mask = try #require(made)
            edit { $0.changeControl(.path) { $0.setPath(path, at: .zero) } }
        }

        mutating func edit(_ change: (inout Effect) -> Void) { project.editEffect(mask, ofClip: clipID, in: id, change) }
        func moments(at time: CMTime = .zero, every: Bool = false) -> [LineSnapTool.Moment] {
            LineSnapTool.moments(of: mask, ofClip: clipID, in: id, of: project, at: time, everyKeyframe: every)
        }
        var control: EffectControl { project.clipAndLayer(clipID, in: id)!.clip.effect(id: mask)!.control(.path)! }
    }

    @Test func theClipsOwnLinesWinUnlessThoseBelowFitClearlyBetter() {
        #expect(LineSnapTool.better(of: [(.clip, 0.8), (.below, 0.85)]) == .clip)
        #expect(LineSnapTool.better(of: [(.clip, 0.27), (.below, 0.97)]) == .below)
        #expect(LineSnapTool.better(of: [(.below, 0.5)]) == .below)
        #expect(LineSnapTool.better(of: [(.clip, 0.07)]) == nil)
        #expect(LineSnapTool.better(of: []) == nil)
    }

    /// Asked for from the viewer's tools, it is for the mask just drawn or
    /// the only one there is, without that being picked first.
    @Test func itFindsTheMaskWithoutOnePicked() throws {
        var rig = try Rig(square)
        let layerID = try #require(rig.project.clipAndLayer(rig.clipID, in: rig.id)).layer.id
        func setting(_ picked: UUID?, designed: UUID? = nil, selects: Bool = true, at time: CMTime = .zero) -> PenTool.Setting {
            PenTool.Setting(
                timelineID: rig.id, time: time, selection: selects ? TimelineSelection(timelineID: rig.id, layerID: layerID, timelineClipID: rig.clipID) : nil,
                selectedEffectID: picked, designedMask: designed.map { PenTool.DesignedMask(clipID: rig.clipID, maskID: $0) }
            )
        }
        func aim(_ setting: PenTool.Setting, pen: UUID? = nil) -> LineSnapTool.Aim {
            LineSnapTool.aim(in: rig.project, setting, pen: pen.map { PenTarget(clipID: rig.clipID, effectID: $0) })
        }
        let first = LineSnapTool.Aim.mask(PenTarget(clipID: rig.clipID, effectID: rig.mask))
        #expect(aim(setting(nil)) == first)
        #expect(aim(setting(nil, selects: false)) == .noMask)
        // In the Mask Designer, with its mask picked, or nothing at all.
        let made = rig.project.combineIntoMask([rig.mask], onClip: rig.clipID, in: rig.id)
        let combined = try #require(made)
        #expect(aim(setting(combined, designed: combined)) == first)
        #expect(aim(setting(nil, designed: combined, selects: false)) == first)
        // A second part, not drawn yet, isn't meant unless it is picked.
        let added = rig.project.addMaskPart(.pathMask, .add, to: combined, ofClip: rig.clipID, in: rig.id)
        let other = try #require(added)
        #expect(aim(setting(combined, designed: combined)) == first)
        #expect(aim(setting(other, designed: combined)) == .noOutline)
        // With two, the one picked, else the one the pen drew last.
        let path = square
        rig.project.editEffect(other, ofClip: rig.clipID, in: rig.id) { $0.changeControl(.path) { $0.setPath(path, at: .zero) } }
        let second = LineSnapTool.Aim.mask(PenTarget(clipID: rig.clipID, effectID: other))
        #expect(aim(setting(combined, designed: combined)) == .several)
        #expect(aim(setting(combined, designed: combined), pen: other) == second)
        #expect(aim(setting(rig.mask, designed: combined), pen: other) == first)
        var locked = setting(other, designed: combined)
        locked.locked = [rig.clipID]
        #expect(aim(locked) == .locked)
    }

    @Test func aStillMaskHasOneMomentAndAnOpenPathNone() throws {
        var rig = try Rig(square)
        #expect(rig.moments().count == 1)
        #expect(rig.moments(every: true).count == 1)
        var open = square
        open.closed = false
        rig.edit { $0.changeControl(.path) { $0.setPath(open, at: .zero) } }
        #expect(rig.moments().isEmpty)
    }

    /// Each of the clip's keyframes is snapped, holding as it did; a shape
    /// held is changed where it is kept.
    @Test func keyframesAreSnappedWhereTheyAre() throws {
        var rig = try Rig(square)
        let frames: [Int64] = [0, 6, 12], path = square
        rig.edit { effect in
            effect.changeControl(.path) { control in
                control.number.setAnimated(true, at: .zero)
                for frame in frames { control.redrawPath(path, at: CMTime(value: frame, timescale: 24)) }
                TraceTool.hold(&control, at: CMTime(value: 6, timescale: 24))
            }
        }
        #expect(rig.moments(every: true).map(\.key) == frames.map(time))
        #expect(rig.moments(at: time(9)).map(\.key) == [time(6)])
        let moved = square.mapped(by: CGAffineTransform(translationX: 5, y: 0))
        let edited = LineSnapTool.project(rig.project, with: [(time(6), moved)], of: rig.mask, ofClip: rig.clipID, in: rig.id)
        rig.project = edited
        #expect(rig.control.number.keyframes.count == 3)
        #expect(rig.control.number.keyframe(at: time(6))?.hold == true)
        #expect(rig.control.number.keyframe(at: time(12))?.hold == false)
        #expect(rig.moments(at: time(6)).first?.outline.vertices.first?.point.x == -15)
    }

    /// The line goes with the picture it is drawn in.
    @Test func theLineStaysWithItsPicture() throws {
        var rig = try Rig(square)
        let keeps = try #require(rig.moments().first)
        #expect(!keeps.removes)
        #expect(keeps.side(for: .clip, edge: .withLine) == .around)
        #expect(keeps.side(for: .below, edge: .withLine) == .within)
        #expect(keeps.side(for: .below, edge: .middle) == .middle)
        rig.edit { $0.changeControl(.maskKeep) { $0.choice = MaskKeep.outside.rawValue } }
        let cuts = try #require(rig.moments().first)
        #expect(cuts.removes)
        #expect(cuts.side(for: .clip, edge: .withLine) == .within)
        #expect(cuts.side(for: .below, edge: .withLine) == .around)
        #expect(cuts.side(for: .below, edge: .withoutLine) == .within)
    }

    @Test func aSubtractedPartTakesAway() throws {
        var rig = try Rig(square)
        let made = rig.project.combineIntoMask([rig.mask], onClip: rig.clipID, in: rig.id)
        let mask = try #require(made)
        #expect(rig.moments().first?.removes == false)
        rig.edit { $0.part?.mode = .subtract }
        #expect(rig.moments().first?.removes == true)
        rig.project.editEffect(mask, ofClip: rig.clipID, in: rig.id) { $0.changeControl(.maskKeep) { $0.choice = MaskKeep.outside.rawValue } }
        #expect(rig.moments().first?.removes == false)
    }
}
