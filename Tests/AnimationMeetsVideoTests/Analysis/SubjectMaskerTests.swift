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

        static let rows = 60..<200
        static let gapRows = 100..<150

        func isSubject(_ x: Int, _ y: Int) -> Bool {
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
                    pixels += outline ? [20, 20, 20] : inside ? fill : [140, 130, 60]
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
