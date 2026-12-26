import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Combined Mask's parts in the model (docs/mask-designer.md, "The
/// model"): they belong to their mask through every edit, and are saved
/// with it.
@Suite struct CombinedMaskTests {
    /// A shape clip whose stack ends in a Combined Mask with a Path Mask,
    /// a region holding a Luma Key, and an Ellipse Mask taken away.
    private struct Rig {
        var project: EditingProject
        let clipID: UUID
        let mask: UUID
        let path: UUID
        let region: UUID
        let key: UUID
        let ellipse: UUID

        init() throws {
            var made = EditingProject.empty
            let id = made.rootTimelineID
            let shape = made.addShapeLayer(.rectangle, to: id)
            let clip = try #require(shape).clipID
            made.addEffect(.transform, toClip: clip, in: id)
            let combined = made.addEffect(.combinedMask, toClip: clip, in: id)
            let mask = try #require(combined)
            func add(_ kind: EffectKind, _ mode: MaskCombining, within: UUID? = nil) throws -> UUID {
                let added = made.addMaskPart(kind, mode, to: mask, within: within, ofClip: clip, in: id)
                return try #require(added)
            }
            path = try add(.pathMask, .add)
            region = try add(try Self.kind("rectangleMask"), .add)
            key = try add(try Self.kind("lumaKey"), .intersect, within: region)
            ellipse = try add(try Self.kind("ellipseMask"), .subtract)
            self.mask = mask
            clipID = clip
            project = made
        }

        static func kind(_ name: String) throws -> EffectKind { try #require(EffectKind(rawValue: name)) }

        var timelineID: UUID { project.rootTimelineID }
        var clip: TimelineClip { project.clipAndLayer(clipID, in: timelineID)!.clip }
        func parts(of mask: UUID, within region: UUID? = nil) -> [UUID] { clip.effects.maskParts(of: mask, within: region).map(\.id) }
    }

    @Test func partsAreListedUnderTheirMaskAndNotInTheStack() throws {
        let rig = try Rig()
        #expect(rig.parts(of: rig.mask) == [rig.path, rig.region, rig.ellipse])
        #expect(rig.parts(of: rig.mask, within: rig.region) == [rig.key])
        #expect(rig.clip.stackEffects.map(\.kind) == [.transform, .combinedMask])
        // Just above it, a region's after it.
        let ids = Array(rig.clip.effects.map(\.id).suffix(5))
        #expect(ids == [rig.path, rig.region, rig.key, rig.ellipse, rig.mask])
        // Found as any effect is.
        #expect(rig.clip.effect(id: rig.key) != nil)
    }

    @Test func aCombinedMaskIsNotAPart() throws {
        var rig = try Rig()
        #expect(!EffectKind.combinedMask.canBeMaskPart)
        let mask = rig.project.addMaskPart(.combinedMask, to: rig.mask, ofClip: rig.clipID, in: rig.timelineID)
        #expect(mask == nil)
        let move = rig.project.addMaskPart(.transform, to: rig.mask, ofClip: rig.clipID, in: rig.timelineID)
        #expect(move == nil)
    }

    @Test func partsMoveWithTheirMask() throws {
        var rig = try Rig()
        rig.project.moveEffect(rig.mask, ofClip: rig.clipID, in: rig.timelineID, toIndex: 0)
        #expect(rig.clip.effects.prefix(5).map(\.id) == [rig.path, rig.region, rig.key, rig.ellipse, rig.mask])
    }

    @Test func deletingTheMaskOrARegionTakesWhatIsInIt() throws {
        var rig = try Rig()
        rig.project.removeEffect(rig.region, fromClip: rig.clipID, in: rig.timelineID)
        #expect(rig.clip.effect(id: rig.key) == nil)
        #expect(rig.parts(of: rig.mask) == [rig.path, rig.ellipse])
        rig.project.removeEffect(rig.mask, fromClip: rig.clipID, in: rig.timelineID)
        #expect(rig.clip.effects.allSatisfy { $0.part == nil && !$0.kind.canBeMaskPart })
    }

