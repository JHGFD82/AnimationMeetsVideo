import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// A nested timeline's clip plays at its speed. The Retime tool gave one a
/// speed that nothing drew: it was shorter, and played its first frames at
/// 100% and lost its last.
enum RetimedNested {
    /// Four shots of numbered footage, 52 frames with the third at 200%,
    /// nested in the root timeline at a speed, with `middle` through
    /// another timeline that plays it at that.
    struct Case: Sendable, CustomTestStringConvertible {
        var speed: AnimatedValue<Double>
        var middle: Double?
        var testDescription: String {
            "\(speed.keyframes.isEmpty ? "\(speed.value)" : "ramp \(speed.keyframes[0].value)")%\(middle.map { " of \($0)%" } ?? "")"
        }
    }

    static let frame = CMTime(value: 1, timescale: 24)
    static func frames(_ count: Int64) -> CMTime { CMTime(value: count, timescale: 24) }

    /// The first is 52 frames in 49, the retime this was found with.
    static let cases: [Case] = [106.12244897959184, 50, 200, 37.5, 155, -100, -50, -200].map { Case(speed: AnimatedValue($0)) } + [
        Case(speed: AnimatedValue(100, keyframes: [Keyframe(time: .zero, value: 50), Keyframe(time: frames(52), value: 200)])),
        Case(speed: AnimatedValue(-100, keyframes: [Keyframe(time: .zero, value: -50), Keyframe(time: frames(52), value: -200)])),
        Case(speed: AnimatedValue(200), middle: 50),
        Case(speed: AnimatedValue(50), middle: -100),
        Case(speed: AnimatedValue(-100), middle: -100),
    ]

    /// The footage's frame shown `position` frames into the nested timeline.
    static func number(at position: Double) -> Int {
        let p = position + 1e-3
        return switch p {
        case ..<9: 100 + Int(p)
        case ..<14: 40 + Int(p - 9)
        case ..<26: 10 + Int((p - 14) * 2)
        default: 60 + Int(p - 26)
        }
    }

    static func project(_ test: Case, footage url: URL) throws -> (project: EditingProject, clip: TimelineClip, middle: TimelineClip?) {
        var project = EditingProject.empty
        let size = CGSize(width: ReviewFixtures.width, height: ReviewFixtures.height)
        project.timelines[0].frameSize = size
        let media = MediaClip(
            name: "Numbered", kind: .video, url: url, duration: frames(150), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        project.clips.append(media)
        func shot(at start: Int64, from: Int64, _ length: Int64) -> TimelineClip {
            TimelineClip(source: .media(media.id), startOffset: frames(start), trimStart: frames(from), trimEnd: frames(from + length))
        }
        func add(_ clips: [TimelineClip], to id: UUID) throws {
            let index = try #require(project.timelines.firstIndex { $0.id == id })
            project.timelines[index].layers.append(TimelineLayer(clips: clips))
        }
        var inner = project.addTimeline(name: "Inner", frameSize: size, frameRate: 24, colorSpace: .rec709)
        var fast = shot(at: 14, from: 10, 24)
        fast.time.speed = AnimatedValue(200)
        try add([shot(at: 0, from: 100, 9), shot(at: 9, from: 40, 5), fast, shot(at: 26, from: 60, 26)], to: inner)
        var length = frames(52)
        var middle: TimelineClip?
        if let speed = test.middle {
            var clip = TimelineClip(source: .timeline(inner), startOffset: .zero, trimStart: .zero, trimEnd: length)
            clip.time.speed = AnimatedValue(speed)
            inner = project.addTimeline(name: "Middle", frameSize: size, frameRate: 24, colorSpace: .rec709)
            try add([clip], to: inner)
            length = clip.placedDuration
            middle = clip
        }
        // Not at zero, so a lost offset shows.
        var clip = TimelineClip(source: .timeline(inner), startOffset: frames(10), trimStart: .zero, trimEnd: length)
        clip.time.speed = test.speed
        try add([clip], to: project.rootTimelineID)
        return (project, clip, middle)
    }

    /// How many frames into its source `clip` is `k` frames after its
    /// start, each showing `step` frames of its timeline: in closed form, but for a ramp, whose time map
    /// `FrameIdentityTests` checks.
    static func position(_ k: Double, in clip: TimelineClip, step: Double = 1) -> Double {
        let speed = clip.time.speed
        if speed.isAnimated {
            let time = CMTimeAdd(clip.startOffset, CMTime(seconds: k / 24, preferredTimescale: 240_000))
            return clip.shownSourceTime(atTimelineTime: time, frame: frame).seconds * 24
        }
        return speed.value > 0 ? k * speed.value / 100 : clip.trimEnd.seconds * 24 + (k + step) * speed.value / 100
    }

    static func check(_ test: Case, reading: (EditingProject, Int) async throws -> [Int?]) async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "amv-nested-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await ReviewFixtures.writeMovie(to: url, picture: .gradient, timing: .constant(frame), count: 150)
        let made = try project(test, footage: url)
        let count = Int((made.clip.placedDuration.seconds * 24 + 1e-6).rounded(.down))
        let shown = Array(try await reading(made.project, count + 10).dropFirst(10))
        let expected = (0..<count).map { k -> Int? in
            let outer = position(Double(k), in: made.clip)
            return number(at: made.middle.map { position(outer, in: $0, step: abs(test.speed.value) / 100) } ?? outer)
        }
        #expect(shown == expected)
    }
}

