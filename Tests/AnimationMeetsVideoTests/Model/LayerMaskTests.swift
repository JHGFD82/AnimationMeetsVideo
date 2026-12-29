import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Which layer masks which (docs/layer-masks.md).
@Suite struct LayerMaskTests {
    /// Video layers named A, B, C… from the top, each with a Solid.
    private struct Stack {
        var project = EditingProject.empty
        var t: UUID { project.rootTimelineID }
        var timeline: Timeline { project.timeline(id: t)! }

        init(_ names: String) {
            project.updateTimeline(project.rootTimelineID) { $0.layers = [] }
            for name in names.reversed() {
                let added = project.addShapeLayer(.solid, to: project.rootTimelineID)!
                project.renameLayer(added.layerID, in: project.rootTimelineID, to: String(name))
            }
        }

        func id(_ name: String) -> UUID { timeline.layers.first { $0.customName == name }!.id }
        func mask(of name: String) -> String? { timeline.maskLayer(of: id(name))?.customName }
        mutating func mask(_ name: String, by other: String?) {
            project.setMaskSource(other.map { .layer(id($0)) } ?? .above, ofLayer: id(name), in: t)
        }
        var order: String { timeline.layers.compactMap(\.customName).joined() }
    }

    @Test func layerAboveIsWhicheverVideoLayerIsAboveNow() throws {
        var stack = Stack("ABC")
        stack.mask("C", by: nil)
        #expect(stack.mask(of: "C") == "B")
        // An audio layer in between is passed over.
        stack.project.updateTimeline(stack.t) { $0.layers.insert(TimelineLayer(customName: "S", kind: .sound, clips: []), at: 2) }
        #expect(stack.order == "ABSC" && stack.mask(of: "C") == "B")
        stack.project.moveLayer(stack.id("A"), in: stack.t, toPositionInKind: 1)
        #expect(stack.order == "BSAC" && stack.mask(of: "C") == "A")
        // A layer added in between masks it now.
        stack.project.updateTimeline(stack.t) { $0.layers.insert(TimelineLayer(customName: "N", kind: .video, clips: []), at: 3) }
        #expect(stack.mask(of: "C") == "N")
        // At the top there is none, and it isn't offered.
        stack.project.moveLayer(stack.id("C"), in: stack.t, toPositionInKind: 0)
        #expect(stack.mask(of: "C") == nil && stack.timeline.maskAbove(stack.id("C")) == nil)
    }

    @Test func aMaskByNameStaysWithItsLayerUntilThatIsDeleted() throws {
        var stack = Stack("ABC")
        stack.mask("C", by: "A")
        stack.project.moveLayer(stack.id("A"), in: stack.t, toPositionInKind: 2)
        #expect(stack.order == "BCA" && stack.mask(of: "C") == "A")
        #expect(stack.timeline.maskLayerIDs == [stack.id("A")] && stack.timeline.isOnlyMask(stack.timeline.layers[2]))
        stack.project.setShowsAsMask(true, ofLayer: stack.id("A"), in: stack.t)
        #expect(!stack.timeline.isOnlyMask(stack.timeline.layers[2]))
        stack.project.deleteLayer(stack.id("A"), in: stack.t)
        #expect(stack.timeline.layers.allSatisfy { $0.mask == nil })
    }

    @Test func circlesAreNotOfferedOrMade() throws {
        var stack = Stack("ABC")
        stack.mask("A", by: "B")
        stack.mask("B", by: "C")
        #expect(stack.timeline.maskOptions(for: stack.id("C")).isEmpty)
        #expect(stack.timeline.maskAbove(stack.id("C")) == nil)
        stack.mask("C", by: "A")
        stack.mask("C", by: nil)
        #expect(stack.timeline.layer(id: stack.id("C"))?.mask == nil)
        #expect(stack.timeline.maskOptions(for: stack.id("A")).map(\.customName) == ["B", "C"])
        #expect(stack.timeline.layerMaskingItself == nil)
    }