    /// A copy has parts of its own, regions and all, and the first is left
    /// as it was.
    @Test func duplicatingCopiesEveryPart() throws {
        var rig = try Rig()
        let before = rig.clip.effects
        let copied = rig.project.duplicateEffect(rig.mask, ofClip: rig.clipID, in: rig.timelineID)
        let copy = try #require(copied)
        try expectCopy(copy, of: rig.mask, in: rig.clip)
        for effect in before { #expect(rig.clip.effect(id: effect.id) == effect) }
    }

    @Test func duplicatingARegionCopiesWhatIsInIt() throws {
        var rig = try Rig()
        let copied = rig.project.duplicateEffect(rig.region, ofClip: rig.clipID, in: rig.timelineID)
        let copy = try #require(copied)
        #expect(rig.parts(of: rig.mask) == [rig.path, rig.region, copy, rig.ellipse])
        #expect(rig.parts(of: rig.mask, within: copy).count == 1)
        #expect(rig.parts(of: rig.mask, within: rig.region) == [rig.key])
    }

    @Test func pastingAndDuplicatingAClipKeepPartsTogether() throws {
        var rig = try Rig()
        let id = rig.timelineID
        let bundle = try #require(rig.project.bundle(ofEffects: [rig.mask], fromClip: rig.clipID, in: id))
        #expect(bundle.effects.count == 5)
        let added = rig.project.addShapeLayer(.ellipse, to: id)
        let other = try #require(added).clipID
        rig.project.paste(bundle, ontoClip: other, in: id)
        let pasted = try #require(rig.project.clipAndLayer(other, in: id)?.clip)
        try expectCopy(try #require(pasted.effects.last { $0.kind == .combinedMask }).id, of: rig.mask, in: pasted, like: rig.clip)
        let double = rig.clip.duplicated()
        try expectCopy(try #require(double.effects.last { $0.kind == .combinedMask }).id, of: rig.mask, in: double, like: rig.clip)
    }

    /// A part copied without its mask is an effect of its own.
    @Test func aPartPastedAloneIsAnEffect() throws {
        var rig = try Rig()
        let bundle = try #require(rig.project.bundle(ofEffects: [rig.ellipse], fromClip: rig.clipID, in: rig.timelineID))
        let pasted = rig.project.paste(bundle, ontoClip: rig.clipID, in: rig.timelineID)
        #expect(pasted.count == 1)
        #expect(rig.clip.effect(id: pasted[0])?.part == nil)
        #expect(rig.clip.stackEffects.map(\.id).contains(pasted[0]))
    }

    private func expectCopy(_ copy: UUID, of mask: UUID, in clip: TimelineClip, like: TimelineClip? = nil) throws {
        let source = like ?? clip
        func shape(_ clip: TimelineClip, _ mask: UUID) -> [String] {
            clip.effects.maskParts(of: mask).map { part in
                "\(part.kind.rawValue) \(part.part!.mode.rawValue) " + clip.effects.maskParts(of: mask, within: part.id).map(\.kind.rawValue).joined()
            }
        }
        #expect(copy != mask)
        #expect(shape(clip, copy) == shape(source, mask))
        #expect(shape(clip, copy).count == 3)
        let ours = Set(clip.effects.everyMaskPart(of: copy).map(\.id)), theirs = Set(source.effects.everyMaskPart(of: mask).map(\.id))
        #expect(ours.isDisjoint(with: theirs))
    }

    @Test func partsMoveInTheirListAndInAndOutOfRegions() throws {
        var rig = try Rig()
        let id = rig.timelineID
        rig.project.moveMaskPart(rig.ellipse, by: -2, ofClip: rig.clipID, in: id)
        #expect(rig.parts(of: rig.mask) == [rig.ellipse, rig.path, rig.region])
        rig.project.moveMaskPart(rig.ellipse, by: 1, ofClip: rig.clipID, in: id)
        #expect(rig.parts(of: rig.mask) == [rig.path, rig.ellipse, rig.region])
        rig.project.setRegion(rig.region, ofPart: rig.path, ofClip: rig.clipID, in: id)
        #expect(Set(rig.parts(of: rig.mask, within: rig.region)) == [rig.path, rig.key])
        // One level deep: neither a region within a region, nor within a
        // part that is in one.
        rig.project.setRegion(rig.ellipse, ofPart: rig.region, ofClip: rig.clipID, in: id)
        #expect(rig.parts(of: rig.mask, within: rig.ellipse).isEmpty)
        rig.project.setRegion(rig.path, ofPart: rig.ellipse, ofClip: rig.clipID, in: id)
        #expect(rig.parts(of: rig.mask, within: rig.path).isEmpty)
        rig.project.setRegion(nil, ofPart: rig.path, ofClip: rig.clipID, in: id)
        #expect(rig.parts(of: rig.mask, within: rig.region) == [rig.key])
    }

    @Test func masksNextToEachOtherCombineAndSeparate() throws {
        var project = EditingProject.empty
        let id = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: id)
        let clipID = try #require(added).clipID
        let firstMade = project.addEffect(.pathMask, toClip: clipID, in: id)
        let first = try #require(firstMade)
        let betweenMade = project.addEffect(.transform, toClip: clipID, in: id)
        let between = try #require(betweenMade)
        let secondMade = try project.addEffect(Rig.kind("ellipseMask"), toClip: clipID, in: id)
        let second = try #require(secondMade)
        #expect(!project.canCombineIntoMask([first, second], onClip: clipID, in: id))
        #expect(!project.canCombineIntoMask([first, between, second], onClip: clipID, in: id))
        project.removeEffect(between, fromClip: clipID, in: id)
        let before = project.clipAndLayer(clipID, in: id)?.clip.effects
        let combined = project.combineIntoMask([second, first], onClip: clipID, in: id)
        let mask = try #require(combined)
        let clip = try #require(project.clipAndLayer(clipID, in: id)?.clip)
        #expect(clip.effects.maskParts(of: mask).map(\.id) == [first, second])
        #expect(clip.effects.maskParts(of: mask).allSatisfy { $0.part?.mode == .intersect })
        #expect(project.canSeparateMask(mask, onClip: clipID, in: id))
        #expect(project.separatesExactly(mask, onClip: clipID, in: id))
        var adding = project
        adding.editEffect(second, ofClip: clipID, in: id) { $0.part?.mode = .add }
        #expect(!adding.separatesExactly(mask, onClip: clipID, in: id))
        project.separateMask(mask, onClip: clipID, in: id)
        #expect(project.clipAndLayer(clipID, in: id)?.clip.effects == before)
    }

    /// Separated, each part is a mask in the stack in the parts' order: a
    /// Subtract keeps its other side, and a region is a Combined Mask of its
    /// own, holding what was in it.
    @Test func everyPartBecomesAMaskOfItsOwn() throws {
        var rig = try Rig()
        let id = rig.timelineID
        rig.project.separateMask(rig.mask, onClip: rig.clipID, in: id)
        let effects = rig.clip.effects
        #expect(effects.first(id: rig.mask) == nil)
        #expect(effects.first(id: rig.path)?.part == nil)
        let ellipse = try #require(effects.first(id: rig.ellipse))
        #expect(ellipse.part == nil)
        #expect(ellipse.controls.first { $0.kind.savedName == "maskKeep" }?.choice == "outside")
        let region = try #require(effects.first(id: rig.region)?.part?.mask)
        #expect(rig.parts(of: region) == [rig.region])
        #expect(rig.parts(of: region, within: rig.region) == [rig.key])
        #expect(rig.clip.stackEffects.map(\.id).suffix(3) == [rig.path, region, rig.ellipse])
    }

    /// Split off, a part is beside its mask, on the side of its place, and
    /// an effect can go between them.
    @Test func aPartSplitOffLeavesRoomBetween() throws {
        var rig = try Rig()
        let id = rig.timelineID
        #expect(!rig.project.canSplitOffPart(rig.key, onClip: rig.clipID, in: id))
        let last = rig.project.splitOffPart(rig.ellipse, onClip: rig.clipID, in: id)
        #expect(last == rig.ellipse)
        let first = rig.project.splitOffPart(rig.path, onClip: rig.clipID, in: id)
        #expect(first == rig.path)
        #expect(rig.clip.stackEffects.map(\.id).suffix(3) == [rig.path, rig.mask, rig.ellipse])
        #expect(rig.parts(of: rig.mask) == [rig.region])
        // The last one stays: Separate is what undoes a mask.
        #expect(!rig.project.canSplitOffPart(rig.region, onClip: rig.clipID, in: id))
        let mask = try #require(rig.clip.effects.index(of: rig.mask))
        let made = rig.project.addEffect(.transform, toClip: rig.clipID, in: id, at: mask + 1)
        let between = try #require(made)
        #expect(rig.clip.stackEffects.map(\.id).suffix(4) == [rig.path, rig.mask, between, rig.ellipse])
    }

    /// What the whole mask did to its parts goes with one split off.
    @Test func theWholesSettingsGoWithAPart() throws {
        var rig = try Rig()
        let id = rig.timelineID
        rig.project.editEffect(rig.mask, ofClip: rig.clipID, in: id) {
            $0.changeControl(.maskFeather) { $0.number.value = ComponentValue(values: [20]) }
        }
        let made = rig.project.splitOffPart(rig.ellipse, onClip: rig.clipID, in: id)
        let own = try #require(made)
        #expect(own != rig.ellipse && own != rig.mask)
        #expect(rig.parts(of: own) == [rig.ellipse])
        #expect(rig.clip.effects.first(id: rig.ellipse)?.part?.mode == .subtract)
        #expect(rig.clip.effects.first(id: own)?.control(.maskFeather)?.values(at: .zero) == [20])
        #expect(!rig.project.separatesExactly(rig.mask, onClip: rig.clipID, in: id))
    }

    /// A part gives only alpha, so what Chroma Key did to color goes on
    /// after the mask.
    @Test func combiningAChromaKeyKeepsItsSpillSuppression() throws {
        var rig = try Rig()
        let id = rig.timelineID
        let added = try rig.project.addEffect(Rig.kind("chromaKey"), toClip: rig.clipID, in: id)
        let key = try #require(added)
        let made = rig.project.combineIntoMask([key], onClip: rig.clipID, in: id)
        let mask = try #require(made)
        let at = try #require(rig.clip.effects.index(of: mask))
        let despill = try #require(rig.clip.effects.dropFirst(at + 1).first)
        #expect(despill.kind.rawValue == "spillSuppressor")
        #expect(despill.control(.amount)?.values(at: .zero) == [50])
        #expect(!rig.clip.effects[at].isNoOp)
    }

    @Test func partsAreSavedWithTheirMask() async throws {
        let rig = try Rig()
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-mask-\(UUID().uuidString).amv")
        defer { try? FileManager.default.removeItem(at: folder) }
        try await ProjectStore.save(rig.project, to: folder)
        let read = try await ProjectStore.load(from: folder).project
        #expect(read.clipAndLayer(rig.clipID, in: rig.timelineID)?.clip.effects == rig.clip.effects)
    }

    /// A part whose package isn't installed stays a part, and is written
    /// back as one.
    @Test func aMissingPartIsKept() throws {
        var part = Effect.missing(
            MissingEffect(kind: "com.example.key", saved: .object(["kind": .string("com.example.key"), "controls": .array([])])), id: UUID(), enabled: true
        )
        let mask = UUID()
        part.part = MaskPart(mask: mask, mode: .subtract)
        let data = try JSONEncoder().encode(ProjectFile.EffectEntry(part))
        let read = try JSONDecoder().decode(ProjectFile.EffectEntry.self, from: data).effect
        #expect(read?.part == part.part)
        #expect(read?.missing?.kind == "com.example.key")
    }

    @Test func viewAndSoloAreOnlyTheViewers() throws {
        let rig = try Rig()
        let id = rig.timelineID
        #expect(rig.project.viewingMask(rig.mask, as: .result, solo: nil, ofClip: rig.clipID, in: id) == rig.project)
        let shown = rig.project.viewingMask(rig.mask, as: .matte, solo: rig.region, ofClip: rig.clipID, in: id)
        let clip = try #require(shown.clipAndLayer(rig.clipID, in: id)?.clip)
        #expect(clip.effect(id: rig.mask)?.maskView == .matte)
        let on = clip.effects.everyMaskPart(of: rig.mask).filter(\.enabled).map(\.id)
        #expect(on == [rig.region, rig.key])
    }

    // MARK: Frame by frame

    private func time(_ frame: Int64) -> CMTime { CMTime(value: frame, timescale: 24) }

    @Test func aPartCanCountOnOneDrawingAlone() throws {
        var rig = try Rig()
        rig.project.countPart(rig.path, onlyFrom: time(6), to: time(9), ofClip: rig.clipID, in: rig.timelineID)
        let control = rig.clip.effect(id: rig.path)?.control(.amount)
        let amount = try #require(control)
        let shown = [0, 5, 6, 8, 9, 30].map { amount.values(at: time($0)).first ?? -1 }
        #expect(shown == [0, 0, 100, 100, 0, 0])
    }

    /// Moved to another drawing, a part counts there alone.
    @Test func onlyHereAgainReplacesTheDrawingItCountedOn() throws {
        var rig = try Rig()
        rig.project.countPart(rig.path, onlyFrom: time(6), to: time(9), ofClip: rig.clipID, in: rig.timelineID)
        rig.project.countPart(rig.path, onlyFrom: time(12), to: nil, ofClip: rig.clipID, in: rig.timelineID)
        let control = rig.clip.effect(id: rig.path)?.control(.amount)
        let amount = try #require(control)
        let shown = [0, 6, 11, 12, 30].map { amount.values(at: time($0)).first ?? -1 }
        #expect(shown == [0, 0, 0, 100, 100])
    }

    @Test func aRedrawnShapeHoldsUntilTheNextUnlessItBlends() throws {
        var rig = try Rig()
        let id = rig.timelineID
        func center(_ frame: Int64) throws -> Double {
            let effect = try #require(rig.clip.effect(id: rig.region))
            let control = try #require(effect.controls.first { $0.kind.savedName == "maskCenter" })
            return control.values(at: time(frame))[0]
        }
        rig.project.redrawShape(of: rig.region, at: time(10), ofClip: rig.clipID, in: id)
        rig.project.editEffect(rig.region, ofClip: rig.clipID, in: id) { effect in
            for index in effect.controls.indices where effect.controls[index].kind.savedName == "maskCenter" {
                effect.controls[index].setComponent(0, to: 100, at: time(10))
            }
        }
        #expect(try [0, 5, 9, 10, 20].map(center) == [0, 0, 0, 100, 100])
        let feather = rig.clip.effect(id: rig.region)?.controls.first { $0.kind.savedName == "maskFeather" }
        #expect(feather?.isAnimated == false)

        #expect(rig.clip.effect(id: rig.region)?.shapeBlendsToNext(at: time(5)) == false)
        #expect(rig.clip.effect(id: rig.region)?.shapeBlendsToNext(at: time(10)) == nil)
        rig.project.setShape(of: rig.region, blendsToNext: true, at: time(5), ofClip: rig.clipID, in: id)
        #expect(rig.clip.effect(id: rig.region)?.shapeBlendsToNext(at: time(5)) == true)
        #expect(try abs(center(5) - 50) < 1)
        rig.project.setShape(of: rig.region, blendsToNext: false, at: time(5), ofClip: rig.clipID, in: id)
        #expect(try center(5) == 0)
    }

    /// A key has no shape to redraw.
    @Test func onlyADrawnMaskHasAShape() throws {
        var rig = try Rig()
        let before = rig.project
        rig.project.redrawShape(of: rig.key, at: time(10), ofClip: rig.clipID, in: rig.timelineID)
        #expect(rig.project == before)
    }
}
