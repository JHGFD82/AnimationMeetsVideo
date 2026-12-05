import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Reads one retimed clip's mix over one range and says whether the read
/// ended, so where an offline read of retimed sound stalls can be mapped
/// one case at a time. A stalled `copyNextSampleBuffer` never returns,
/// and cancelling its reader from another thread crashes AVFoundation,
/// so a stalled read is left blocked and the case is the process's only
/// one: run it from a loop of processes.
///
///     STALL_PROBE=1 STALL_SPEED=200 STALL_PITCH=change STALL_FROM=0.5 STALL_TO=1.5 \
///     STALL_READ=tap swift test --skip-build --filter RetimedRangeStallProbe
///
/// `STALL_READ` is `tap` (the app's mix, taps and all), `pitch` (only the
/// time-pitch algorithm, no tap), `scrub` (`MixReading.read`, as the
/// scrubbers read) or `bare` (no app code: a tone file sped up in a
/// composition of AVFoundation's alone, nothing after it on its track).
/// The clip plays `STALL_TARGET` seconds (2 by default) from the
/// timeline's start. Found stalling: F145, code-review-notes.md.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["STALL_PROBE"] != nil))
struct RetimedRangeStallProbe {
    static let waitSeconds = 15.0

    @Test func readOneRange() async throws {
        let environment = ProcessInfo.processInfo.environment
        let speed = Double(environment["STALL_SPEED"] ?? "200") ?? 200
        let changesPitch = (environment["STALL_PITCH"] ?? "change") == "change"
        let from = Double(environment["STALL_FROM"] ?? "0.5") ?? 0.5
        let to = Double(environment["STALL_TO"] ?? "1.5") ?? 1.5
        let read = environment["STALL_READ"] ?? "tap"
        let target = Double(environment["STALL_TARGET"] ?? "2") ?? 2
        let label = "\(speed)% \(changesPitch ? "changing" : "keeping") pitch, \(from)–\(to), \(read)"

        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-stall-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        if read == "bare" {
            try await Self.readBare(speed: speed, changesPitch: changesPitch, target: target, from: from, to: to, label: label, in: directory)
            return
        }
        let source = target * speed / 100
        let sound = ExportReachTests.Sound(tone: source, speed: speed, changesPitch: changesPitch)
        let project = try await ExportReachTests.project(ExportReachTests.Case(name: label, sounds: [sound], heard: []), in: directory)
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        let curves = MixCurves(MixCurves.of(project))
        let segments = composed.audioTracks.flatMap { ($0.track as? AVCompositionTrack)?.segments ?? [] }.map { segment in
            let target = segment.timeMapping.target
            return String(format: "%@%.4f–%.4f", segment.isEmpty ? "empty " : "", target.start.seconds, CMTimeRangeGetEnd(target).seconds)
        }

        let mix: AVAudioMix?
        switch read {
        case "pitch":
            let pitchOnly = AVMutableAudioMix()
            pitchOnly.inputParameters = composed.audioTracks.map { entry in
                let parameters = AVMutableAudioMixInputParameters(track: entry.track)
                if let pitch = entry.pitch { parameters.audioTimePitchAlgorithm = pitch }
                return parameters
            }
            mix = pitchOnly
        default:
            mix = composed.audioMix(curves: curves)
        }
        let asset = HandedOver(value: (composed, curves, mix))
        let done = DispatchSemaphore(value: 0)
        let result = HandedOver(value: ResultBox())
        let started = Date()
        // Its own thread, left blocked if the read stalls.
        Thread.detachNewThread {
            let (composed, curves, mix) = asset.value
            if read == "scrub" {
                let samples = MixReading.read(composed, curves: curves, from: from, duration: to - from, sampleRate: 48_000)
                result.value.seconds = samples.map { Double($0.left.count) / 48_000 } ?? -1
            } else {
                result.value.seconds = Self.read(composed.composition, mix: mix, from: from, to: to)
            }
            done.signal()
        }
        let ended = await Self.wait(on: done)
        let elapsed = Date().timeIntervalSince(started)
        if ended {
            print(String(format: "RetimedRangeStallProbe: %@ | ended, read %.4f s in %.2f s | segments %@", label, result.value.seconds, elapsed, segments.joined(separator: ", ")))
        } else {
            print(String(format: "RetimedRangeStallProbe: %@ | STALLED, no end after %.0f s | segments %@", label, Self.waitSeconds, segments.joined(separator: ", ")))
        }
        fflush(stdout)
        // A stalled reader can't be cancelled safely: end the process here,
        // its thread still blocked, rather than wait on it.
        if !ended { exit(3) }
    }