    @Test func movingALayerIntoACircleKeepsTheMaskItHad() throws {
        // P is cut by Q, and Q by the layer above it, R. With P moved to
        // just above Q, Layer Above would have P and Q mask each other.
        for move in 0..<3 {
            var stack = Stack("PRQ")
            stack.mask("P", by: "Q")
            stack.mask("Q", by: nil)
            let moved = stack.id("P")
            switch move {
            case 0: stack.project.moveLayer(stack.id("P"), in: stack.t, toPositionInKind: 1)
            case 1: stack.project.updateTimeline(stack.t) { $0.moveLayer(moved, by: 1) }
            default: stack.project.moveLayer(stack.id("P"), in: stack.t, toIndex: 1)
            }
            #expect(stack.order == "RPQ" && stack.mask(of: "Q") == "R" && stack.mask(of: "P") == "Q")
            #expect(stack.timeline.layerMaskingItself == nil)
        }
        // With R deleted there is nothing to keep.
        var stack = Stack("PRQ")
        stack.mask("P", by: "Q")
        stack.mask("Q", by: nil)
        stack.project.deleteLayer(stack.id("R"), in: stack.t)
        #expect(stack.mask(of: "Q") == nil && stack.mask(of: "P") == "Q")
    }

    @Test func aPlainlyOpaqueMaskStartsOnLumaAndAnyOtherOnAlpha() throws {
        func mode(_ change: (inout TimelineClip) -> Void) -> MatteMode? {
            var stack = Stack("AB")
            let clip = stack.timeline.layers[0].clips[0].id
            stack.project.editClip(clip, in: stack.t, change)
            stack.mask("B", by: nil)
            return stack.timeline.layers[1].mask?.mode
        }
        #expect(mode { _ in } == .luma)
        #expect(mode { $0.effects[0].changeControl(.solidColor) { $0.number.value.values[3] = 0.5 } } == .alpha)
        #expect(mode { $0.effects[0].changeControl(.shapeSize) { $0.number.value.values = [100, 100] } } == .alpha)
        #expect(mode { $0.effects.append(Effect(kind: .transform)) } == .alpha)
        #expect(mode { $0.effects[0].enabled = false } == .alpha)
        // A mode picked stays when the mask is changed.
        var stack = Stack("ABC")
        stack.mask("C", by: "A")
        stack.project.updateLayer(stack.id("C"), in: stack.t) { $0.mask?.mode = .invertedLuma }
        stack.mask("C", by: "B")
        #expect(stack.timeline.layers[2].mask?.mode == .invertedLuma)
    }

    @Test func copiesKeepTheirMasks() throws {
        var stack = Stack("ABC")
        stack.mask("C", by: nil)
        stack.mask("B", by: "A")
        let made = stack.project.duplicateTimeline(stack.t)
        let copyID = try #require(made)
        let copy = try #require(stack.project.timeline(id: copyID))
        #expect(copy.maskLayer(of: copy.layers[2].id)?.id == copy.layers[1].id)
        #expect(copy.maskLayer(of: copy.layers[1].id)?.id == copy.layers[0].id)
        #expect(copy.layers[1].mask?.source == .layer(copy.layers[0].id))

        // A copy of a layer is cut by what cuts it, not by the layer copied.
        let added = stack.project.duplicateLayer(stack.id("C"), in: stack.t)
        let layerCopy = try #require(added)
        #expect(stack.timeline.maskLayer(of: layerCopy)?.customName == "B")
    }

    @Test func nestedClipsKeepMasksThatComeWithThem() throws {
        var stack = Stack("ABC")
        stack.mask("C", by: nil)
        func clip(_ name: String) -> UUID { stack.timeline.layer(id: stack.id(name))!.clips[0].id }
        var together = stack.project
        let made = together.nestClips([clip("B"), clip("C")], in: stack.t, named: "N")
        let nestedID = try #require(made).timelineID
        let nested = try #require(together.timeline(id: nestedID))
        #expect(nested.maskLayer(of: nested.layers[1].id)?.id == nested.layers[0].id)
        // A is above C once B is left behind, but never masked it.
        var apart = stack.project
        let other = apart.nestClips([clip("A"), clip("C")], in: stack.t, named: "N")
        let apartID = try #require(other).timelineID
        let left = try #require(apart.timeline(id: apartID))
        // B comes blank, which as C's mask would hide it.
        #expect(left.layers.map(\.clips.count) == [1, 0, 1] && left.layers.allSatisfy { $0.mask == nil })
        // The mask and what it cut both went inside, so neither's layer,
        // still a mask and cut by it, can take the clip.
        #expect(together.timeline(id: stack.t)?.layers.map(\.clips.count) == [1, 1, 0, 0])
        #expect(together.timeline(id: stack.t)?.layers[1].id == made?.layerID)
    }

