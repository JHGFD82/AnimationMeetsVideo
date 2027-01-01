import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// What a Combined Mask cuts (docs/mask-designer.md, "Combining"): shapes
/// on a white clip over black, so a level is how much is kept.
@Suite struct CombinedMaskDrawingTests {
    private let second = CMTime(seconds: 1, preferredTimescale: 600)

    /// A square of the 128×72 frame, from its middle, as a path.
    private func square(_ x: ClosedRange<Double>, _ y: ClosedRange<Double> = -20...20) -> FreePath {
        FreePath(vertices: [
            CGPoint(x: x.lowerBound, y: y.lowerBound), CGPoint(x: x.upperBound, y: y.lowerBound),
            CGPoint(x: x.upperBound, y: y.upperBound), CGPoint(x: x.lowerBound, y: y.upperBound),
        ].map { .init($0) }, closed: true)
    }

    private struct Rig {
        var fixture: DrawingFixture
        let clipID: UUID
        let mask: UUID

        init(luma: UInt8 = 255) async throws {
            fixture = try DrawingFixture()
            clipID = try await fixture.addClip(luma: luma).clipID
            let added = fixture.project.addEffect(.combinedMask, toClip: clipID, in: fixture.timelineID)
            mask = try #require(added)
        }

        @discardableResult
        mutating func add(_ path: FreePath, _ mode: MaskCombining, within region: UUID? = nil, _ change: (inout Effect) -> Void = { _ in }) throws -> UUID {
            let added = fixture.project.addMaskPart(.pathMask, mode, to: mask, within: region, ofClip: clipID, in: fixture.timelineID)
            let id = try #require(added)
            fixture.project.editEffect(id, ofClip: clipID, in: fixture.timelineID) {
                $0.changeControl(.path) { $0.setPath(path, at: .zero) }
                change(&$0)
            }
            return id
        }

        mutating func edit(_ id: UUID, _ change: (inout Effect) -> Void) {
            fixture.project.editEffect(id, ofClip: clipID, in: fixture.timelineID, change)
        }
    }

    /// Levels along the middle of the frame at places across from its
    /// middle.
    private func levels(_ rig: Rig, at xs: [Double], y: Double = 0) async throws -> [Int] {
        let composed = try await rig.fixture.build()
        var found: [Int] = []
        for x in xs { found.append(try await grayLevel(of: composed, at: second, x: (64 + x) / 128, y: (36 + y) / 72)) }
        return found
    }

    /// Kept or cut, for hard edges.
    private func kept(_ rig: Rig, at xs: [Double] = [-30, 0, 30, 55]) async throws -> [Bool] {
        let levels = try await levels(rig, at: xs)
        #expect(levels.allSatisfy { $0 < 12 || $0 > 243 }, "\(levels)")
        return levels.map { $0 > 127 }
    }

    /// Two squares that overlap in the middle: left of it only the first,
    /// right of it only the second, and further right neither.
    @Test(arguments: [
        (MaskCombining.add, [true, true, true, false]), (.subtract, [true, false, false, false]),
        (.intersect, [false, true, false, false]), (.difference, [true, false, true, false]),
    ])
    func eachModeCombinesWithWhatIsAbove(mode: MaskCombining, expected: [Bool]) async throws {
        var rig = try await Rig()
        defer { rig.fixture.cleanUp() }
        try rig.add(square(-40...10), .add)
        try rig.add(square(-10...40), mode)
        #expect(try await kept(rig) == expected)
    }

    @Test func aFirstSubtractStartsFromTheWholePicture() async throws {
        var rig = try await Rig()
        defer { rig.fixture.cleanUp() }
        try rig.add(square(-40...10), .subtract)
        #expect(try await kept(rig) == [false, false, true, true])
    }