    final class ResultBox: @unchecked Sendable { var seconds = 0.0 }

    private static func wait(on done: DispatchSemaphore) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: done.wait(timeout: .now() + waitSeconds) == .success) }
        }
    }

    /// The same read with no app code: a 440 Hz tone in a float file,
    /// inserted into a composition and scaled to `target` seconds, read
    /// through its time-pitch algorithm alone.
    private static func readBare(
        speed: Double, changesPitch: Bool, target: Double, from: Double, to: Double, label: String, in directory: URL
    ) async throws {
        let rate = 48_000.0, source = target * speed / 100
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        let frames = Int(source * rate)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        buffer.frameLength = AVAudioFrameCount(frames)
        for frame in 0..<frames {
            let sample = Float(0.25 * sin(2 * Double.pi * 440 * Double(frame) / rate))
            buffer.floatChannelData![0][frame] = sample
            buffer.floatChannelData![1][frame] = sample
        }
        let url = directory.appending(path: "tone.caf")
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        let composition = AVMutableComposition()
        let track = try #require(composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
        // Held until inserted: a track whose asset is gone can't be.
        let asset = AVURLAsset(url: url)
        let sourceTrack = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let length = CMTime(value: CMTimeValue(frames), timescale: 48_000)
        try withExtendedLifetime(asset) {
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: sourceTrack, at: .zero)
        }
        track.scaleTimeRange(CMTimeRange(start: .zero, duration: length), toDuration: CMTime(seconds: target, preferredTimescale: 48_000))
        let mix = AVMutableAudioMix()
        let parameters = AVMutableAudioMixInputParameters(track: track)
        parameters.audioTimePitchAlgorithm = changesPitch ? .varispeed : .spectral
        mix.inputParameters = [parameters]

        let handed = HandedOver(value: (composition as AVAsset, mix as AVAudioMix))
        let done = DispatchSemaphore(value: 0)
        let result = HandedOver(value: ResultBox())
        Thread.detachNewThread {
            result.value.seconds = Self.read(handed.value.0, mix: handed.value.1, from: from, to: to)
            done.signal()
        }
        let ended = await wait(on: done)
        print(String(format: "RetimedRangeStallProbe: %@ | %@", label, ended ? String(format: "ended, read %.4f s", result.value.seconds) : "STALLED"))
        fflush(stdout)
        if !ended { exit(3) }
    }

    private static func read(_ asset: AVAsset, mix: AVAudioMix?, from: Double, to: Double) -> Double {
        guard let reader = try? AVAssetReader(asset: asset) else { return -1 }
        let handed = HandedOver(value: asset)
        let tracks = SampleReading.waiting { try await handed.value.loadTracks(withMediaType: .audio) } ?? []
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
        ])
        output.audioMix = mix
        reader.add(output)
        reader.timeRange = CMTimeRange(
            start: CMTime(seconds: from, preferredTimescale: 48_000), end: CMTime(seconds: to, preferredTimescale: 48_000)
        )
        guard reader.startReading() else { return -1 }
        var frames = 0
        // off the pool: its callers run it on a thread of its own, left blocked if it stalls
        while let buffer = output.copyNextSampleBuffer() { frames += CMSampleBufferGetNumSamples(buffer) }
        return reader.status == .completed ? Double(frames) / 48_000 : -2
    }
}
