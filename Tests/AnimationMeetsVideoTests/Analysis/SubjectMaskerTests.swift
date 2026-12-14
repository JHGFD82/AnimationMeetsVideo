import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Drawn shots made here, masked with a stand-in for Vision, so what it
/// gets wrong is known and the tests run where it can't.
struct SubjectMaskerTests {
    static let width = 480, height = 270

    /// A red box with a dark outline, its outer pixels, over teal.
    struct Scene {
        var box: Range<Int>?
        /// Columns of the box the background shows through.
        var gap: Range<Int>?
        var fill: [UInt8] = [40, 40, 200]
        var background: [UInt8] = [140, 130, 60]
        /// Columns of a small thing of the box's color, high in the
        /// frame, which is the background's.
        var prop: Range<Int>?
        /// Columns of an arm of another color held out from the box's
        /// side, part of the subject, which Vision misses.
        var arm: Range<Int>?
        var armFill: [UInt8] = [150, 150, 150]
        /// Columns of a thing of the arm's color below it, apart from the
        /// subject, which is the background's.
        var patch: Range<Int>?

        static let propRows = 15..<40
        static let armRows = 120..<140
        static let patchRows = 150..<165

        static let rows = 60..<200
        static let gapRows = 100..<150

        func isSubject(_ x: Int, _ y: Int) -> Bool {
            if arm?.contains(x) == true, Self.armRows.contains(y) { return true }
            guard let box, box.contains(x), Self.rows.contains(y) else { return false }
            return !(gap?.contains(x) == true && Self.gapRows.contains(y))
        }

        var picture: SubjectPicture {
            var pixels: [UInt8] = []
            pixels.reserveCapacity(width * height * 4)
            for y in 0..<height {
                for x in 0..<width {
                    let inside = isSubject(x, y)
                    let outline = inside && !(isSubject(x - 1, y) && isSubject(x + 1, y) && isSubject(x, y - 1) && isSubject(x, y + 1))
                    let isProp = prop?.contains(x) == true && Self.propRows.contains(y)
                    let isArm = arm?.contains(x) == true && Self.armRows.contains(y)
                    let isPatch = patch?.contains(x) == true && Self.patchRows.contains(y)
                    pixels += outline ? [20, 20, 20] : isArm || isPatch ? armFill : inside || isProp ? fill : background
                    pixels.append(255)
                }
            }
            return SubjectPicture(width: width, height: height, pixels: pixels)
        }

        var matte: SubjectMatte { SubjectMaskerTests.matte(isSubject) }
    }