    @Test func withNoPartsNothingIsCut() async throws {
        var rig = try await Rig()
        defer { rig.fixture.cleanUp() }
        #expect(try await kept(rig) == [true, true, true, true])
        // Nor with one that has no shape yet, which is left out.
        try rig.add(FreePath(), .add)
        #expect(try await kept(rig) == [true, true, true, true])
        try rig.add(square(-40...10), .add)
        #expect(try await kept(rig) == [true, true, false, false])
    }

    /// What is in a region counts only inside it.
    @Test func aRegionHoldsWhatIsInIt() async throws {
        var rig = try await Rig()
        defer { rig.fixture.cleanUp() }
        try rig.add(square(-40 ... -20), .add)
        let region = try rig.add(square(-10...40), .add)
        try rig.add(square(-60...10), .subtract, within: region)
        #expect(try await kept(rig) == [true, false, true, false])
    }

    @Test func halfAmountAppliesHalfOfAPart() async throws {
        var rig = try await Rig()
        defer { rig.fixture.cleanUp() }
        try rig.add(square(-40...40), .add)
        try rig.add(square(-10...40), .subtract) { $0.changeControl(.amount) { $0.number.value = ComponentValue(values: [50]) } }
        let found = try await levels(rig, at: [-30, 30])
        #expect(found[0] > 243)
        #expect(abs(found[1] - 128) < 14)
    }

    /// Greatest and least: the same feathered shape twice is that shape,
    /// and its difference with itself is nothing.
    @Test func aFeatheredShapeTwiceIsTheSameShape() async throws {
        func edge(_ modes: [MaskCombining]) async throws -> [Int] {
            var rig = try await Rig()
            defer { rig.fixture.cleanUp() }
            for mode in modes {
                try rig.add(square(-30...30), mode) { $0.changeControl(.maskFeather) { $0.number.value = ComponentValue(values: [16]) } }
            }
            return try await levels(rig, at: [24, 27, 30, 33, 36])
        }
        let once = try await edge([.add]), twice = try await edge([.add, .add]), gone = try await edge([.add, .difference])
        #expect(zip(once, twice).allSatisfy { abs($0 - $1) <= 2 })
        #expect(once[1] > once[3] + 40)
        #expect(gone.allSatisfy { $0 < 6 })
    }

    /// One part alone cuts as its effect does on its own.
    @Test func onePartCutsAsItsEffectDoes() async throws {
        var rig = try await Rig()
        defer { rig.fixture.cleanUp() }
        let part = try rig.add(square(-30...30), .add) { $0.changeControl(.maskFeather) { $0.number.value = ComponentValue(values: [12]) } }
        let places = [-34.0, -30, -26, 0, 26, 30, 34]
        let combined = try await levels(rig, at: places)
        rig.edit(part) { $0.part = nil }
        rig.fixture.project.removeEffect(rig.mask, fromClip: rig.clipID, in: rig.fixture.timelineID)
        let alone = try await levels(rig, at: places)
        #expect(zip(combined, alone).allSatisfy { abs($0 - $1) <= 2 }, "\(combined) \(alone)")
    }

    /// A package mask, and a key that finds the clip's gray, as parts; what
    /// a key takes away isn't taken by the shape added after it.
    @Test func keysAndPackageMasksCombine() async throws {
        var rig = try await Rig(luma: 40)
        defer { rig.fixture.cleanUp() }
        let id = rig.fixture.timelineID
        let lumaKey = try #require(EffectKind(rawValue: "lumaKey")), box = try #require(EffectKind(rawValue: "rectangleMask"))
        let level = try await levels(rig, at: [0])[0]
        #expect(level > 15)
        // Keys out dark: all of it, at a threshold over the clip's level.
        let added = rig.fixture.project.addMaskPart(lumaKey, .add, to: rig.mask, ofClip: rig.clipID, in: id)
        rig.edit(try #require(added)) { effect in
            for index in effect.controls.indices where effect.controls[index].kind.savedName == "lumaThreshold" {
                effect.controls[index].number.value = ComponentValue(values: [60])
            }
            // Its View is for judging it alone, and is ignored here.
            for index in effect.controls.indices where effect.controls[index].kind.savedName == "keyView" { effect.controls[index].choice = "matte" }
        }
        #expect(try await levels(rig, at: [0])[0] < 4)
        let shape = rig.fixture.project.addMaskPart(box, .add, to: rig.mask, ofClip: rig.clipID, in: id)
        rig.edit(try #require(shape)) { effect in
            for index in effect.controls.indices {
                switch effect.controls[index].kind.savedName {
                case "maskSize": effect.controls[index].number.value = ComponentValue(values: [40, 40])
                case "maskFeather": effect.controls[index].number.value = ComponentValue(values: [0])
                default: break
                }
            }
        }
        let found = try await levels(rig, at: [0, 40])
        #expect(abs(found[0] - level) <= 2)
        #expect(found[1] < 4)
    }

