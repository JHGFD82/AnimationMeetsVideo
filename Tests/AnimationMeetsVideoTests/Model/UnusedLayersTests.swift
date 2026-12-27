import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Remove Unused Layers (docs/timeline.md): one area's empty layers, but
/// for those the picture goes by.
@Suite struct UnusedLayersTests {
    private func layer(_ kind: LayerKind, clips: Int = 0) -> TimelineLayer {
        TimelineLayer(customName: nil, kind: kind, clips: (0..<clips).map { index in
            TimelineClip(
                source: .graphic, startOffset: CMTime(value: CMTimeValue(index), timescale: 1), trimStart: .zero, trimEnd: CMTime(value: 1, timescale: 1)
            )
        })
    }

    private func project(_ layers: [TimelineLayer]) -> EditingProject {
        var project = EditingProject.empty
        project.updateTimeline(project.rootTimelineID) { $0.layers = layers }
        return project
    }

    private func layerIDs(_ project: EditingProject) -> [UUID] {
        project.timeline(id: project.rootTimelineID)?.layers.map(\.id) ?? []
    }

    @Test func removesOnlyTheEmptyLayersOfItsArea() {
        let layers = [layer(.video), layer(.video, clips: 1), layer(.video), layer(.sound), layer(.sound, clips: 2)]
        var project = project(layers)
        project.removeUnusedLayers(.video, in: project.rootTimelineID)
        #expect(layerIDs(project) == [layers[1].id, layers[3].id, layers[4].id])
        project.removeUnusedLayers(.sound, in: project.rootTimelineID)
        #expect(layerIDs(project) == [layers[1].id, layers[4].id])
        let count = project.editCount
        project.removeUnusedLayers(.sound, in: project.rootTimelineID)
        #expect(project.editCount == count)
    }

    @Test func keepsAnEmptyLayerThatMasksAnother() {
        let mask = layer(.video)
        var masked = layer(.video, clips: 1)
        masked.mask = LayerMask(source: .layer(mask.id))
        let spare = layer(.video)
        var project = project([spare, mask, masked])
        project.removeUnusedLayers(.video, in: project.rootTimelineID)
        #expect(layerIDs(project) == [mask.id, masked.id])
    }

    @Test func keepsAnEmptyLayerAnAdjustmentClipReachesDownTo() {
        let reached = layer(.video)
        var above = layer(.video, clips: 1)
        above.clips[0].reach = reached.id
        var project = project([above, layer(.video), reached])
        project.removeUnusedLayers(.video, in: project.rootTimelineID)
        #expect(layerIDs(project) == [above.id, reached.id])
    }

    @Test func undoNamesIt() {
        let before = project([layer(.video), layer(.video), layer(.video, clips: 1)])
        var after = before
        after.removeUnusedLayers(.video, in: after.rootTimelineID)
        #expect(ProjectChange.step(from: before, to: after)?.name == "Remove Unused Layers")
    }
}