    @Test func gapsAreWhereTheMaskHasNoClipOverTheLayers() throws {
        var stack = Stack("AB")
        let second = CMTime(value: 1, timescale: 1)
        stack.mask("B", by: nil)
        #expect(stack.timeline.maskGaps(of: stack.timeline.layers[1]).isEmpty)
        stack.project.editClip(stack.timeline.layers[0].clips[0].id, in: stack.t) { clip in
            clip.startOffset = second
            clip.trimEnd = second
        }
        let end = stack.timeline.layers[1].clips[0].endOffset
        #expect(stack.timeline.maskGaps(of: stack.timeline.layers[1]) == [
            CMTimeRange(start: .zero, end: second), CMTimeRange(start: CMTimeAdd(second, second), end: end),
        ])
        let summary = LayerMaskSummary(of: stack.timeline.layers[1], in: stack.timeline, project: stack.project)
        #expect(summary.gapText(at: .zero) == "A has no clip here, so this layer is gone")
        #expect(summary.gapText(at: second) == nil)
        // Hidden, the mask cuts nothing, so there are no gaps to tell of.
        stack.project.setLayerHidden(true, stack.id("A"), in: stack.t)
        #expect(stack.timeline.maskGaps(of: stack.timeline.layers[1]).isEmpty)
    }

    @Test func theHeaderSaysWhatMasksAndWhatThatDoes() throws {
        var stack = Stack("ABC")
        stack.mask("C", by: nil)
        stack.mask("B", by: "A")
        stack.project.updateLayer(stack.id("B"), in: stack.t) { $0.mask?.mode = .invertedAlpha }
        stack.project.editClip(stack.timeline.layers[1].clips[0].id, in: stack.t) { $0.effects.append(Effect(kind: .blending)) }
        func summary(_ index: Int) -> LayerMaskSummary {
            LayerMaskSummary(of: stack.timeline.layers[index], in: stack.timeline, project: stack.project)
        }
        #expect(summary(0).maskedByText == nil && summary(0).masksText == "Masks B. It isn\u{2019}t drawn itself")
        #expect(summary(1).maskedByText == "Masked by A (Inverted Alpha)")
        #expect(summary(1).masksText?.contains("Blending has nothing below it") == true)
        #expect(summary(2).maskedByText == "Masked by B, the layer above (Luma)" && summary(2).masksText == nil)
        #expect(summary(0).choices.isEmpty && summary(2).choices.map(\.name) == ["A", "B"])
        stack.project.setLayerHidden(true, stack.id("A"), in: stack.t)
        #expect(summary(1).maskedByText?.contains("hidden") == true)
    }

    @Test func masksSaveAndLoadAndOneInACircleIsRefused() async throws {
        let package = FileManager.default.temporaryDirectory.appending(path: "amv-masks-\(UUID().uuidString).amv", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: package) }
        var stack = Stack("ABC")
        stack.mask("C", by: nil)
        stack.mask("B", by: "A")
        stack.project.updateLayer(stack.id("B"), in: stack.t) { layer in
            layer.mask?.mode = .invertedLuma
            layer.showsAsMask = true
        }
        try await ProjectStore.save(stack.project, to: package)
        #expect(try await ProjectStore.load(from: package).project.timelines == stack.project.timelines)

        let last = stack.id("C")
        stack.project.updateLayer(stack.id("A"), in: stack.t) { $0.mask = LayerMask(source: .layer(last), mode: .alpha) }
        try await ProjectStore.save(stack.project, to: package)
        do {
            _ = try await ProjectStore.load(from: package)
            Issue.record("A layer masking itself was loaded.")
        } catch ProjectStoreError.invalidFile(let detail) {
            #expect(detail.contains("\u{201C}A\u{201D}") && detail.contains("masks itself"))
        }
    }

    @Test func undoNamesTheChange() throws {
        var stack = Stack("AB")
        let plain = stack.project
        stack.mask("B", by: nil)
        #expect(ProjectChange.step(from: plain, to: stack.project)?.name == "Mask \u{201C}B\u{201D}")
    }
}
