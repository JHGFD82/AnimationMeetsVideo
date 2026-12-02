import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// How long play takes to start through the app's own player
/// (`PlaybackModel`, as the viewer plays) over a clip sped up with Change
/// Pitch, against one at its own speed (F149, code-review-notes.md). A
/// bare `AVPlayer` with none of the app's preroll took about 0.1 s more
/// for each times the speed with Change Pitch (3.2 s at 32×).
///
///     PITCH_START_PROBE=1 swift test --filter PitchPlaybackStartProbe
///
/// Each case loads a timeline whose 2 s are one tone clip into a new
/// `PlaybackModel` through `swap`, as the viewer does, then presses play
/// as Space does (`togglePlayback`), either after a rest of 2 s (the
/// preroll after the swap done) or at once. It reports, from the press:
/// the player saying it plays (`timeControlStatus`), its clock first
/// moving, and the taps first measuring sound 0.3 s into the timeline.
/// Plays in real time, silently, and only where there is an output.
///
/// `aTapAfterVarispeedHoldsPlayBack` finds why: through a bare `AVPlayer`
/// with the viewer's composition at 32× Change Pitch, any audio tap after
/// the time-pitch stage (`kMTAudioProcessingTapCreationFlag_PostEffects`,
/// where the app's taps must be, working in timeline time), even one that
/// only passes its sound on, holds the clock back about a second more
/// than no tap or one before the stage.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["PITCH_START_PROBE"] != nil && !AudioDevices.outputs().isEmpty))
struct PitchPlaybackStartProbe {
    struct Case: Sendable, CustomTestStringConvertible {
        var speed: Double
        var changesPitch: Bool
        var rests: Bool
        var testDescription: String {
            "\(Int(speed / 100))×\(speed == 100 ? "" : changesPitch ? ", Change Pitch" : ", Keep Pitch")\(rests ? ", after a rest" : ", at once")"
        }
    }

    static let cases: [Case] = [100, 400, 1600, 3200].flatMap { speed in
        [true, false].map { Case(speed: speed, changesPitch: speed != 100, rests: $0) }
    } + [Case(speed: 3200, changesPitch: false, rests: true)]

    struct Started {
        var playing: Double?
        var clock: Double?
        var heard: Double?
    }

    @MainActor @Test(arguments: cases)
    func playStarts(_ test: Case) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-pitch-start-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sound = ExportReachTests.Sound(tone: 2 * test.speed / 100, speed: test.speed, changesPitch: test.changesPitch)
        let project = try await ExportReachTests.project(
            ExportReachTests.Case(name: test.testDescription, sounds: [sound], heard: [0...2]), in: directory
        )
        let composed = try await CompositionExporter.buildComposedTimeline(
            for: project, timelineID: project.rootTimelineID, forPreview: true
        )
        let playback = PlaybackModel()
        playback.player.volume = 0
        defer {
            playback.player.pause()
            playback.clearItem()
        }
        _ = await playback.swap(to: composed, key: StructureKey(project: project), frameRate: 24, at: .zero)
        if test.rests {
            try await Task.sleep(for: .seconds(2)) // real time: the preroll after the swap is left to finish, as when a person waits
        }

        let clock = ContinuousClock()
        let pressed = clock.now
        func since() -> Double {
            let elapsed = clock.now - pressed
            return Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        }
        let startTime = playback.player.currentTime().seconds
        var started = Started()
        playback.togglePlayback()
        while since() < 10, started.playing == nil || started.clock == nil || started.heard == nil {
            if started.playing == nil, playback.player.timeControlStatus == .playing { started.playing = since() }
            if started.clock == nil, playback.player.currentTime().seconds > startTime + 0.001 { started.clock = since() }
            if started.heard == nil, playback.mixMeter.reading(at: 0.3, span: 2).rms.x > 0.05 { started.heard = since() }
            try await Task.sleep(for: .milliseconds(2)) // real time: what is measured is how long play takes to start
        }
        func show(_ value: Double?) -> String { value.map { String(format: "%.2f s", $0) } ?? "not within 10 s" }
        print("PitchPlaybackStartProbe: \(test.testDescription): playing \(show(started.playing)), clock moved \(show(started.clock)), "
              + "sound at 0.3 s measured \(show(started.heard)); item \(playback.player.currentItem?.status == .readyToPlay ? "ready" : "not ready")")
        #expect(started.clock != nil, "the clock never moved")
    }

    /// A tap that only passes its sound on, after the time-pitch stage or
    /// before it.
    private static func passingTap(afterTimePitch: Bool) -> MTAudioProcessingTap? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0, clientInfo: nil,
            init: nil, finalize: nil, prepare: nil, unprepare: nil,
            process: { tap, frames, _, bufferList, framesOut, flagsOut in
                _ = MTAudioProcessingTapGetSourceAudio(tap, frames, bufferList, flagsOut, nil, framesOut)
            }
        )
        var tap: MTAudioProcessingTap?
        let flag = afterTimePitch ? kMTAudioProcessingTapCreationFlag_PostEffects : kMTAudioProcessingTapCreationFlag_PreEffects
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, flag, &tap) == noErr else { return nil }
        return tap
    }

    @MainActor @Test(arguments: ["the app's taps", "no tap", "a passing tap after the time-pitch stage", "a passing tap before it"])
    func aTapAfterVarispeedHoldsPlayBack(_ taps: String) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-pitch-tap-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let project = try await ExportReachTests.project(
            ExportReachTests.Case(name: taps, sounds: [ExportReachTests.Sound(tone: 64, speed: 3200, changesPitch: true)], heard: [0...2]), in: directory
        )
        let composed = try await CompositionExporter.buildComposedTimeline(
            for: project, timelineID: project.rootTimelineID, forPreview: true
        )
        let item = AVPlayerItem(asset: composed.composition)
        if taps == "the app's taps" {
            item.audioMix = composed.audioMix(curves: MixCurves(MixCurves.of(project)))
        } else {
            let mix = AVMutableAudioMix()
            mix.inputParameters = composed.audioTracks.map { entry in
                let parameters = AVMutableAudioMixInputParameters(track: entry.track)
                if let pitch = entry.pitch { parameters.audioTimePitchAlgorithm = pitch }
                if taps != "no tap" { parameters.audioTapProcessor = Self.passingTap(afterTimePitch: taps.contains("after")) }
                return parameters
            }
            item.audioMix = mix
        }
        let player = AVPlayer(playerItem: item)
        player.volume = 0
        player.automaticallyWaitsToMinimizeStalling = false
        defer { player.pause() }
        try await waitUntil("the item to be ready") { item.status == .readyToPlay }
        _ = await player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        _ = await player.preroll(atRate: 1)
        let clock = ContinuousClock()
        let pressed = clock.now
        player.play()
        while player.currentTime().seconds < 0.001, clock.now - pressed < .seconds(10) {
            try await Task.sleep(for: .milliseconds(2)) // real time: what is measured is how long play takes to start
        }
        let elapsed = clock.now - pressed
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        print(String(format: "PitchPlaybackStartProbe: 32x Change Pitch, bare player, %@: clock moved %.2f s", taps, seconds))
        #expect(player.currentTime().seconds > 0, "the clock never moved")
    }
}
