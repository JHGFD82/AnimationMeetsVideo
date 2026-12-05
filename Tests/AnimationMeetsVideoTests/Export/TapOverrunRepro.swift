import AVFoundation
import CoreMedia
import Darwin
import Foundation
import MediaToolbox
import Synchronization
import Testing

/// F131's reproduction with none of the app: one generated tone, one
/// `AVAssetReader` reading it through an audio mix, and a pass-through
/// `MTAudioProcessingTap` whose only work is holding one `process` call
/// (its third) for `TAP_OVERRUN_MS` milliseconds, before asking for the
/// source audio or after it is had (`TAP_OVERRUN_AT=before|after`). No
/// Audio Units, metering, curves or the app's epochs
/// (code-review-notes.md, F131). Run alone, since a hold long enough
/// crashes the test process:
///
///     TAP_OVERRUN_MS=500 TAP_OVERRUN_AT=before swift test --filter TapOverrunRepro
///
/// It prints the system, a trace of the tap's callbacks and the read, and
/// fails if the read stops early or has a silent stretch; a crash is
/// AudioToolbox's, in a crash report.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["TAP_OVERRUN_MS"] != nil))
struct TapOverrunRepro {
    /// What the tap knows and records; reached from its callbacks by its
    /// storage pointer, retained for the tap's life.
    final class Tap: Sendable {
        let holdMicroseconds: UInt32
        let holdAfterSourceAudio: Bool
        let began = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let calls = Atomic<Int>(0)
        let processing = Atomic<Int>(0)
        let sourceAudioFailures = Atomic<Int>(0)

        init(holdMilliseconds: Int, afterSourceAudio: Bool) {
            holdMicroseconds = UInt32(max(0, holdMilliseconds) * 1000)
            holdAfterSourceAudio = afterSourceAudio
        }

