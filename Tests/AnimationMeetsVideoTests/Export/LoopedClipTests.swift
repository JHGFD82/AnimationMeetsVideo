import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Looped clips of numbered footage, of a nested timeline and of a pattern,
/// so that each frame says which frame of its source it shows.
enum NumberedLoop {
    enum Source: String, Sendable { case footage, timeline, pattern }

    /// Times are in frames of 24 a second, of the clip's source.
    struct Case: Sendable, CustomTestStringConvertible {
        var source: Source
        var speed = 100.0
        /// Where the clip starts: before the part repeated, at its start or
        /// partway through an iteration.
        var from: Int64 = 5
        var start: Int64 = 5
        var length: Int64 = 7
        var rate = 24.0
        /// Played by another looped clip, of the timeline it is on.
        var isNested = false

        var loop: ClipLoop { ClipLoop(start: NumberedLoop.frames(start), length: NumberedLoop.frames(length)) }

        var testDescription: String {
            "\(source.rawValue) \(start)+\(length) at \(speed)% from \(from) at \(rate)\(isNested ? " in a loop" : "")"
        }
    }

    static func frames(_ count: Int64) -> CMTime { CMTime(value: count, timescale: 24) }

    static let cases: [Case] = [Source.footage, .timeline, .pattern].flatMap { source in
        [
            Case(source: source), Case(source: source, from: 9), Case(source: source, from: 2), Case(source: source, length: 1),
            Case(source: source, speed: 200), Case(source: source, speed: 37.5, from: 9), Case(source: source, speed: -100),
            Case(source: source, speed: -150, from: 2), Case(source: source, rate: 30), Case(source: source, isNested: true),
        ]
    } + [
        // Past the pattern's own end, so it starts over inside an iteration.
        Case(source: .pattern, from: 10, start: 10, length: 6), Case(source: .pattern, speed: -100, from: 10, start: 10, length: 6),
    ]

    /// Frames the clip plays of its source time.
    static let played: Int64 = 33
    /// Frames the pattern lasts.
    static let patternLength = 13
    /// What the outer loop of a nested case repeats, of the timeline the
    /// clip is on.
    static let outer = ClipLoop(start: frames(3), length: frames(11))

    static func project(_ test: Case, footage url: URL) -> (project: EditingProject, clip: TimelineClip, root: TimelineClip) {
        var project = EditingProject.empty
        let size = CGSize(width: ReviewFixtures.width, height: ReviewFixtures.height)
        project.timelines[0].frameSize = size
        project.timelines[0].frameRate = test.rate
        let media = MediaClip(name: "Numbered", kind: .video, url: url, duration: frames(60), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
        project.clips.append(media)
        // Two shots, so that what is on it changes inside an iteration.
        func shots(to end: Int64) -> [TimelineLayer] {
            [TimelineLayer(clips: [
                TimelineClip(source: .media(media.id), startOffset: .zero, trimStart: frames(20), trimEnd: frames(28)),
                TimelineClip(source: .media(media.id), startOffset: frames(8), trimStart: frames(40), trimEnd: frames(40 + end - 8)),
            ])]
        }
        let source: ClipSource
        switch test.source {
        case .footage: source = .media(media.id)
        case .timeline:
            let id = project.addTimeline(name: "Inner", frameSize: size, frameRate: 24, colorSpace: .rec709)
            project.updateTimeline(id) { $0.layers = shots(to: 28) }
            source = .timeline(id)
        case .pattern:
            let id = project.addPattern(name: "Inner", like: Timeline(name: "", layers: [], frameSize: size, frameRate: 24, colorSpace: .rec709))
            project.editPattern(id) { $0.cell.changeControl(.cellSize) { $0.number = AnimatedValue(ComponentValue(values: [size.width, size.height])) } }
            project.updateTimeline(id) { $0.layers = shots(to: Int64(patternLength)) }
            source = .timeline(id)
        }
        var clip = TimelineClip(source: source, startOffset: .zero, trimStart: frames(test.from), trimEnd: frames(test.from + played))
        clip.loop = test.loop
        clip.time.speed = AnimatedValue(test.speed)
        var root = clip
        var into = project.rootTimelineID
        if test.isNested {
            into = project.addTimeline(name: "Middle", frameSize: size, frameRate: 24, colorSpace: .rec709)
            root = TimelineClip(source: .timeline(into), startOffset: .zero, trimStart: outer.start, trimEnd: CMTimeAdd(outer.start, frames(30)))
            root.loop = outer
            project.updateTimeline(project.rootTimelineID) { $0.layers = [TimelineLayer(clips: [root])] }
        }
        project.updateTimeline(into) { $0.layers = [TimelineLayer(clips: [clip])] }
        project.settlePatternClips()
        return (project, clip, root)
    }

    private static func wrapped(_ position: Int, from start: Int64, length: Int64) -> Int {
        let (start, length) = (Int(start), Int(length))
        return start + (((position - start) % length) + length) % length
    }

    /// The number shown at `frame` of the root timeline, counted here
    /// rather than by the app's fold.
    static func number(_ test: Case, at frame: Int) -> Int {
        var frame = Double(frame) * 24 / test.rate
        if test.isNested { frame = Double(wrapped(Int(frame) + 3, from: 3, length: 11)) }
        let step = 24 / test.rate
        let position = test.speed > 0
            ? Double(test.from) + frame * test.speed / 100
            : Double(test.from + played) + (frame + step) * test.speed / 100
        let source = wrapped(Int((position + 1e-3).rounded(.down)), from: test.start, length: test.length)
        switch test.source {
        case .footage: return source
        case .timeline: return source < 8 ? 20 + source : 40 + source - 8
        case .pattern:
            let folded = source % patternLength
            return folded < 8 ? 20 + folded : 40 + folded - 8
        }
    }

    static func check(_ test: Case, reading: (EditingProject, Int) async throws -> [Int?]) async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "amv-loop-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await ReviewFixtures.writeMovie(to: url, picture: .gradient, timing: .constant(frames(1)), count: 60)
        let made = project(test, footage: url)
        let expected = (0..<Int((made.root.placedDuration.seconds * test.rate + 1e-6).rounded(.down))).map { number(test, at: $0) }
        let shown = try await reading(made.project, expected.count)
        #expect(shown == expected)
    }
}

