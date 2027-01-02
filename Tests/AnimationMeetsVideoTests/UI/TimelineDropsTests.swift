import CoreMedia
import Foundation
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// What is put on the timeline by a drop, or added to it from the clip bin.
@MainActor
struct TimelineDropsTests {
    /// A project and a selection, held as the editor does.
    @MainActor
    private final class Held {
        var project = EditingProject.empty
        var selection: TimelineSelection?

        func drops(mutesSound: Bool = false) -> TimelineDrops {
            TimelineDrops(
                project: Binding { self.project } set: { self.project = $0 }, timelineID: project.rootTimelineID,
                selection: Binding { self.selection } set: { self.selection = $0 }, mutesSound: mutesSound,
                isShown: { true }, packageURL: nil, imports: nil, newObjects: NewObjects(), onError: { _ in }
            )
        }
    }

    private func frames(_ count: Int64) -> CMTime { CMTime(value: count, timescale: 24) }

    /// Clips of the bin go where the browser's do, are picked, and leave it.
    @Test func clipsOfTheBinGoAtThePlayheadOnTheBottomLayer() throws {
        let held = Held()
        let shot = MediaClip(
            name: "Shot", kind: .video, url: nil, duration: frames(240), frameRate: 24, colorSpace: .rec709, codecName: "Test", hasAudio: true
        )
        held.project.clips = [shot]
        let piece = MediaPiece(assetID: shot.id, start: .zero, end: frames(48))
        for _ in 0..<2 { _ = held.project.addPieces([piece], intoTimeline: held.project.rootTimelineID) }
        let layers = held.project.timelines[0].layers
        let binned = held.project.stow([piece])

        let layerID = held.drops(mutesSound: true).add(held.project.binPieces(binned), atPlayhead: frames(100), takingFromBin: binned)
        #expect(layerID == layers[1].id)
        let now = held.project.timelines[0].layers
        #expect(now.map(\.id) == layers.map(\.id) && now[0] == layers[0])
        let added = try #require(now[1].clips.last)
        #expect(now[1].clips.count == 2 && added.startOffset == frames(100) && added.soundMuted)
        #expect(held.selection == TimelineSelection(
            timelineID: held.project.rootTimelineID, layerID: now[1].id, timelineClipID: added.id
        ))
        #expect(held.project.clipBin.isEmpty)
    }
}