    @Test func aSubjectPartFollowsItsMatteAndWaitsForIt() async throws {
        var rig = try await Rig()
        let clip = try #require(rig.fixture.project.clipAndLayer(rig.clipID, in: rig.fixture.timelineID)?.clip)
        guard case .media(let asset) = clip.source else { throw CocoaError(.fileReadUnknown) }
        let url = try #require(rig.fixture.project.mediaClip(id: asset)?.url)
        defer {
            SubjectMaskStore.shared.remove(url)
            rig.fixture.cleanUp()
        }
        try rig.add(square(-10...40), .add)
        rig.fixture.project.addMaskPart(.subjectMask, .subtract, to: rig.mask, ofClip: rig.clipID, in: rig.fixture.timelineID)
        // No matte yet: left out.
        #expect(try await kept(rig) == [false, true, true, false])
        var values = [UInt8](repeating: 0, count: 128 * 72)
        for i in values.indices where i % 128 < 74 { values[i] = 255 }
        try SubjectMaskStore.shared.write(SubjectMatte(width: 128, height: 72, values: values), of: url, frame: 24)
        #expect(try await kept(rig) == [false, false, true, false])
    }

    @Test func expandAndKeepWorkOnTheWhole() async throws {
        var rig = try await Rig()
        defer { rig.fixture.cleanUp() }
        try rig.add(square(-40 ... -20), .add)
        try rig.add(square(10...20), .add)
        rig.edit(rig.mask) { $0.changeControl(.maskExpand) { $0.number.value = ComponentValue(values: [12]) } }
        #expect(try await kept(rig) == [true, true, true, false])
        rig.edit(rig.mask) { $0.changeControl(.maskKeep) { $0.choice = MaskKeep.outside.rawValue } }
        #expect(try await kept(rig) == [false, false, false, true])
    }

    /// Stacked masks made into one, and back, draw the same.
    @Test func combiningAStackDrawsTheSame() async throws {
        var rig = try await Rig()
        defer { rig.fixture.cleanUp() }
        let a = try rig.add(square(-40...10), .add), b = try rig.add(square(-10...40), .add)
        rig.edit(a) { $0.part = nil }
        rig.edit(b) { $0.part = nil }
        let id = rig.fixture.timelineID
        rig.fixture.project.removeEffect(rig.mask, fromClip: rig.clipID, in: id)
        let stacked = try await kept(rig)
        let made = rig.fixture.project.combineIntoMask([a, b], onClip: rig.clipID, in: id)
        #expect(made != nil)
        #expect(try await kept(rig) == stacked)
        #expect(stacked == [false, true, false, false])
    }