@Suite struct RetimedNestedTimelineTests {
    @Test(arguments: RetimedNested.cases)
    func eachFrameShowsTheNestedFrameAtItsSpeed(_ test: RetimedNested.Case) async throws {
        try await RetimedNested.check(test) { try await FrameIdentityTests.viewerFrames(of: $0, count: $1, frame: RetimedNested.frame) }
    }

    /// Its clips' keyframes play at its speed as their footage does: one
    /// hidden until a second in shows half a second in at 200%.
    @Test func keyframesInsideItPlayAtItsSpeed() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let inner = fixture.project.addTimeline(
            name: "Inner", frameSize: fixture.project.timelines[0].frameSize, frameRate: 24, colorSpace: .rec709
        )
        let placed = try await fixture.addClip(luma: 220, frames: 48, to: inner)
        var opacity = EffectControl(kind: .opacity)
        opacity.number = AnimatedValue(ComponentValue(values: [0]), keyframes: [
            Keyframe(time: .zero, value: ComponentValue(values: [0]), hold: true),
            Keyframe(time: CMTime(value: 1, timescale: 1), value: ComponentValue(values: [100])),
        ])
        let effect = Effect(kind: .transform, controls: [opacity])
        fixture.project.editClip(placed.clipID, in: inner) { $0.effects = [effect] }
        var clip = TimelineClip(source: .timeline(inner), startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 2, timescale: 1))
        clip.time.speed = AnimatedValue(200)
        fixture.project.timelines[0].layers.append(TimelineLayer(clips: [clip]))
        let composed = try await fixture.build()
        let before = try await grayLevel(of: composed, at: CMTime(value: 11, timescale: 24))
        let after = try await grayLevel(of: composed, at: CMTime(value: 12, timescale: 24))
        #expect(before < 30 && after > 190, "\(before), \(after)")
    }

    /// Its sound plays at its speed, through volumes keyed inside it.
    @Test(arguments: [SoundMode.keepPitch, .changePitch, .mute])
    func soundInsideItPlaysAtItsSpeed(mode: SoundMode) async throws {
        let url = try AudioMixSupport.tone(frequency: 440, amplitude: 0.25, seconds: 4)
        defer { try? FileManager.default.removeItem(at: url) }
        var (project, clipID, _) = try AudioMixSupport.project(playing: url, seconds: 4)
        let outer = project.rootTimelineID
        let inner = project.addTimeline(name: "Inner", frameSize: project.timelines[0].frameSize, frameRate: 24, colorSpace: .rec709)
        project.editClip(clipID, in: outer) { clip in
            clip.volume.setAnimated(true, at: .zero)
            clip.volume.set(AudioLevel.silence, at: .zero)
            clip.volume.toggleHold(at: .zero)
            clip.volume.set(0, at: CMTime(value: 2, timescale: 1))
        }
        // The tone's layer goes inside.
        let index = try #require(project.timelines.firstIndex { $0.id == inner })
        project.timelines[index].layers = project.timelines[0].layers
        for layer in project.timelines[index].layers.indices { project.timelines[index].layers[layer].kind = .sound }
        var clip = TimelineClip(source: .timeline(inner), startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 4, timescale: 1))
        clip.time.speed = AnimatedValue(200)
        clip.time.sound = mode
        project.timelines[0].layers = [TimelineLayer(clips: [clip])]
        // A second of picture after it, for its silence to be heard in: a
        // read of sped-up sound can end in samples from before its end
        // (code-review-notes.md, F204).
        let picture = project.addShapeLayer(.ellipse, to: outer, duration: CMTime(value: 3, timescale: 1))
        try #require(picture != nil)
        if mode == .mute {
            var hosts: [TrackHost] = []
            _ = try await CompositionExporter.flatten(
                project: project, timelineID: outer, visiting: [], nesting: NestingLimit(),
                window: CMTimeRange(start: .zero, duration: CMTime(value: 2, timescale: 1)),
                offset: .zero, outerVolume: [], rootClipID: nil, hosts: &hosts
            )
            let sounds = hosts.flatMap(\.placements).filter(\.includesAudio)
            #expect(sounds.isEmpty)
            return
        }
        let before = try await AudioMixSupport.loudest(of: project, after: 0.2, before: 0.85)
        let after = try await AudioMixSupport.loudest(of: project, after: 1.15, before: 1.85)
        let past = try await AudioMixSupport.loudest(of: project, after: 2, before: 3)
        #expect(before.x < 0.02, "the step was heard early: \(before.x)")
        #expect(after.x > 0.15, "the step was heard late or not at all: \(after.x)")
        #expect(past.x == 0, "it played on past its end: \(past.x)")
    }

    /// A dissolve joins it, its frames past the cut played on at its speed.
    @Test func aDissolvePlaysItsSpareFramesAtItsSpeed() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let size = fixture.project.timelines[0].frameSize
        let inner = fixture.project.addTimeline(name: "Inner", frameSize: size, frameRate: 24, colorSpace: .rec709)
        // A dark second it plays, half a bright one past its out point, and
        // a nearly black rest.
        var start: Int64 = 0
        for (luma, count) in [(50, 24), (200, 12), (20, 48)] as [(UInt8, Int)] {
            let placed = try await fixture.addClip(luma: luma, frames: count, to: inner)
            fixture.project.editClip(placed.clipID, in: inner) { $0.startOffset = CMTime(value: start, timescale: 24) }
            start += Int64(count)
        }
        let scratch = fixture.project.addTimeline(name: "Scratch", frameSize: size, frameRate: 24, colorSpace: .rec709)
        let gray = try await fixture.addClip(luma: 120, frames: 48, to: scratch)
        var b = try #require(fixture.project.clipAndLayer(gray.clipID, in: scratch)?.clip)
        b.id = UUID()
        b.startOffset = CMTime(value: 1, timescale: 2)
        var a = TimelineClip(source: .timeline(inner), startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 1, timescale: 1))
        a.time.speed = AnimatedValue(200)
        let layer = TimelineLayer(clips: [a, b])
        fixture.project.timelines[0].layers.append(layer)
        fixture.project.setTransition(.crossDissolve, at: .trailing, of: a.id, in: fixture.timelineID, layer: layer.id)
        let joint = try #require(fixture.project.joint(at: b.id, in: fixture.timelineID, layer: layer.id))
        #expect(joint.lead == .zero)
        let composed = try await fixture.build()
        let early = try await grayLevel(of: composed, at: CMTime(value: 14, timescale: 24))
        #expect(early > 130, "its spare frames didn't play under the dissolve: \(early)")
        let later = try await grayLevel(of: composed, at: CMTime(value: 21, timescale: 24))
        #expect(later < 110, "its spare frames didn't play at its speed: \(later)")
    }

    /// Speed and sound are pasted onto one; what it can't draw isn't.
    @Test func pastingOntoItBringsSpeedAndSoundOnly() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let inner = project.addTimeline(name: "Inner", frameSize: CGSize(width: 128, height: 72), frameRate: 24, colorSpace: .rec709)
        let nested = TimelineClip(source: .timeline(inner), startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 2, timescale: 1))
        project.timelines[0].layers.append(TimelineLayer(clips: [nested]))
        var source = TimelineClip(source: .media(UUID()), startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 1, timescale: 1))
        source.time.speed = AnimatedValue(50)
        source.time.sound = .changePitch
        source.time.frameBlending = .blend
        project.pasteTimeAndShutter(of: source, ontoClip: nested.id, in: t)
        let pasted = try #require(project.clipAndLayer(nested.id, in: t)?.clip)
        #expect(pasted.time.speed == AnimatedValue(50))
        #expect(pasted.time.sound == .changePitch)
        #expect(pasted.time.frameBlending == .off)
    }
}

/// The same frames read in order, as an export reads them. Runs with
/// `FrameIdentityTests`, alone, for the same reason (F138).
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["FRAME_IDENTITY"] != nil))
struct NestedFrameIdentityTests {
    @Test(arguments: RetimedNested.cases)
    func anExportShowsTheNestedFrameAtItsSpeed(_ test: RetimedNested.Case) async throws {
        try await RetimedNested.check(test) { try await FrameIdentityTests.exportedFrames(of: $0, count: $1, frame: 1.0 / 24) }
    }
}
