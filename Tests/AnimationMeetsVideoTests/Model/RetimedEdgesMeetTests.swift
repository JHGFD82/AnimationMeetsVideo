import CoreMedia
import Testing
@testable import AnimationMeetsVideo

/// A retimed clip's ends stay on the timeline's frames whatever is done to
/// it, so the next clip can meet it. An end a hair past a frame sent the
/// next clip to the frame after, a gap of one frame that couldn't be
/// closed.
@Suite struct RetimedEdgesMeetTests {
    enum Edit: String, CaseIterable {
        case speed, ramp, retimeEnd, retimeStart, trimEnd, trimStart, slip, split
    }

    static let rates: [Double] = [23.98, 24, 25, 29.97, 30, 59.94, 60]

    private static func project(rate: Double) -> (project: EditingProject, footage: MediaClip) {
        let footage = MediaClip(
            name: "Footage", kind: .video, url: nil, duration: CMTime(value: 4000, timescale: 1),
            frameRate: 23.976, colorSpace: .rec709, codecName: "ProRes 422"
        )
        var project = EditingProject.empty
        project.addMedia(footage)
        project.timelines[0].frameRate = rate
        return (project, footage)
    }

    private static func apply(_ edit: Edit, to clip: TimelineClip, in project: inout EditingProject, layer: UUID, using random: inout SeededGenerator) {
        let tl = project.rootTimelineID
        let frame = project.timelines[0].frameDuration
        func edge(_ from: CMTime, _ random: inout SeededGenerator) -> CMTime {
            CMTimeAdd(from, CMTimeMultiply(frame, multiplier: Int32.random(in: -20...20, using: &random)))
        }
        switch edit {
        case .speed:
            let speed = Double.random(in: 20...400, using: &random)
            project.editTime(ofClip: clip.id, in: tl, layer: layer) { $0.speed = AnimatedValue(Bool.random(using: &random) ? speed : -speed.rounded()) }
        case .ramp:
            let a = CMTimeAdd(clip.trimStart, CMTimeMultiplyByRatio(clip.trimmedDuration, multiplier: 1, divisor: 4))
            let b = CMTimeAdd(clip.trimStart, CMTimeMultiplyByRatio(clip.trimmedDuration, multiplier: 2, divisor: 3))
            let sign: Double = Int.random(in: 0..<3, using: &random) == 0 ? -1 : 1
            let from = sign * Double.random(in: 5...600, using: &random), to = sign * Double.random(in: 5...600, using: &random)
            project.editTime(ofClip: clip.id, in: tl, layer: layer) {
                $0.speed = AnimatedValue(from, keyframes: [Keyframe(time: a, value: from), Keyframe(time: b, value: to)])
            }
        case .retimeEnd:
            project.retimeClip(clip.id, in: tl, layer: layer, edge: .trailing, to: edge(clip.endOffset, &random))
        case .retimeStart:
            project.retimeClip(clip.id, in: tl, layer: layer, edge: .leading, to: edge(clip.startOffset, &random))
        case .trimEnd:
            project.trimClipEnd(clip.id, in: tl, layer: layer, to: clip.sourceTime(atTimelineTime: edge(clip.endOffset, &random)))
        case .trimStart:
            project.trimClipStart(clip.id, in: tl, layer: layer, to: clip.sourceTime(atTimelineTime: edge(clip.startOffset, &random)))
        case .slip:
            project.slipClip(clip.id, in: tl, layer: layer, by: edge(.zero, &random))
        case .split:
            let frames = Int32((clip.placedDuration.seconds / frame.seconds).rounded())
            guard frames > 4 else { return }
            let at = CMTimeAdd(clip.startOffset, CMTimeMultiply(frame, multiplier: Int32.random(in: 2...(frames - 2), using: &random)))
            project.split(clip.id, in: tl, layer: layer, atTimelineTime: at)
        }
    }

