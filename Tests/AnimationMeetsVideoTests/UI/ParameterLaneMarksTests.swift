import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Which clips' keyframes a timeline parameter row shows.
@MainActor
@Suite struct ParameterLaneMarksTests {
    /// A keyframe on a clip's end and one on the next clip's first frame are
    /// at one time: the row has both, each half a diamond.
    @Test func aRowHasBothClipsKeyframesWhereTwoMeet() throws {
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
            let row = ParameterLaneMarks(key, of: order, frame: CMTime(value: 1, timescale: 24)) { $0.id == clips[0].id ? "A" : "B" }
            #expect(row.marks.map(\.time.seconds) == [0, 2, 2, 4])
            #expect(row.marks.map(\.half) == [nil, .ending, .starting, nil])
            #expect(row.marks.map(\.place) == [nil, "end of A", "start of B", nil])
            let owners = row.marks.map { row.places[$0.id] }
            #expect(owners.map { $0?.clip.id } == [clips[0].id, clips[0].id, clips[1].id, clips[1].id])
            #expect(owners.map { $0?.source.seconds } == [0, 2, 0, 2])
        }
        // With only one of the clips on the row, its keyframe is whole.
        let alone = ParameterLaneMarks(key, of: [clips[0]], frame: CMTime(value: 1, timescale: 24)) { _ in "" }
        #expect(alone.marks.map(\.half) == [nil, nil])
    }
}
