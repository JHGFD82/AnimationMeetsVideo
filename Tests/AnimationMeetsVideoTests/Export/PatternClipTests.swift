import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// A pattern of numbered footage, its cell the whole frame, so that the
/// home instance shows each frame's number.
enum NumberedPattern {
    struct Case: Sendable, CustomTestStringConvertible {
        var mode = AfterItsEnd.loop
        var speed = AnimatedValue(100.0)
        /// Where in the pattern the clip starts, in frames of 24 a second.
        var from: Int64 = 0
        var rate = 24.0
        var middle: Double?

        var testDescription: String {
            "\(mode.rawValue) \(speed.isAnimated ? "ramp " : "")\(speed.keyframes.first?.value ?? speed.value)% from \(from) at \(rate)"
                + (middle.map { " inside \($0)%" } ?? "")
        }
    }

    static let ramp = AnimatedValue(100, keyframes: [
        Keyframe(time: .zero, value: 50), Keyframe(time: CMTime(value: 60, timescale: 24), value: 200),
    ])

    static let cases: [Case] = AfterItsEnd.allCases.flatMap { mode in
        [
            Case(mode: mode), Case(mode: mode, from: 5), Case(mode: mode, from: -7), Case(mode: mode, speed: AnimatedValue(200)),
            Case(mode: mode, speed: AnimatedValue(37.5), from: 9), Case(mode: mode, speed: AnimatedValue(-100), from: -7),
            Case(mode: mode, speed: AnimatedValue(-150)), Case(mode: mode, speed: ramp), Case(mode: mode, rate: 30),
            Case(mode: mode, speed: AnimatedValue(200), middle: 50),
        ]
    }

    /// Frames the pattern lasts.
    static let length: Int64 = 13

    static func project(_ test: Case, footage url: URL) throws -> (EditingProject, TimelineClip) {
        var project = EditingProject.empty
        let size = CGSize(width: ReviewFixtures.width, height: ReviewFixtures.height)
        project.timelines[0].frameSize = size
        project.timelines[0].frameRate = test.rate
        func frames(_ count: Int64) -> CMTime { CMTime(value: count, timescale: 24) }
        let media = MediaClip(name: "Numbered", kind: .video, url: url, duration: frames(60), frameRate: 24, colorSpace: .rec709, codecName: "H.264")
        project.clips.append(media)
        let pattern = project.addPattern(name: "Numbers", like: Timeline(name: "", layers: [], frameSize: size, frameRate: 24, colorSpace: .rec709))
        project.editPattern(pattern) { $0.cell.changeControl(.cellSize) { $0.number = AnimatedValue(ComponentValue(values: [size.width, size.height])) } }
        // Two shots, so that what is on it changes partway.
        project.updateTimeline(pattern) { timeline in
            timeline.layers = [TimelineLayer(clips: [
                TimelineClip(source: .media(media.id), startOffset: .zero, trimStart: frames(20), trimEnd: frames(28)),
                TimelineClip(source: .media(media.id), startOffset: frames(8), trimStart: frames(40), trimEnd: frames(45)),
            ])]
        }
        var clip = TimelineClip(source: .timeline(pattern), startOffset: .zero, trimStart: frames(test.from), trimEnd: frames(test.from + 44))
        clip.afterItsEnd = test.mode == .loop ? nil : test.mode
        clip.time.speed = test.speed
        var into = project.rootTimelineID
        if let middle = test.middle {
            into = project.addTimeline(name: "Middle", frameSize: size, frameRate: 24, colorSpace: .rec709)
            var outer = TimelineClip(source: .timeline(into), startOffset: .zero, trimStart: .zero, trimEnd: clip.placedDuration)
            outer.time.speed = AnimatedValue(middle)
            project.updateTimeline(project.rootTimelineID) { $0.layers = [TimelineLayer(clips: [outer])] }
        }
        project.updateTimeline(into) { $0.layers = [TimelineLayer(clips: [clip])] }
        project.settlePatternClips()
        return (project, clip)
    }