        /// One line on standard error, with the milliseconds since the tap
        /// was made and the thread.
        func trace(_ event: String) {
            let ms = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - began) / 1e6
            var thread: UInt64 = 0
            pthread_threadid_np(nil, &thread)
            fputs(String(format: "TAP %9.1f ms  thread %llu  %@\n", ms, thread, event), stderr)
        }
    }

    private static func tone(seconds: Double) throws -> URL {
        let rate = 48_000.0
        let url = FileManager.default.temporaryDirectory.appending(path: "tap-overrun-\(UUID().uuidString).caf")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let frames = AVAudioFrameCount(seconds * rate)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        for frame in 0..<Int(frames) {
            let sample = Float(0.25 * sin(2 * Double.pi * 440 * Double(frame) / rate))
            buffer.floatChannelData![0][frame] = sample
            buffer.floatChannelData![1][frame] = sample
        }
        try file.write(from: buffer)
        return url
    }

    private static func makeTap(_ tap: Tap) -> MTAudioProcessingTap? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: UnsafeMutableRawPointer(Unmanaged.passRetained(tap).toOpaque()),
            init: { _, clientInfo, storage in storage.pointee = clientInfo },
            finalize: { handle in
                let tap = Unmanaged<Tap>.fromOpaque(MTAudioProcessingTapGetStorage(handle))
                tap._withUnsafeGuaranteedRef { $0.trace("finalize, process under way: \($0.processing.load(ordering: .sequentiallyConsistent))") }
                tap.release()
            },
            prepare: { handle, maxFrames, format in
                Unmanaged<Tap>.fromOpaque(MTAudioProcessingTapGetStorage(handle))._withUnsafeGuaranteedRef {
                    $0.trace("prepare, max frames \(maxFrames), \(format.pointee.mSampleRate) Hz, \(format.pointee.mChannelsPerFrame) channels")
                }
            },
            unprepare: { handle in
                Unmanaged<Tap>.fromOpaque(MTAudioProcessingTapGetStorage(handle))._withUnsafeGuaranteedRef {
                    $0.trace("unprepare, process under way: \($0.processing.load(ordering: .sequentiallyConsistent))")
                }
            },
            process: { handle, frameCount, _, bufferList, frameCountOut, flagsOut in
                Unmanaged<Tap>.fromOpaque(MTAudioProcessingTapGetStorage(handle))._withUnsafeGuaranteedRef { tap in
                    tap.processing.add(1, ordering: .sequentiallyConsistent)
                    defer { tap.processing.subtract(1, ordering: .sequentiallyConsistent) }
                    let call = tap.calls.add(1, ordering: .relaxed).oldValue
                    let holds = call == 2 && tap.holdMicroseconds > 0
                    func hold(_ place: String) {
                        tap.trace("process \(call): holding \(tap.holdMicroseconds / 1000) ms \(place) the source audio")
                        usleep(tap.holdMicroseconds)
                        tap.trace("process \(call): held")
                    }
                    if holds, !tap.holdAfterSourceAudio { hold("before asking for") }
                    var timeRange = CMTimeRange()
                    let status = MTAudioProcessingTapGetSourceAudio(handle, frameCount, bufferList, flagsOut, &timeRange, frameCountOut)
                    guard status == noErr else {
                        tap.sourceAudioFailures.add(1, ordering: .relaxed)
                        tap.trace("process \(call): source audio failed, \(status)")
                        // Nothing to hand on.
                        frameCountOut.pointee = 0
                        return
                    }
                    if holds { tap.trace("process \(call): source audio \(frameCountOut.pointee) frames at \(timeRange.start.seconds) s") }
                    if holds, tap.holdAfterSourceAudio { hold("after getting") }
                }
            }
        )
        var handle: MTAudioProcessingTap?
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &handle) == noErr,
              let handle
        else {
            Unmanaged<Tap>.fromOpaque(callbacks.clientInfo!).release()
            return nil
        }
        return handle
    }

    private static func system() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [CChar](repeating: 0, count: max(1, size))
        sysctlbyname("hw.model", &model, &size, nil, 0)
        let name = model.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        return "\(ProcessInfo.processInfo.operatingSystemVersionString), \(name), "
            + "\(ProcessInfo.processInfo.activeProcessorCount) cores"
    }

    /// What one read came to.
    struct Read: Sendable {
        var completed = false
        var error: String?
        var frames = 0
        var silentWindows: [Int] = []
        var sourceAudioFailures = 0
    }

    /// Reads the tone through a composition of `tracks` copies of it,
    /// each through its own held tap, all mixed.
    private static func read(_ url: URL, tracks: Int, holdMilliseconds: Int, after: Bool, label: String) async throws -> Read {
        let source = AVURLAsset(url: url)
        let sourceTrack = try #require(try await source.loadTracks(withMediaType: .audio).first)
        let duration = try await source.load(.duration)
        let composition = AVMutableComposition()
        for _ in 0..<tracks {
            let track = try #require(composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: sourceTrack, at: .zero)
        }
        let taps = (0..<tracks).map { _ in Tap(holdMilliseconds: holdMilliseconds, afterSourceAudio: after) }
        let mix = AVMutableAudioMix()
        mix.inputParameters = try zip(composition.tracks, taps).map { track, tap in
            let parameters = AVMutableAudioMixInputParameters(track: track)
            let processor = try #require(makeTap(tap))
            parameters.audioTapProcessor = processor
            return parameters
        }
        let reader = try AVAssetReader(asset: composition)
        let output = AVAssetReaderAudioMixOutput(audioTracks: composition.tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 2,
            AVSampleRateKey: 48_000,
        ])
        output.audioMix = mix
        reader.add(output)
        guard reader.startReading() else { return Read(error: "didn't start: \(String(describing: reader.error))") }

        // The loudest sample of each 100 ms, by where it is in the file.
        var windows = [Float](repeating: 0, count: 30)
        var result = Read()
        try await OffPool.run {
            while let buffer = output.copyNextSampleBuffer() {
                guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
                let start = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
                var samples = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
                _ = samples.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
                for frame in 0..<samples.count / 2 {
                    let window = Int((start + Double(frame) / 48_000) * 10)
                    if windows.indices.contains(window) { windows[window] = max(windows[window], abs(samples[2 * frame])) }
                }
                result.frames += samples.count / 2
            }
        }
        result.completed = reader.status == .completed
        result.error = reader.error.map { "\($0)" }
        result.silentWindows = windows.indices.filter { windows[$0] < 0.2 }
        result.sourceAudioFailures = taps.reduce(0) { $0 + $1.sourceAudioFailures.load(ordering: .relaxed) }
        taps[0].trace("\(label) read ended: status \(reader.status.rawValue), error \(result.error ?? "none"), "
            + "\(result.frames) frames of \(3 * 48_000), silent 100 ms windows \(result.silentWindows), "
            + "source audio failures \(result.sourceAudioFailures)")
        return result
    }

    /// `TAP_OVERRUN_READERS` reads at once (1 by default), each of a
    /// composition of `TAP_OVERRUN_TRACKS` tracks (1 by default), each
    /// track through its own tap, every tap holding its third `process`.
    @Test func readingThroughATapWhoseProcessIsHeld() async throws {
        let environment = ProcessInfo.processInfo.environment
        let milliseconds = Int(environment["TAP_OVERRUN_MS"] ?? "") ?? 0
        let after = environment["TAP_OVERRUN_AT"] == "after"
        let readers = max(1, Int(environment["TAP_OVERRUN_READERS"] ?? "") ?? 1)
        let tracks = max(1, Int(environment["TAP_OVERRUN_TRACKS"] ?? "") ?? 1)
        fputs("TapOverrunRepro: \(Self.system()); holding \(milliseconds) ms \(after ? "after" : "before") the source audio; "
            + "\(readers) readers at once, \(tracks) tracks each\n", stderr)

        let url = try Self.tone(seconds: 3)
        defer { try? FileManager.default.removeItem(at: url) }
        let results = try await withThrowingTaskGroup(of: Read.self) { group in
            for reader in 0..<readers {
                group.addTask {
                    try await Self.read(url, tracks: tracks, holdMilliseconds: milliseconds, after: after, label: "reader \(reader)")
                }
            }
            return try await group.reduce(into: [Read]()) { $0.append($1) }
        }
        for result in results {
            #expect(result.completed, "\(result.error ?? "")")
            #expect(result.frames == 3 * 48_000)
            #expect(result.silentWindows.isEmpty, "silent 100 ms windows: \(result.silentWindows)")
        }
    }
}