    /// Random edits one after another, from trims on the source's frames
    /// and from ones saved in nanoseconds.
    @Test(arguments: rates) func everyEditLeavesBothEndsOnFrames(rate: Double) throws {
        var random = SeededGenerator(state: UInt64(rate * 100))
        var missed: [String: Int] = [:]
        for run in 0..<300 {
            var (project, footage) = Self.project(rate: rate)
            let timeline = project.timelines[0]
            let frame = timeline.frameDuration
            let inPoint = Int64.random(in: 10_000...60_000, using: &random), count = Int64.random(in: 48...200, using: &random)
            var trim = (CMTime(value: 1001 * inPoint, timescale: 24000), CMTime(value: 1001 * (inPoint + count), timescale: 24000))
            if run % 3 == 0 {
                trim.0 = CMTimeConvertScale(trim.0, timescale: 1_000_000_000, method: .default)
                trim.1 = CMTimeConvertScale(trim.1, timescale: 1_000_000_000, method: .default)
            }
            let start = CMTimeMultiply(frame, multiplier: Int32.random(in: 200...5000, using: &random))
            let placed = TimelineClip(source: .media(footage.id), startOffset: start, trimStart: trim.0, trimEnd: trim.1)
            let layer = TimelineLayer(customName: nil, kind: .video, clips: [project.coveringWholeFrames(placed, in: timeline)])
            project.timelines[0].layers = [layer]
            for _ in 0..<6 {
                let clip = try #require(project.timelines[0].layers[0].clips.randomElement(using: &random))
                let edit = Edit.allCases.randomElement(using: &random)!
                let before = project
                Self.apply(edit, to: clip, in: &project, layer: layer.id, using: &random)
                let off = project.timelines[0].layers[0].clips.filter { clip in
                    [clip.startOffset, clip.endOffset].contains { CMTimeCompare($0, timeline.frameAligned($0, .nearest)) != 0 }
                }
                if !off.isEmpty {
                    missed[edit.rawValue, default: 0] += 1
                    project = before
                }
            }
        }
        #expect(missed.isEmpty, "ends off their frames, by edit: \(missed)")
    }

    /// The gap as it was seen: the next clip dropped against a retimed
    /// one's end meets it, with nothing pushed along.
    @Test(arguments: rates) func theNextClipMeetsARetimedOne(rate: Double) throws {
        for speed in [33.1, 68.98989898989899, 73.2, 146.42857142856965, 199.99999999999574, -49.99999999999915] {
            var (project, footage) = Self.project(rate: rate)
            let frame = project.timelines[0].frameDuration
            func frames(_ count: Int32) -> CMTime { CMTimeMultiply(frame, multiplier: count) }
            let placed = TimelineClip(
                source: .media(footage.id), startOffset: frames(419),
                trimStart: CMTime(value: 179_095_583_333, timescale: 1_000_000_000),
                trimEnd: CMTime(value: 183_366_687_500, timescale: 1_000_000_000)
            )
            let next = TimelineClip(source: .media(footage.id), startOffset: frames(2000), trimStart: .zero, trimEnd: frames(10))
            let layer = TimelineLayer(customName: nil, kind: .video, clips: [placed, next])
            project.timelines[0].layers = [layer]
            let tl = project.rootTimelineID
            project.editTime(ofClip: placed.id, in: tl, layer: layer.id) { $0.speed = AnimatedValue(speed) }
            let retimed = try #require(project.timelines[0].layers[0].clips.first(id: placed.id))
            let cut = project.timelines[0].frameAligned(CMTimeAdd(retimed.startOffset, frames(12)), .nearest)
            project.trimClipEnd(placed.id, in: tl, layer: layer.id, to: retimed.sourceTime(atTimelineTime: cut))
            let end = try #require(project.timelines[0].layers[0].clips.first(id: placed.id)?.endOffset)
            let move = try #require(project.resolvedMove(ofMoving: next.id, in: tl, layer: layer.id, to: end))
            #expect(CMTimeCompare(end, cut) == 0, "\(speed)%")
            #expect(CMTimeCompare(move.start, cut) == 0, "\(speed)%")
        }
    }
}