    static func matte(_ inside: (Int, Int) -> Bool) -> SubjectMatte {
        var values = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width where inside(x, y) { values[y * width + x] = 255 }
        }
        return SubjectMatte(width: width, height: height, values: values)
    }

    /// Masks `scenes` with `found` as what Vision makes of each.
    private func masked(_ scenes: [Scene], found: [SubjectMatte?]) -> [SubjectMasker.Frame] {
        var asked = 0
        let pictures = scenes.map(\.picture)
        let masker = SubjectMasker(frameCount: scenes.count, picture: { pictures[$0] }, detect: { _ in
            defer { asked += 1 }
            return found[asked]
        })
        return pictures.indices.map { masker.frame($0, picture: pictures[$0]) }
    }

    @Test func snapsALooseEdgeToTheOutline() {
        let scenes = [Scene(box: 100..<240), Scene(box: 110..<250)]
        let frames = masked(scenes, found: scenes.map { $0.matte.grown(by: 1) })
        for (frame, scene) in zip(frames, scenes) {
            #expect(frame.outcome == .agreed)
            #expect(frame.matte == scene.matte)
        }
    }

    @Test func repairsFramesFromTheColorsOfOthers() {
        let scenes = [100, 120, 140, 260, 300].map { Scene(box: $0..<($0 + 120)) }
        var found = scenes.map { Optional($0.matte) }
        found[2] = nil
        // Only the left third of the box.
        found[3] = Self.matte { x, y in x < 300 && scenes[3].isSubject(x, y) }
        let frames = masked(scenes, found: found)
        #expect(frames.map(\.outcome) == [.agreed, .agreed, .repaired, .repaired, .agreed])
        for index in [2, 3] {
            let overlap = frames[index].matte.overlap(with: scenes[index].matte)
            #expect(overlap > 0.98)
        }
    }

    /// A shot whose camera pulls back: the color filling the frame as the
    /// subject at first is the background behind it later (dark hair,
    /// then a dark wall). Judged against the whole shot, the later frames
    /// fail the earlier ones' colors; judged against their neighbors,
    /// they are trusted, but for those just after the change, whose
    /// neighbors are still the earlier frames' as much as their own.
    @Test func judgesEachFrameByTheFramesNearIt() {
        let purple: [UInt8] = [160, 40, 120], yellow: [UInt8] = [60, 200, 220]
        let close = (0..<50).map { Scene(box: 20 + $0 % 3..<460, fill: purple, background: [200, 200, 200]) }
        let wide = (0..<30).map { Scene(box: 200 + $0 % 3..<280, fill: yellow, background: purple) }
        let scenes = close + wide
        let pictures = scenes.map(\.picture)
        var asked = 0
        let masker = SubjectMasker(frameCount: scenes.count, picture: { pictures[$0] }, detect: { _ in
            defer { asked += 1 }
            return scenes[asked].matte
        })
        let trusted = Set(masker.trustedFrames)
        #expect(trusted.isSuperset(of: 0..<50))
        #expect(trusted.isSuperset(of: 66..<80))
    }

    /// A frame Vision cut short is repaired from the colors, but only
    /// where they reach from what Vision found: something of the
    /// subject's color elsewhere, which Vision never takes in, stays out.
    @Test func aRepairedFrameKeepsToWhatVisionFound() {
        let scenes = [100, 120, 140, 160].map { Scene(box: $0..<($0 + 120), prop: 400..<425) }
        var found = scenes.map { Optional($0.matte) }
        // Only the left third of the box.
        found[2] = Self.matte { x, y in x < 180 && scenes[2].isSubject(x, y) }
        let frames = masked(scenes, found: found)
        #expect(frames[2].outcome == .repaired)
        let prop = (Scene.propRows.lowerBound * Self.width + 400)..<(Scene.propRows.lowerBound * Self.width + 425)
        #expect(prop.allSatisfy { frames[2].matte.values[$0 + 5 * Self.width] == 0 })
        #expect(frames[2].matte.overlap(with: scenes[2].matte) > 0.98)
    }

    /// What anchoring a repaired matte to Vision's keeps: areas joining
    /// it broadly, not by a thread, and holes inside it filled unless
    /// surely the background's.
    @Test func anchoringKeepsWhatTouchesVisionsMatte() {
        let width = Self.width, height = Self.height
        let found = Self.matte { (100..<200).contains($0) && (60..<200).contains($1) }
        let far = { (x: Int, y: Int) in (300..<340).contains(x) && (60..<100).contains(y) }
        let beside = { (x: Int, y: Int) in (200..<230).contains(x) && (100..<140).contains(y) }
        let hole = { (x: Int, y: Int) in (120..<140).contains(x) && (100..<120).contains(y) }
        let gap = { (x: Int, y: Int) in (160..<180).contains(x) && (100..<120).contains(y) }
        let edge = { (x: Int, y: Int) in x < 30 && (0..<30).contains(y) }
        // Joined by a thread two pixels thick.
        let threaded = { (x: Int, y: Int) in ((200..<260).contains(x) && (180..<182).contains(y)) || ((260..<290).contains(x) && (170..<195).contains(y)) }
        let colors = Self.matte { (found.values[$1 * width + $0] > 127 || far($0, $1) || beside($0, $1) || edge($0, $1) || threaded($0, $1)) && !hole($0, $1) && !gap($0, $1) }
        // The gap's colors are surely the background's; the hole's can't tell.
        var likelihoods = [UInt8](repeating: 128, count: width * height)
        for y in 0..<height { for x in 0..<width where gap(x, y) { likelihoods[y * width + x] = 0 } }
        let picture = SubjectPicture(width: width, height: height, pixels: [UInt8](repeating: 0, count: width * height * 4))
        let anchored = SubjectMasker.anchored(colors, to: found, likelihoods: likelihoods, picture: picture)
        func at(_ x: Int, _ y: Int) -> Bool { anchored.values[y * width + x] > 127 }
        #expect(!at(320, 80), "far from Vision's matte")
        #expect(!at(10, 10), "far from it, though at the frame's edge")
        #expect(at(215, 120), "joining it along its side")
        #expect(!at(275, 180) && !at(230, 181), "joining it by a thread")
        #expect(at(130, 110), "a hole the colors can't tell")
        #expect(!at(170, 110), "a gap surely the background's")
        #expect(at(150, 150))
    }

    /// A lock of hair drawn to a point, which Vision rounds off, joins its
    /// matte by its narrow base, not along 30 pixels; it ends near it, so
    /// it is kept. At 270 high, Vision's edge is 2 pixels and a tip 10.
    @Test func anchoringKeepsATipVisionRoundedOff() {
        let width = Self.width, height = Self.height
        let found = Self.matte { (100..<200).contains($0) && (60..<200).contains($1) }
        // Narrowing from 5 rows at the matte to 1, 9 pixels out.
        let tip = { (x: Int, y: Int) in (200..<209).contains(x) && abs(y - 120) <= (209 - x) / 2 }
        // As narrow, but running 60 pixels on.
        let long = { (x: Int, y: Int) in (200..<260).contains(x) && (160..<163).contains(y) }
        let colors = Self.matte { found.values[$1 * width + $0] > 127 || tip($0, $1) || long($0, $1) }
        let likelihoods = [UInt8](repeating: 128, count: width * height)
        let picture = SubjectPicture(width: width, height: height, pixels: [UInt8](repeating: 0, count: width * height * 4))
        let anchored = SubjectMasker.anchored(colors, to: found, likelihoods: likelihoods, picture: picture)
        func at(_ x: Int, _ y: Int) -> Bool { anchored.values[y * width + x] > 127 }
        #expect(at(206, 120) && at(208, 120), "the tip, to its point")
        #expect(!at(206, 161) && !at(240, 161), "a line running on")

        let near = found.grown(by: picture.scaled(8)).values
        let tips = SubjectMasker.tips(of: colors.values.map { $0 > 127 }, beyond: near, found: found, picture: picture)
        #expect(tips[120 * width + 206] && !tips[161 * width + 206] && !tips[120 * width + 150])
    }

    /// The point of a tip, too thin for its colors, reads as ink: drawn on
    /// where it ends near Vision's matte, not where the line runs on.
    @Test func drawsOnThePointOfATip() {
        let width = Self.width, height = Self.height
        let box = { (x: Int, y: Int) in (100..<200).contains(x) && (60..<200).contains(y) }
        let point = { (x: Int, y: Int) in (200..<208).contains(x) && y == 120 }
        let line = { (x: Int, y: Int) in (200..<260).contains(x) && y == 160 }
        var pixels: [UInt8] = []
        for y in 0..<height {
            for x in 0..<width {
                pixels += point(x, y) || line(x, y) ? [20, 20, 20, 255] : box(x, y) ? [40, 40, 200, 255] : [140, 130, 60, 255]
            }
        }
        let picture = SubjectPicture(width: width, height: height, pixels: pixels)
        let matte = Self.matte(box)
        let pointed = SubjectMasker.pointed(matte, lines: InkSnap.lines(of: picture), found: matte, keeping: nil, picture: picture)
        func at(_ x: Int, _ y: Int) -> Bool { pointed.values[y * width + x] > 127 }
        #expect(at(204, 120) && at(207, 120))
        #expect(!at(204, 160) && !at(230, 160))
        #expect(!at(204, 140))

        // Unless the person made it the background.
        var fixed = [UInt8](repeating: InkSnap.unknown, count: width * height)
        for x in 200..<208 { fixed[120 * width + x] = InkSnap.background }
        let kept = SubjectMasker.pointed(matte, lines: InkSnap.lines(of: picture), found: matte, keeping: fixed, picture: picture)
        #expect(kept.values[120 * width + 204] == 0)
    }

    @Test func masksNothingOnceTheSubjectHasLeft() {
        let scenes = [Scene(box: 100..<240), Scene(box: 110..<250), Scene(box: nil)]
        let frames = masked(scenes, found: [scenes[0].matte, scenes[1].matte, nil])
        #expect(frames[2].outcome == .repaired)
        #expect(frames[2].matte.values.allSatisfy { $0 == 0 })
    }

    /// A gap of 3% of the subject, as between hair and arm. One far larger,
    /// filled in every frame, leaves no frame agreeing with the colors, and
    /// so all unsure (docs/subject-mask.md).
    @Test func opensAGapVisionFillsIn() {
        let scenes = [Scene(box: 100..<240, gap: 150..<162), Scene(box: 110..<250, gap: 160..<172)]
        let filled = [Scene(box: 100..<240).matte, Scene(box: 110..<250).matte]
        let frames = masked(scenes, found: filled)
        for (frame, scene) in zip(frames, scenes) {
            let overlap = frame.matte.overlap(with: scene.matte)
            #expect(overlap > 0.98)
        }
    }

    @Test func fillsAHoleVisionLeaves() {
        let scene = Scene(box: 100..<240)
        let holed = Self.matte { x, y in scene.isSubject(x, y) && !((160..<170).contains(x) && (120..<130).contains(y)) }
        let frames = masked([scene, scene], found: [holed, holed])
        #expect(frames[0].matte == scene.matte)
    }

    @Test func keepsVisionsMatteWhereColorsCannotTell() {
        // A box painted as the background is: only its outline shows.
        let scene = Scene(box: 100..<240, fill: [140, 130, 60])
        let frames = masked([scene, scene], found: [scene.matte, scene.matte])
        #expect(frames[0].outcome == .unsure)
        #expect(frames[0].matte == scene.matte)
    }

    @Test func isUnsureWhenVisionFindsNothingAnywhere() {
        let frames = masked([Scene(box: 100..<240)], found: [nil])
        #expect(frames[0].outcome == .unsure)
        #expect(frames[0].matte.values.allSatisfy { $0 == 0 })
    }

    // MARK: Fixes

    private func masked(
        _ scenes: [Scene], found: [SubjectMatte?], edits: [Int: [SubjectEdit]],
        segment: @escaping (SubjectPicture, CGPoint) -> SubjectMatte? = { _, _ in nil }
    ) -> [SubjectMasker.Frame] {
        var asked = 0
        let pictures = scenes.map(\.picture)
        let masker = SubjectMasker(frameCount: scenes.count, picture: { pictures[$0] }, edits: edits, detect: { _ in
            defer { asked += 1 }
            return found[asked]
        }, segment: segment)
        return pictures.indices.map { masker.frame($0, picture: pictures[$0]) }
    }

    private func at(_ x: Double, _ y: Double, _ kind: SubjectEdit.Kind) -> SubjectEdit {
        SubjectEdit(x: x / Double(Self.width), y: y / Double(Self.height), kind: kind)
    }

    /// A gap too large for the colors to open, filled in every frame: a
    /// click opens it in the frame clicked, which is then trusted, and so
    /// opens it in the frame beside it too.
    @Test func aClickRemovesTheAreaUnderItAndTeachesTheOtherFrames() {
        let scenes = [Scene(box: 100..<240, gap: 150..<180), Scene(box: 110..<250, gap: 160..<190)]
        let filled = [Scene(box: 100..<240).matte, Scene(box: 110..<250).matte]
        let unfixed = masked(scenes, found: filled)
        #expect(unfixed.allSatisfy { $0.outcome == .unsure })

        let frames = masked(scenes, found: filled, edits: [0: [at(165, 125, .remove)]])
        #expect(frames[0].outcome == .fixed)
        #expect(frames[1].outcome == .repaired)
        for (frame, scene) in zip(frames, scenes) {
            let overlap = frame.matte.overlap(with: scene.matte)
            #expect(overlap > 0.98)
        }
    }

    /// A short arm Vision misses in every frame, painted in on one: the
    /// frames round it take it in too, as it joins the subject and ends
    /// near Vision's matte, as a tip, but not a thing of its color
    /// standing apart.
    @Test func whatIsPaintedInIsCarriedToTheFramesRoundIt() {
        let scenes = [0, 4, 8].map { shift in
            Scene(box: (100 + shift)..<(240 + shift), arm: (240 + shift)..<(248 + shift), patch: (253 + shift)..<(268 + shift))
        }
        let found = scenes.map { scene in Self.matte { x, y in scene.box!.contains(x) && Scene.rows.contains(y) } }
        let stroke = SubjectStroke(
            points: [SIMD2(241.0 / Double(Self.width), 130.0 / Double(Self.height)), SIMD2(247.0 / Double(Self.width), 130.0 / Double(Self.height))],
            radius: 8.0 / Double(Self.height)
        )
        let paint = SubjectEdit(x: stroke.points[0].x, y: stroke.points[0].y, kind: .brushIn, stroke: stroke)
        func has(_ frame: SubjectMasker.Frame, _ x: Int, _ y: Int) -> Bool { frame.matte.values[y * Self.width + x] > 127 }

        let unpainted = masked(scenes, found: found)
        #expect(!has(unpainted[1], 248, 130))

        let frames = masked(scenes, found: found, edits: [0: [paint]])
        #expect(frames[0].outcome == .fixed)
        #expect(has(frames[0], 244, 130))
        for (frame, shift) in zip(frames.dropFirst(), [4, 8]) {
            #expect(frame.outcome != .fixed)
            #expect(has(frame, 244 + shift, 130))
            #expect(has(frame, 246 + shift, 124))
            #expect(!has(frame, 260 + shift, 157))
        }
    }

    @Test func anOptionClickAddsTheAreaAndItsOutline() {
        let scene = Scene(box: 100..<240)
        let half = Self.matte { x, y in x < 170 && scene.isSubject(x, y) }
        // The box's fill is one flat area, so a click anywhere in it adds it.
        let frames = masked([scene], found: [half], edits: [0: [at(220, 130, .add)]])
        #expect(frames[0].matte.overlap(with: scene.matte) > 0.99)
    }

    @Test func aShiftClickAddsTheObjectSegmentationFinds() {
        let scene = Scene(box: 100..<240)
        var asked: [CGPoint] = []
        let frames = masked([scene], found: [nil], edits: [0: [at(150, 100, .object)]]) { _, point in
            asked.append(point)
            return scene.matte
        }
        #expect(asked == [CGPoint(x: 150, y: 100)])
        #expect(frames[0].matte.overlap(with: scene.matte) > 0.99)
    }
}