    /// The number shown at `frame` of the root timeline: black, which reads
    /// as 0, for nothing.
    static func number(_ test: Case, _ clip: TimelineClip, at frame: Int) -> Int {
        let step = CMTime(value: 1, timescale: CMTimeScale(test.rate))
        var time = CMTimeMultiply(step, multiplier: Int32(frame))
        if let middle = test.middle { time = CMTimeMultiplyByFloat64(time, multiplier: middle / 100) }
        // The middle's frame is that share of the root's.
        let shown = test.middle.map { CMTimeMultiplyByFloat64(step, multiplier: $0 / 100) } ?? step
        let position = Int((clip.shownSourceTime(atTimelineTime: time, frame: shown).seconds * 24 + 1e-3).rounded(.down))
        let length = Int(length)
        let folded: Int
        switch test.mode {
        case .loop: folded = ((position % length) + length) % length
        case .hold: folded = min(max(position, 0), length - 1)
        case .stop:
            guard position >= 0, position < length else { return 0 }
            folded = position
        }
        return folded < 8 ? 20 + folded : 40 + folded - 8
    }
}

@Suite struct PatternClipTests {
    @Test(arguments: NumberedPattern.cases)
    func eachFrameShowsThePatternsOwn(_ test: NumberedPattern.Case) async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "amv-pattern-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await ReviewFixtures.writeMovie(to: url, picture: .gradient, timing: .constant(CMTime(value: 1, timescale: 24)), count: 60)
        let (project, clip) = try NumberedPattern.project(test, footage: url)
        let length = test.middle.map { clip.placedDuration.seconds * 100 / $0 } ?? clip.placedDuration.seconds
        // To the last frame anything shows on: past it there may be no composition.
        var expected = (0..<Int((length * test.rate + 1e-6).rounded(.down))).map { NumberedPattern.number(test, clip, at: $0) }
        while expected.last == 0 { expected.removeLast() }
        let shown = try await FrameIdentityTests.viewerFrames(of: project, count: expected.count, frame: CMTime(value: 1, timescale: CMTimeScale(test.rate)))
        #expect(shown == expected)
    }

    @Test(arguments: [NumberedPattern.Case(from: 5), NumberedPattern.Case(speed: AnimatedValue(-150)), NumberedPattern.Case(mode: .hold, rate: 30)])
    func exportsShowThePatternsOwn(_ test: NumberedPattern.Case) async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "amv-pattern-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await ReviewFixtures.writeMovie(to: url, picture: .gradient, timing: .constant(CMTime(value: 1, timescale: 24)), count: 60)
        let (project, clip) = try NumberedPattern.project(test, footage: url)
        let expected = (0..<Int((clip.placedDuration.seconds * test.rate + 1e-6).rounded(.down))).map { NumberedPattern.number(test, clip, at: $0) }
        let shown = try await FrameIdentityTests.exportedFrames(of: project, count: expected.count, frame: 1 / test.rate)
        #expect(shown == expected)
    }

    /// Its last frame an odd one of the footage and an even one: read from
    /// the file itself, one of them is a B-frame, stored after the frame
    /// that follows it, which is what was held in its place (F225).
    @Test(arguments: [0, 1])
    func aHeldLastFrameIsItsOwn(later: Int) async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "amv-pattern-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await ReviewFixtures.writeCompressedMovie(to: url, picture: .gradient, timing: .constant(CMTime(value: 1, timescale: 24)), count: 60)
        let test = NumberedPattern.Case(mode: .hold, rate: 30)
        let made = try NumberedPattern.project(test, footage: url)
        var project = made.0
        let clip = made.1
        let pattern = try #require(project.timelines.last { $0.isPattern }?.id)
        let shift = CMTime(value: CMTimeValue(later), timescale: 24)
        project.updateTimeline(pattern) { timeline in
            for index in timeline.layers[0].clips.indices {
                timeline.layers[0].clips[index].trimStart = CMTimeAdd(timeline.layers[0].clips[index].trimStart, shift)
                timeline.layers[0].clips[index].trimEnd = CMTimeAdd(timeline.layers[0].clips[index].trimEnd, shift)
            }
        }
        let expected = (0..<55).map { NumberedPattern.number(test, clip, at: $0) + later }
        let shown = try await FrameIdentityTests.exportedFrames(of: project, count: expected.count, frame: 1 / test.rate)
        #expect(shown == expected)
    }

    /// A tone in the first half of a pattern a second long, placed for
    /// `seconds`.
    private func toned(_ url: URL, seconds: Double, mode: AfterItsEnd, speed: Double = 100) throws -> EditingProject {
        var (project, _, _) = try AudioMixSupport.project(playing: url, seconds: 0.5)
        let sound = project.timelines[0].layers
        let pattern = project.addPattern(name: "Tone", like: project.timelines[0])
        project.editPattern(pattern) { $0.length = CMTime(value: 1, timescale: 1) }
        _ = project.addShapeLayer(.solid, to: pattern, duration: CMTime(value: 1, timescale: 1))
        project.updateTimeline(pattern) { timeline in
            timeline.layers += sound.map { var layer = $0; layer.kind = .sound; return layer }
        }
        var clip = TimelineClip(
            source: .timeline(pattern), startOffset: .zero, trimStart: .zero, trimEnd: CMTime(seconds: seconds * speed / 100, preferredTimescale: 240_000)
        )
        clip.time.speed = AnimatedValue(speed)
        clip.afterItsEnd = mode == .loop ? nil : mode
        project.timelines[0].layers = [TimelineLayer(clips: [clip])]
        project.settlePatternClips()
        return project
    }

    @Test(arguments: AfterItsEnd.allCases, [100.0, 50.0]) func soundLoopsWithItOrIsSilent(mode: AfterItsEnd, speed: Double) async throws {
        let url = try AudioMixSupport.tone(frequency: 440, amplitude: 0.25, seconds: 1)
        defer { try? FileManager.default.removeItem(at: url) }
        let round = 100 / speed
        let project = try toned(url, seconds: 3 * round, mode: mode, speed: speed)
        for turn in 0..<3 {
            let start = Double(turn) * round
            let first = try await AudioMixSupport.loudest(of: project, after: start + 0.1 * round, before: start + 0.4 * round)
            let second = try await AudioMixSupport.loudest(of: project, after: start + 0.65 * round, before: start + 0.9 * round)
            #expect((first.x > 0.1) == (mode == .loop || turn == 0), "round \(turn): \(first.x)")
            #expect(second.x < 0.02, "round \(turn): \(second.x)")
        }
    }

    /// However often it goes round, its sound and pictures play from the
    /// tracks of one time.
    @Test func roundsShareTheirTracks() async throws {
        let url = try AudioMixSupport.tone(frequency: 440, amplitude: 0.25, seconds: 1)
        defer { try? FileManager.default.removeItem(at: url) }
        let project = try toned(url, seconds: 40, mode: .loop)
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        #expect(composed.audioTracks.count == 1)
    }

    /// A pattern shorter than a frame of the timeline, or gone round more
    /// than once in one.
    @Test func roundsShorterThanAFrame() async throws {
        let (frame, size) = (CMTime(value: 1, timescale: 24), CGSize(width: 64, height: 36))
        var project = EditingProject.empty
        project.timelines[0].frameSize = size
        let pattern = project.addPattern(name: "Short", like: Timeline(name: "", layers: [], frameSize: size, frameRate: 60, colorSpace: .rec709))
        _ = project.addShapeLayer(.solid, to: pattern, duration: CMTime(value: 1, timescale: 60))
        project.editPattern(pattern) { $0.cell.changeControl(.offsetRotation) { $0.number.setAnimated(true, at: .zero) } }
        project.updateTimeline(project.rootTimelineID) { timeline in
            timeline.layers = [TimelineLayer(clips: [TimelineClip(
                source: .timeline(pattern), startOffset: .zero, trimStart: .zero, trimEnd: CMTimeMultiply(frame, multiplier: 24)
            )])]
        }
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        #expect(try await grayLevel(of: composed, at: CMTimeMultiply(frame, multiplier: 23), size: size) > 200)
    }
}
