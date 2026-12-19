import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

@MainActor
@Suite(.serialized) struct BrowserSkimTests {
    private func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }

    /// A 4 s, 24 fps movie and the clip for it.
    private func makeClip(alignment: Double = 0) async throws -> MediaClip {
        let url = FileManager.default.temporaryDirectory.appending(path: "amv-skim-\(UUID().uuidString).mov")
        try await writeMovie(to: url, segments: [(0, 24), (128, 24), (255, 48)])
        var clip = MediaClip(
            name: "Skimmed", kind: .video, url: url, duration: seconds(4),
            frameRate: 24, colorSpace: .rec709, codecName: "H.264"
        )
        clip.alignmentOffset = seconds(alignment)
        return clip
    }

    private func target(_ clip: MediaClip, from start: Double = 0, length: Double = 4) -> BrowserSkim.Target {
        BrowserSkim.Target(item: "clip", clip: clip, start: seconds(start), duration: seconds(length))
    }

    /// Waits for the player to get to `time`, as a seek finishes.
    private func waitForPlayer(_ skim: BrowserSkim, at time: Double, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        try await waitUntil("the player to reach \(time) s", every: .milliseconds(10), sourceLocation: sourceLocation) {
            abs(skim.player.currentTime().seconds - time) < 0.001
        }
    }

    @Test func showsTheFrameSkimmedToInTheFile() async throws {
        let clip = try await makeClip(alignment: 0.5)
        defer { try? FileManager.default.removeItem(at: clip.url!) }
        let skim = BrowserSkim()
        defer { skim.end() }

        skim.skim(target(clip, length: 3), at: 1)

        #expect(skim.isActive)
        #expect(skim.seconds == 1)
        #expect(skim.sourceTime == seconds(1))
        // Original time 1 s is 1.5 s into the file.
        try await waitForPlayer(skim, at: 1.5)
        #expect(skim.player.isMuted)
    }

    @Test func aSceneIsSkimmedFromWhereItStarts() async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip.url!) }
        let skim = BrowserSkim()
        defer { skim.end() }

        skim.skim(target(clip, from: 2, length: 2), at: 0.5)

        #expect(skim.sourceTime == seconds(2.5))
        try await waitForPlayer(skim, at: 2.5)
    }

    @Test func staysInsideTheClipAndStepsByFrames() async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip.url!) }
        let skim = BrowserSkim()
        defer { skim.end() }

        skim.skim(target(clip, length: 2), at: 9)
        #expect(skim.seconds == 2)
        skim.skim(target(clip, length: 2), at: -1)
        #expect(skim.seconds == 0)

        skim.step(frames: 3)
        #expect(abs(skim.seconds - 3.0 / 24) < 1e-9)
        skim.step(frames: -10)
        #expect(skim.seconds == 0)
        skim.step(frames: 10)
        try await waitForPlayer(skim, at: 10.0 / 24)
    }

    @Test func spacePlaysToTheClipsEndAndSkimmingStopsIt() async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip.url!) }
        let skim = BrowserSkim()
        defer { skim.end() }
        let short = target(clip, from: 1, length: 0.5)

        skim.skim(short, at: 0)
        try await waitForPlayer(skim, at: 1)
        skim.togglePlay()
        #expect(skim.isPlaying)
        #expect(!skim.player.isMuted)
        try await waitUntil("the clip to play to its end", every: .milliseconds(10)) { !skim.isPlaying }
        #expect(!skim.isPlaying)
        #expect(abs(skim.seconds - 0.5) < 0.1)

        // Played again from the end, it starts over; moving the pointer
        // goes back to skimming, silently.
        skim.togglePlay()
        #expect(skim.isPlaying)
        #expect(skim.seconds == 0)
        skim.skim(short, at: 0.25)
        #expect(!skim.isPlaying)
        #expect(skim.player.isMuted)
    }

    /// Playing a scene goes on into those after it, each the target (so the
    /// one with the line) in turn, and stops at the last one's end.
    @Test func playGoesOnThroughTheScenesAfterIt() async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip.url!) }
        let skim = BrowserSkim()
        defer { skim.end() }
        let scenes = [(0.0, 1.0), (1.0, 0.4), (1.4, 0.4)].enumerated().map { index, span in
            BrowserSkim.Target(item: index, clip: clip, start: seconds(span.0), duration: seconds(span.1))
        }

        skim.skim(scenes[0], at: 0.8) { target in
            Array(scenes.drop { $0 != target }.dropFirst())
        }
        try await waitForPlayer(skim, at: 0.8)
        skim.togglePlay()
        var seen: [BrowserSkim.Target] = []
        try await waitUntil("the scenes to play to the end", every: .milliseconds(5)) {
            if let target = skim.target, target != seen.last { seen.append(target) }
            return !skim.isPlaying
        }
        // In turn, though a busy main thread may hear nothing of a short one.
        #expect(seen.first == scenes[0])
        #expect(seen == scenes.filter(seen.contains))
        #expect(skim.target == scenes[2])
        #expect(abs(skim.seconds - 0.4) < 0.1)

        // At the end of the last, Space plays that one again; at the end of
        // an earlier one, it plays on.
        skim.togglePlay()
        #expect(skim.target == scenes[2])
        #expect(skim.seconds == 0)
        skim.skim(scenes[0], at: 1) { _ in [scenes[1]] }
        skim.togglePlay()
        #expect(skim.seconds == 1)
        try await waitUntil("the next scene to play", every: .milliseconds(5)) { skim.target == scenes[1] }
    }

    /// Each scene is the target from its first frame to the next one's.
    @Test func theTargetIsTheScenePlayIsIn() async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip.url!) }
        let skim = BrowserSkim()
        defer { skim.end() }
        let scenes = [(0.0, 1.0), (1.0, 0.4), (1.4, 0.4)].enumerated().map { index, span in
            BrowserSkim.Target(item: index, clip: clip, start: seconds(span.0), duration: seconds(span.1))
        }
        skim.skim(scenes[0], at: 0) { target in Array(scenes.drop { $0 != target }.dropFirst()) }
        skim.togglePlay()
        // Nothing is awaited, so the player's own ticks don't come between.
        for (time, index, into) in [(0.5, 0, 0.5), (0.975, 0, 0.975), (1, 1, 0), (1.375, 1, 0.375), (1.4, 2, 0), (1.6, 2, 0.2)] {
            skim.followPlay(to: seconds(time))
            #expect(skim.target == scenes[index], "at \(time) s")
            #expect(abs(skim.seconds - into) < 0.001, "at \(time) s")
        }
    }

    @Test func endingGivesTheViewerBack() async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip.url!) }
        let skim = BrowserSkim()

        skim.skim(target(clip), at: 1)
        skim.end()

        #expect(!skim.isActive)
        #expect(skim.player.currentItem == nil)
        skim.togglePlay()
        #expect(!skim.isPlaying)
    }

    @Test func stillsAndMissingFilesArentSkimmed() {
        let still = MediaClip(
            name: "Still", kind: .image, url: URL(fileURLWithPath: "/tmp/still.png"), duration: MediaClip.stillLength,
            frameRate: 0, colorSpace: .rec709, codecName: "PNG"
        )
        var offline = still
        offline.kind = .video
        offline.url = nil
        let skim = BrowserSkim()

        skim.skim(target(still), at: 1)
        #expect(!skim.isActive)
        skim.skim(target(offline), at: 1)
        #expect(!skim.isActive)
    }

    /// Skimming hears the file's own sound where the pointer is, a mono
    /// file in both ears, from the file's sound once it is loaded.
    @Test func skimmingReadsGrainsOfTheFilesSound() async throws {
        let url = try AudioMixSupport.tone(channels: 1, amplitude: 0.25, seconds: 3)
        defer { try? FileManager.default.removeItem(at: url) }
        let clip = MediaClip(
            name: "Tone", kind: .audio, url: url, duration: seconds(3), frameRate: 0, colorSpace: .rec709, codecName: "PCM", hasAudio: true
        )
        let skim = BrowserSkim()
        defer { skim.end() }

        skim.skim(target(clip, length: 3), at: 2)

        let read = try await waitFor("a grain at 2 s", every: .milliseconds(10)) { await skim.scrubAudio.samples(at: 2) }
        #expect(read.left.count == Int(ScrubAudio.grain * ScrubAudio.sampleRate))
        let middle = read.left.count / 2
        #expect(abs(read.left[middle] - 0.25) < 0.01)
        #expect(abs(read.right[middle] - read.left[middle]) < 0.001)
    }
}