    /// Masks on either side of a Combined Mask whose parts add join it, and
    /// draw the same.
    @Test func looseMasksJoiningACombinedMaskDrawTheSame() async throws {
        var rig = try await Rig()
        defer { rig.fixture.cleanUp() }
        try rig.add(square(-40 ... -20), .add)
        try rig.add(square(10...60), .add)
        let id = rig.fixture.timelineID
        let before = try rig.add(square(-35...40), .add), after = try rig.add(square(-5...5), .add)
        rig.edit(before) { $0.part = nil }
        rig.edit(after) {
            $0.part = nil
            $0.changeControl(.maskKeep) { $0.choice = MaskKeep.outside.rawValue }
        }
        rig.fixture.project.editClip(rig.clipID, in: id) { clip in
            // One after the Combined Mask, one before it.
            if let index = clip.effects.index(of: after) { clip.effects.append(clip.effects.remove(at: index)) }
        }
        let places = [-38, -30, -10, 0, 20, 50] as [Double]
        let stacked = try await kept(rig, at: places)
        let made = rig.fixture.project.gatherMasks([before, rig.mask, after], onClip: rig.clipID, in: id)
        #expect(made?.isExact == true)
        #expect(try await kept(rig, at: places) == stacked)
        #expect(stacked == [false, true, false, false, true, false])
    }

    /// A mask of Intersects and Subtracts separated draws the same; an Add
    /// can't, and cuts as an Intersect.
    @Test(arguments: [MaskCombining.intersect, .subtract, .add])
    func separatedMasksCutOneAfterAnother(mode: MaskCombining) async throws {
        var rig = try await Rig()
        defer { rig.fixture.cleanUp() }
        try rig.add(square(-40...10), .add)
        try rig.add(square(-10...40), mode)
        let before = try await kept(rig), id = rig.fixture.timelineID
        let isExact = rig.fixture.project.separatesExactly(rig.mask, onClip: rig.clipID, in: id)
        #expect(isExact == (mode != .add))
        rig.fixture.project.separateMask(rig.mask, onClip: rig.clipID, in: id)
        #expect(try await kept(rig) == (isExact ? before : [false, true, false, false]))
    }

    /// A marquee dragged on a clip turned after its mask covers what it was
    /// dragged over on the screen.
    @Test func aMarqueeOnATurnedClipCoversWhereItWasDragged() async throws {
        var rig = try await Rig()
        defer { rig.fixture.cleanUp() }
        let id = rig.fixture.timelineID
        let turn = rig.fixture.project.addEffect(.transform, toClip: rig.clipID, in: id)
        rig.edit(try #require(turn)) { $0.changeControl(.rotation) { $0.number.value = ComponentValue(values: [35]) } }
        let layer = try #require(rig.fixture.project.clipAndLayer(rig.clipID, in: id)).layer
        let setting = PenTool.Setting(
            timelineID: id, time: second, selection: TimelineSelection(timelineID: id, layerID: layer.id, timelineClipID: rig.clipID),
            selectedEffectID: rig.mask
        )
        let aim = try TraceTool.aim(in: rig.fixture.project, setting).get()
        let marquee = try #require(TraceTool.Marquee(from: CGPoint(x: 64 - 26, y: 36 - 6), to: CGPoint(x: 64 + 26, y: 36 + 6), aim))
        rig.fixture.project = TraceTool.project(of: aim, drawing: marquee, .rectangle, timelineID: id)
        #expect(try await kept(rig, at: [-22, 0, 22, 32]) == [true, true, true, false])
        let beside = try await levels(rig, at: [-15, 0, 15], y: 12)
        #expect(beside.max() ?? 255 < 12)
    }

    /// A render made with one way of combining isn't played for another.
    @Test func everySettingIsInTheStep() throws {
        let mask = Effect(kind: .combinedMask)
        var part = Effect(kind: .pathMask)
        part.part = MaskPart(mask: mask.id)
        part.changeControl(.path) { $0.setPath(square(-10...10), at: .zero) }
        func text(_ change: (inout Effect) -> Void) -> String? {
            var changed = part
            change(&changed)
            return CombinedMaskStep(mask, among: [changed, mask], at: .zero, center: .zero)?.keyText { "\($0)" }
        }
        let base = text { _ in }
        #expect(base != nil)
        #expect(text { $0.part?.mode = .subtract } != base)
        #expect(text { $0.changeControl(.amount) { $0.number.value = ComponentValue(values: [40]) } } != base)
        #expect(text { $0.enabled = false } == nil)
    }
}
