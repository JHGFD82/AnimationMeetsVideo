import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Which clips' keyframes a timeline parameter row shows.
@MainActor
@Suite struct ParameterLaneMarksTests {
    /// A keyframe on a clip's end and one on the next clip's first frame are
    /// at one time: the row has the one of the clip playing there.
    @Test func aRowHasTheNextClipsKeyframeWhereTwoMeet() throws {
        var project = EditingProject.empty
        let id = project.rootTimelineID
        var clips: [TimelineClip] = []
        for start in [Int64(0), 2] {
            let added = project.addShapeLayer(.rectangle, to: id, duration: CMTime(value: 2, timescale: 1))
            let shape = try #require(added)
            let made = project.addEffect(.transform, toClip: shape.clipID, in: id)
            let transform = try #require(made)
            project.editClip(shape.clipID, in: id) { clip in
                clip.startOffset = CMTime(value: start, timescale: 1)
                let e = clip.effects.index(of: transform)!
                clip.effects[e].controls[0].number = AnimatedValue(ComponentValue(values: [0, 0]), keyframes: [0, 2].map {
                    Keyframe(time: CMTime(value: $0, timescale: 1), value: ComponentValue(values: [Double($0), 0]))
                })
            }
            clips.append(try #require(project.clipAndLayer(shape.clipID, in: id)?.clip))
        }
        let key = ParameterRowKey(effectKind: .transform, ordinal: 0, control: .position)
        for order in [clips, clips.reversed()] {
            let row = ParameterLaneMarks(key, of: order, frame: CMTime(value: 1, timescale: 24))
            #expect(row.marks.map(\.time.seconds) == [0, 2, 4])
            #expect(row.places[CMTime(value: 2, timescale: 1)]?.clip.id == clips[1].id)
        }
    }
}
