import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// How long the ways of turning a playing loop back stand still, a turn,
/// for choosing among them (F229 in docs/code-review-notes.md). Run it
/// alone with `LOOP_GAP_PROBE=1`; it prints and checks nothing.
///
/// Standing still is the time that went by less the time played, by the
/// players' own clocks.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["LOOP_GAP_PROBE"] != nil))
struct LoopGapProbe {
    /// What is looped.
    enum Scene: String, CaseIterable { case light, lightWithSound, heavy, heavyWithSound }

    private struct TimedOut: Error {}

    private let start = CMTime(value: 24, timescale: 24)
    private let end = CMTime(value: 72, timescale: 24)
    private let turns = 4
    /// Far enough into a round to measure from.
    private var settled: CMTime { CMTimeAdd(start, CMTime(value: 1, timescale: 2)) }

    private var host: CMTime { CMClockGetTime(CMClockGetHostTimeClock()) }

    private func wait(_ condition: () -> Bool) async throws {
        let clock = ContinuousClock(), deadline = clock.now + .seconds(30)
        while !condition() {
            guard clock.now < deadline else { throw TimedOut() }
            try await Task.sleep(for: .milliseconds(2)) // real time: the player's own
        }
    }

    @Test(arguments: Scene.allCases)
    func waysOfTurning(_ scene: Scene) async throws {
        let isHeavy = scene == .heavy || scene == .heavyWithSound
        var fixture = try DrawingFixture(frame: isHeavy ? CGSize(width: 1920, height: 1080) : CGSize(width: 128, height: 72))
        defer { fixture.cleanUp() }
        for layer in 0..<(isHeavy ? 8 : 1) {
            let added = try await fixture.addClip(luma: UInt8(40 + layer * 20), frames: 144)
            if isHeavy { fixture.setTransform([(.opacity, [60])], ofClip: added.clipID) }
        }
        var sound: URL?
        if scene == .lightWithSound || scene == .heavyWithSound {
            let made = try AudioMixSupport.tone(frequency: 440, seconds: 6)
            let url = fixture.directory.appending(path: "loop-tone.wav")
            try FileManager.default.moveItem(at: made, to: url)
            sound = url
        }
        if let sound {
            let media = MediaClip(
                name: "Tone", kind: .audio, url: sound, duration: CMTime(value: 6, timescale: 1), frameRate: 0,
                colorSpace: .rec709, codecName: "PCM", hasAudio: true
            )
            _ = fixture.project.importClip(media, intoTimeline: fixture.timelineID)
        }
        let composed = try await fixture.build(forPreview: true)

        var results: [(String, Double)] = []
        @MainActor func note(_ way: String, _ measure: @MainActor () async throws -> Double) async {
            let stood = (try? await measure()) ?? .nan
            results.append((way, stood))
        }
        await note("seek") { try await seeking(composed) }
        await note("queue") { try await queue(composed) }
        await note("queue, waiting to minimize stalls") { try await queue(composed, waits: true) }
        await note("queue, no taps") { try await queue(composed, mix: false) }
        await note("queue, no drawing") { try await queue(composed, draws: false) }
        await note("queue, no output") { try await queue(composed, output: false) }
        await note("two players") { try await twoPlayers(composed) }
        for (way, stood) in results {
            print("Measured: \(scene.rawValue): \(way): \((stood * 1000).formatted(.number.precision(.fractionLength(1)))) ms a turn")
        }
    }

    private func item(_ composed: ComposedTimeline, mix: Bool = true, draws: Bool = true, output: Bool = true) -> AVPlayerItem {
        let item = AVPlayerItem(asset: composed.composition)
        if output {
            item.add(AVPlayerItemVideoOutput(pixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: composed.viewerPixelFormat,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: any Sendable],
            ]))
        }
        if draws { item.videoComposition = composed.videoComposition }
        if mix { item.audioMix = composed.audioMix(curves: MixCurves()) }
        return item
    }

    /// As the loop always turned: a seek at a boundary observer.
    private func seeking(_ composed: ComposedTimeline) async throws -> Double {
        let player = AVPlayer(playerItem: item(composed))
        player.automaticallyWaitsToMinimizeStalling = false
        defer { player.replaceCurrentItem(with: nil) }
        try await wait { player.currentItem?.status == .readyToPlay }
        await player.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero)
        let count = Counter()
        let start = start
        let observer = player.addBoundaryTimeObserver(forTimes: [NSValue(time: end)], queue: .main) { [weak player] in
            MainActor.assumeIsolated {
                count.value += 1
                player?.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero)
            }
        }
        defer { player.removeTimeObserver(observer) }
        player.rate = 1
        return try await stood { player.currentTime() } round: { count.value }
    }

    @MainActor private final class Counter { var value = 0 }

    /// A queue of items ending at the loop's end, as `LoopTurner` has.
    private func queue(
        _ composed: ComposedTimeline, waits: Bool = false, mix: Bool = true, draws: Bool = true, output: Bool = true
    ) async throws -> Double {
        let player = AVQueuePlayer()
        player.automaticallyWaitsToMinimizeStalling = waits
        player.actionAtItemEnd = .advance
        defer { player.removeAllItems() }
        let items = (0...turns).map { _ in item(composed, mix: mix, draws: draws, output: output) }
        for item in items {
            item.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: nil)
            item.forwardPlaybackEndTime = end
            player.insert(item, after: nil)
        }
        try await wait { items[0].status == .readyToPlay }
        player.rate = 1
        return try await stood { player.currentTime() } round: {
            items.firstIndex { $0 === player.currentItem } ?? -1
        }
    }

    /// From half a second into the first round to that far into the last.
    private func stood(time: () -> CMTime, round: () -> Int) async throws -> Double {
        try await wait { round() == 0 && time() > settled }
        let from = host, at = time()
        try await wait { round() == turns && time() > settled && time() < end }
        let went = CMTimeSubtract(host, from).seconds
        let played = CMTimeSubtract(time(), at).seconds + Double(turns) * CMTimeSubtract(end, start).seconds
        return (went - played) / Double(turns)
    }

    /// Two players taking turns, the idle one prerolled at the start and
    /// set going at the very moment the other ends.
    private func twoPlayers(_ composed: ComposedTimeline) async throws -> Double {
        let players = [AVPlayer(playerItem: item(composed)), AVPlayer(playerItem: item(composed))]
        defer { for player in players { player.replaceCurrentItem(with: nil) } }
        for player in players {
            player.automaticallyWaitsToMinimizeStalling = false
            player.actionAtItemEnd = .pause
            player.currentItem?.forwardPlaybackEndTime = end
        }
        try await wait { players.allSatisfy { $0.currentItem?.status == .readyToPlay } }
        await players[0].seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero)
        _ = await players[0].preroll(atRate: 1)
        players[0].rate = 1
        try await wait { players[0].currentTime() > start }
        var total = 0.0
        for turn in 0..<turns {
            let playing = players[turn % 2], next = players[(turn + 1) % 2]
            await next.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero)
            _ = await next.preroll(atRate: 1)
            guard let timebase = playing.currentItem?.timebase else { throw TimedOut() }
            let ends = CMSyncConvertTime(end, from: timebase, to: CMClockGetHostTimeClock())
            next.setRate(1, time: start, atHostTime: ends)
            try await wait { next.currentTime() > settled }
            total += CMTimeSubtract(host, ends).seconds - CMTimeSubtract(next.currentTime(), start).seconds
        }
        return total / Double(turns)
    }
}
