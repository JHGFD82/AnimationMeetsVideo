import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// What is said when a layer is deleted with clips that may be out of sight.
@MainActor
@Suite struct LayerDeletionNoteTests {
    @Test func aLayerWithSeveralClipsSaysHowManyWent() {
        func clip(at start: Int64) -> TimelineClip {
            TimelineClip(source: .graphic, startOffset: CMTime(value: start, timescale: 1), trimStart: .zero, trimEnd: CMTime(value: 2, timescale: 1))
        }
        var layer = TimelineLayer(kind: .video, clips: [])
        #expect(TimelineView.noteOfDeleting(layer, name: "Video 1") == nil)
        layer.clips = [clip(at: 0)]
        #expect(TimelineView.noteOfDeleting(layer, name: "Video 1") == nil)
        layer.clips.append(clip(at: 60))
        let note = TimelineView.noteOfDeleting(layer, name: "Video 1")
        #expect(note == "\u{201C}Video 1\u{201D} was deleted with its 2 clips. Undo brings them back.")
    }
}
