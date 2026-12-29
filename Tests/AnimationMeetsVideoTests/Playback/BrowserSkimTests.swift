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
        try await writeCompressedMovie(to: url, segments: [(0, 24), (128, 24), (255, 48)])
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

    /// Waits for the player to get to the frame at `time` (it seeks a little
    /// into it), as a seek finishes.
    private func waitForPlayer(_ skim: BrowserSkim, at time: Double, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        try await waitUntil("the player to reach \(time) s", every: .milliseconds(10), sourceLocation: sourceLocation) {
            (0..<1.0 / 24).contains(skim.player.currentTime().seconds - time + 1e-6)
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

    /// Moves in quick succession seek roughly, and the player goes to the
    /// frame itself once they rest.
    @Test func fastMovesLandExactlyOnceTheyRest() async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip.url!) }
        let skim = BrowserSkim()
        defer { skim.end() }

        skim.skim(target(clip), at: 0.5)
        #expect(!skim.isRough) // One move after a rest is exact.
        skim.skim(target(clip), at: 1.5)
        skim.skim(target(clip), at: 2.5)
        #expect(skim.isRough)
        #expect(skim.seconds == 2.5)
        try await waitUntil("the player to be sent there exactly") { !skim.isRough }
        try await waitForPlayer(skim, at: 2.5)
    }

    /// Space right after a fast move plays from the frame skimmed to.
    @Test func playingAfterAFastMoveStartsOnItsFrame() async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip.url!) }
        let skim = BrowserSkim()
        defer { skim.end() }

        skim.skim(target(clip), at: 0)
        skim.skim(target(clip), at: 1)
        skim.skim(target(clip), at: 2)
        #expect(skim.isRough)
        skim.togglePlay()
        #expect(!skim.isRough)
        try await waitUntil("it to play on") { skim.seconds > 2.1 }
        #expect(skim.isPlaying)
    }

    /// A rough seek lands within the scene skimmed, never on one beside it.
    @Test func roughSeeksStayInTheirScene() {
        let frame = 1.0 / 24
        func seek(at time: Double) -> BrowserSkim.Seek {
            BrowserSkim.Seek(time: seconds(time)).landing(within: 1, from: seconds(10), to: seconds(14), frameRate: 24)
        }
        let middle = seek(at: 12)
        #expect(middle.before.seconds == 1 && middle.after.seconds == 1 && !middle.isExact)
        let early = seek(at: 10.5)
        #expect(abs(early.before.seconds - (0.5 - frame / 4)) < 0.001 && early.after.seconds == 1)
        let late = seek(at: 13.75)
        #expect(late.before.seconds == 1 && abs(late.after.seconds - (0.25 - frame)) < 0.001)
        // The scene's first and last frames have nowhere to go but in.
        #expect(seek(at: 10).before == .zero)
        #expect(seek(at: 14 - frame / 2).after == .zero)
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

    /// The frame in the viewer is the one the skim position names, so O
    /// ends a range just before the frame seen: at 23.976 frames a second,
    /// as most anime runs, frame times fall between the 600ths of a second
    /// the position is counted in, and a seek rounded down to one showed
    /// the frame before. At a scene's end it is the scene's last frame, not
    /// the next one's first.
    @Test func theViewerShowsTheFrameStoppedOn() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "amv-skim-ntsc-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        await MovieWriterGate.shared.enter()
        do {
            try await writeNTSCMovie(to: url, frames: 48)
        } catch {
            await MovieWriterGate.shared.leave()
            throw error
        }
        await MovieWriterGate.shared.leave()
        let clip = MediaClip(
            name: "NTSC", kind: .video, url: url, duration: CMTime(value: 48_048, timescale: 24_000),
            frameRate: 24_000.0 / 1001, colorSpace: .rec709, codecName: "H.264"
        )
        let skim = BrowserSkim()
        defer { skim.end() }
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        let whole = BrowserSkim.Target(item: "clip", clip: clip, start: .zero, duration: clip.duration)
        skim.skim(whole, at: 0)
        let item = try #require(skim.player.currentItem)
        item.add(output)
        try await waitUntil("the movie to open", every: .milliseconds(10)) { item.status == .readyToPlay }

        func scene(from start: Int, to end: Int) -> BrowserSkim.Target {
            func time(_ frame: Int) -> CMTime { CMTime(value: CMTimeValue(frame) * 1001, timescale: 24_000) }
            return BrowserSkim.Target(item: start, clip: clip, start: time(start), duration: time(end - start))
        }
        var cases = [1, 2, 3, 10, 11, 12, 13, 30, 31].map { (target: whole, seconds: Double($0) / clip.frameRate, frame: $0) }
        for (start, end) in [(10, 20), (20, 31), (31, 32), (32, 48)] {
            let scene = scene(from: start, to: end)
            cases.append((scene, 0, start))
            cases.append((scene, scene.seconds, end - 1))
        }
        for (target, seconds, frame) in cases {
            skim.skim(target, at: seconds)
            #expect(skim.seconds == seconds)
            var shown = -1
            try? await waitUntil("frame \(frame) to show", limit: .seconds(3), every: .milliseconds(10)) {
                var time = CMTime.invalid
                guard output.copyPixelBuffer(forItemTime: skim.player.currentTime(), itemTimeForDisplay: &time) != nil else { return false }
                shown = Int((time.seconds * clip.frameRate).rounded())
                return shown == frame
            }
            #expect(shown == frame)
        }
    }

    /// `frames` frames at 24000/1001 a second.
    private func writeNTSCMovie(to url: URL, frames: Int) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64,
        ])
        input.mediaTimeScale = 24_000
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<frames {
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &made)
            let buffer = try #require(made)
            CVPixelBufferLockBaseAddress(buffer, [])
            memset(CVPixelBufferGetBaseAddress(buffer), Int32(frame * 5), CVPixelBufferGetDataSize(buffer))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            try await waitUntil("the writer to take a frame", every: .milliseconds(1)) { input.isReadyForMoreMediaData }
            #expect(adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame) * 1001, timescale: 24_000)))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames) * 1001, timescale: 24_000))
        await writer.finishWriting()
    }

    /// L and J as in the timeline: faster pressed again, turning around at
    /// normal speed; K stops on a frame, shown as the skim position.
    @Test func jKAndLPlayEitherWayFasterAndStopOnAFrame() async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip.url!) }
        let skim = BrowserSkim()
        defer { skim.end() }
        #expect(!skim.shuttle(forward: true))
        #expect(!skim.pause())

        skim.skim(target(clip), at: 1)
        try await waitForPlayer(skim, at: 1)
        try await waitUntil("the item to say how it plays") { skim.player.currentItem?.canPlayReverse == true }
        #expect(skim.shuttle(forward: true))
        #expect(skim.isPlaying)
        #expect(skim.player.rate == 1)
        #expect(skim.shuttle(forward: true))
        #expect(skim.player.rate == 2)
        #expect(skim.shuttle(forward: false))
        #expect(skim.player.rate == -1)
        #expect(skim.pause())
        #expect(!skim.isPlaying)
        let frame = skim.seconds * 24
        #expect(abs(frame - frame.rounded()) < 1e-6)
        try await waitForPlayer(skim, at: skim.seconds)

        // Nothing is before the start.
        skim.skim(target(clip), at: 0)
        #expect(!skim.shuttle(forward: false))
        #expect(!skim.isPlaying)
    }

    /// J goes back through the scenes before, each the target in turn, and
    /// stops at the start of the first.
    @Test func playingBackwardGoesThroughTheScenesBefore() async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip.url!) }
        let skim = BrowserSkim()
        defer { skim.end() }
        let scenes = [(0.0, 0.4), (0.4, 0.4), (0.8, 1.0)].enumerated().map { index, span in
            BrowserSkim.Target(item: index, clip: clip, start: seconds(span.0), duration: seconds(span.1))
        }
        skim.skim(scenes[2], at: 0.2, leaders: { target in Array(scenes.prefix { $0 != target }) })
        try await waitForPlayer(skim, at: 1)
        try await waitUntil("the item to play backward") { skim.player.currentItem?.canPlayReverse == true }
        #expect(skim.shuttle(forward: false))
        try await waitUntil("the scenes to play back to the start", every: .milliseconds(5)) { !skim.isPlaying }
        #expect(skim.target == scenes[0])
        #expect(skim.seconds < 0.05)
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

    /// A still is shown, with nothing to play or step through, and leaves
    /// the player empty; missing files aren't shown.
    @Test func aStillIsShownAndAMissingFileIsnt() {
        let still = MediaClip(
            name: "Still", kind: .image, url: URL(fileURLWithPath: "/tmp/still.png"), duration: MediaClip.stillLength,
            frameRate: 0, colorSpace: .rec709, codecName: "PNG"
        )
        var offline = still
        offline.kind = .video
        offline.url = nil
        let skim = BrowserSkim()

        skim.skim(target(offline), at: 1)
        #expect(!skim.isActive)

        skim.skim(target(still), at: 1)
        #expect(skim.isActive && skim.target?.isStill == true && skim.target?.hasSound == false)
        #expect(skim.seconds == 0 && skim.player.currentItem == nil)
        skim.step(frames: 1)
        skim.togglePlay()
        #expect(skim.seconds == 0 && !skim.isPlaying)
        #expect(!skim.shuttle(forward: true))
        skim.end()
        #expect(!skim.isActive)

        // Picked in the browser, it leaves Space to the timeline.
        let offered = target(still)
        skim.keyboardClip = { (offered, 0) }
        #expect(!skim.skimKeyboardClip() && !skim.isActive)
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