/// Looped clips as they play and sound (docs/clip-loop.md).
@Suite struct LoopedClipTests {
    @Test(arguments: NumberedLoop.cases)
    func eachFrameShowsThePartRepeated(_ test: NumberedLoop.Case) async throws {
        try await NumberedLoop.check(test) {
            try await FrameIdentityTests.viewerFrames(of: $0, count: $1, frame: CMTime(value: 1, timescale: CMTimeScale(test.rate)))
        }
    }

    /// A tone half a second long, repeated with the half second of nothing
    /// after it: in a file that ends there, or on a nested timeline.
    private func toned(_ url: URL, rounds: Double, speed: Double = 100, isNested: Bool) throws -> (project: EditingProject, clipID: UUID) {
        var (project, clipID, _) = try AudioMixSupport.project(playing: url, seconds: 0.5)
        if isNested {
            let sound = project.timelines[0].layers
            let inner = project.addTimeline(name: "Tone", frameSize: project.timelines[0].frameSize, frameRate: 24, colorSpace: .rec709)
            _ = project.addShapeLayer(.solid, to: inner, duration: CMTime(value: 2, timescale: 1))
            project.updateTimeline(inner) { timeline in
                timeline.layers += sound.map { var layer = $0; layer.kind = .sound; return layer }
            }
            let clip = TimelineClip(source: .timeline(inner), startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 1, timescale: 1))
            clipID = clip.id
            project.timelines[0].layers = [TimelineLayer(clips: [clip])]
        }
        project.editClip(clipID, in: project.rootTimelineID) { clip in
            clip.trimEnd = CMTime(seconds: rounds, preferredTimescale: 240_000)
            clip.loop = ClipLoop(start: .zero, length: CMTime(value: 1, timescale: 1))
            clip.time.speed = AnimatedValue(speed)
        }
        return (project, clipID)
    }

    @Test(arguments: [false, true], [100.0, 50.0]) func soundRepeats(isNested: Bool, speed: Double) async throws {
        let url = try AudioMixSupport.tone(frequency: 440, amplitude: 0.25, seconds: 0.5)
        defer { try? FileManager.default.removeItem(at: url) }
        let round = 100 / speed
        let project = try toned(url, rounds: 3, speed: speed, isNested: isNested).project
        for turn in 0..<3 {
            let start = Double(turn) * round
            let first = try await AudioMixSupport.loudest(of: project, after: start + 0.1 * round, before: start + 0.4 * round)
            #expect(first.x > 0.1, "round \(turn): \(first.x)")
            // The last ends the composition with the sound.
            guard turn < 2 else { continue }
            let second = try await AudioMixSupport.loudest(of: project, after: start + 0.65 * round, before: start + 0.9 * round)
            #expect(second.x < 0.02, "round \(turn): \(second.x)")
        }
    }

    /// The clip's own volume runs across the loop: its keyframes play once,
    /// not in every iteration.
    @Test(arguments: [false, true]) func volumeRunsAcrossTheLoop(isNested: Bool) async throws {
        let url = try AudioMixSupport.tone(frequency: 440, amplitude: 0.25, seconds: 0.5)
        defer { try? FileManager.default.removeItem(at: url) }
        var (project, clipID) = try toned(url, rounds: 3, isNested: isNested)
        project.editClip(clipID, in: project.rootTimelineID) { clip in
            clip.volume.setAnimated(true, at: .zero)
            clip.volume.set(AudioLevel.silence, at: .zero)
            clip.volume.toggleHold(at: .zero)
            clip.volume.set(0, at: CMTime(value: 2, timescale: 1))
        }
        for turn in 0..<3 {
            let level = try await AudioMixSupport.loudest(of: project, after: Double(turn) + 0.1, before: Double(turn) + 0.4)
            #expect((level.x > 0.1) == (turn == 2), "round \(turn): \(level.x)")
        }
    }

    /// However often a nested timeline is repeated, its sound plays from
    /// the tracks of one time.
    @Test func iterationsShareTheirTracks() async throws {
        let url = try AudioMixSupport.tone(frequency: 440, amplitude: 0.25, seconds: 0.5)
        defer { try? FileManager.default.removeItem(at: url) }
        let project = try toned(url, rounds: 40, isNested: true).project
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        #expect(composed.audioTracks.count == 1)
    }
}

/// The same frames read in order, as an export reads them. Runs with
/// `FrameIdentityTests`, alone, for the same reason (F138).
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["FRAME_IDENTITY"] != nil))
struct LoopedFrameIdentityTests {
    @Test(arguments: NumberedLoop.cases)
    func anExportShowsThePartRepeated(_ test: NumberedLoop.Case) async throws {
        try await NumberedLoop.check(test) { try await FrameIdentityTests.exportedFrames(of: $0, count: $1, frame: 1 / test.rate) }
    }
}
