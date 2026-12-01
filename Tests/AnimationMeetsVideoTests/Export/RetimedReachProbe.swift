import AVFoundation
import CoreMedia
import Foundation
import Synchronization
import Testing
@testable import AnimationMeetsVideo

/// Measures what a tap is handed over a read, retimed or not, so the
/// check that tells a read cut short from a whole one (`AudioMixFaults`,
/// F141 in code-review-notes.md) is set against what valid reads do: the
/// seconds of frames handed against the sound's length in the range read,
/// how far its stamps reach, whether the track was drained, and what the
/// check makes of it. Reads the mix and exports a movie, over the whole
/// composition or part of it. Prints one line per read and fails nothing;
/// a read that stalls (F145) is left blocked and named.
///
///     REACH_PROBE=1 swift test --filter RetimedReachProbe
///
/// `REACH_SPEEDS` (as `200,400c`, `c` changing pitch) replaces the speeds;
/// `REACH_SOURCE=<file>` plays that file instead of a generated tone, at
/// least as long as the fastest speed needs; `REACH_NO_FLUSH` takes the
/// drain away; `REACH_HOLD=<buffers>` holds the tap after that many
/// (`AudioTapFaults`, one tapped track only).
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["REACH_PROBE"] != nil))
struct RetimedReachProbe {
    struct Layout: Sendable {
        var name: String
        /// Where the clip starts on the timeline, and how long it plays
        /// there.
        var at: Double
        var length: Double
        /// Seconds of the file's tone left out before the clip's in point.
        var trimmed: Double = 0
        /// The range read, when not the whole composition.
        var range: ClosedRange<Double>?
    }

    static let layouts: [Layout] = [
        Layout(name: "whole", at: 0, length: 2),
        Layout(name: "a second in", at: 1, length: 1.5),
        Layout(name: "trimmed at its start", at: 0, length: 2, trimmed: 0.5),
        Layout(name: "read from 1 to 2.5", at: 0, length: 2, range: 1...2.5),
        Layout(name: "read from 0.5 to 1.5", at: 0, length: 2, range: 0.5...1.5),
        Layout(name: "ending with the picture", at: 1, length: 2),
    ]

    /// `REACH_SPEEDS`, as `200,400c` (`c` changing pitch), replaces the
    /// list.
    static let speeds: [(speed: Double, changesPitch: Bool)] = ProcessInfo.processInfo.environment["REACH_SPEEDS"].map { list in
        list.split(separator: ",").map { item in (Double(item.trimmingCharacters(in: CharacterSet(charactersIn: "c")))!, item.hasSuffix("c")) }
    } ?? [
        (12.5, false), (25, false), (50, false), (100, false), (200, false), (400, false), (1000, false),
        (25, true), (50, true), (200, true), (400, true), (1000, true),
    ]

    static let reads = ["mix", "movie"]

    /// How long a read may go before it counts as stalled: a whole one
    /// takes well under a second.
    static let stallSeconds = 30.0

    static var arguments: [(Int, Int, String)] {
        speeds.indices.flatMap { speed in layouts.indices.flatMap { layout in reads.map { (speed, layout, $0) } } }
    }

    @Test(arguments: arguments)
    func measure(speedIndex: Int, layoutIndex: Int, read: String) async throws {
        let (speed, changesPitch) = Self.speeds[speedIndex]
        let layout = Self.layouts[layoutIndex]
        let label = "\(speed)%\(changesPitch ? " changing pitch" : ""), \(layout.name), \(read)"
            + (ProcessInfo.processInfo.environment["REACH_SOURCE"] != nil ? ", from its file" : "")
        // Printed as they happen, so a read that stalls is named.
        setvbuf(stdout, nil, _IOLBF, 0)
        print("RetimedReachProbe: start \(label)")
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-probe-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = layout.length * speed / 100
        let sound = ExportReachTests.Sound(
            tone: source + layout.trimmed, at: layout.at, from: layout.trimmed, to: source + layout.trimmed, speed: speed,
            changesPitch: changesPitch
        )
        let test = ExportReachTests.Case(name: layout.name, sounds: [sound], heard: [])
        var project = try await ExportReachTests.project(test, in: directory)
        // `REACH_SOURCE=<file>`: the clip plays that file instead, say an
        // AC-3 file, whose silence can't be written.
        if let path = ProcessInfo.processInfo.environment["REACH_SOURCE"],
           let index = project.clips.firstIndex(where: { $0.name == "Sound 0" }) {
            project.clips[index].url = URL(fileURLWithPath: path)
        }
        var composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        // `REACH_NO_FLUSH`: no drain after its retimed sound, as before
        // F146 for a file whose silence couldn't be written.
        if ProcessInfo.processInfo.environment["REACH_NO_FLUSH"] != nil {
            for index in composed.audioTracks.indices {
                guard let soundEnd = composed.audioTracks[index].soundEnd,
                      let track = composed.audioTracks[index].track as? AVMutableCompositionTrack else { continue }
                track.removeTimeRange(CMTimeRange(start: soundEnd, end: CMTimeRangeGetEnd(track.timeRange)))
                composed.audioTracks[index].soundEnd = nil
            }
        }
        let flushed = composed.audioTracks.contains { $0.soundEnd != nil }
        let curves = MixCurves(MixCurves.of(project))
        let faults = AudioMixFaults()
        let duration = composed.composition.duration.seconds
        let range = layout.range ?? 0...duration
        let timeRange = CMTimeRange(
            start: CMTime(seconds: range.lowerBound, preferredTimescale: 48_000),
            end: CMTime(seconds: range.upperBound, preferredTimescale: 48_000)
        )

        // `REACH_HOLD=<buffers>`: the tap held 300 ms after that many, once
        // it has its audio (`AudioTapFaults`; one tapped track only).
        if let passing = ProcessInfo.processInfo.environment["REACH_HOLD"].flatMap(Int.init) {
            AudioTapFaults.arm(for: 300, at: .afterSourceAudio, after: passing)
        }
        defer { AudioTapFaults.disarm() }
        var output = 0.0
        if read == "mix" {
            let reader = try AVAssetReader(asset: composed.composition)
            let mixOutput = AVAssetReaderAudioMixOutput(audioTracks: composed.composition.tracks(withMediaType: .audio), audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
            ])
            mixOutput.audioMix = composed.audioMix(curves: curves, faults: faults)
            reader.add(mixOutput)
            if layout.range != nil { reader.timeRange = timeRange }
            // Its own thread, left blocked if the read stalls: cancelling a
            // stalled reader from another thread crashes (F145).
            let reading = HandedOver(value: (reader, mixOutput))
            let result = HandedOver(value: RetimedRangeStallProbe.ResultBox())
            let done = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                let (reader, mixOutput) = reading.value
                guard reader.startReading() else { return }
                var frames = 0
                while let buffer = mixOutput.copyNextSampleBuffer() { frames += CMSampleBufferGetNumSamples(buffer) }
                result.value.seconds = reader.status == .completed ? Double(frames) / 48_000 : -2
                done.signal()
            }
            let ended = await withCheckedContinuation { continuation in
                DispatchQueue.global().async { continuation.resume(returning: done.wait(timeout: .now() + Self.stallSeconds) == .success) }
            }
            guard ended else {
                print("RetimedReachProbe: STALLED \(label), left blocked")
                return
            }
            output = result.value.seconds
        } else {
            let session = try #require(AVAssetExportSession(asset: composed.composition, presetName: AVAssetExportPresetAppleProRes422LPCM))
            session.videoComposition = composed.videoComposition
            session.audioMix = composed.audioMix(curves: curves, faults: faults)
            if layout.range != nil { session.timeRange = timeRange }
            let movie = directory.appending(path: "export.mov")
            let exporting = HandedOver(value: session)
            let finished = Atomic<Bool>(false)
            let watchdog = Task {
                try await Task.sleep(for: .seconds(Self.stallSeconds)) // real time: a stalled export is cancelled, not waited on for good
                if !finished.load(ordering: .relaxed) { exporting.value.cancelExport() }
            }
            do {
                try await session.export(to: movie, as: .mov)
            } catch {
                print("RetimedReachProbe: STALLED or failed \(label): \(error.localizedDescription)")
            }
            finished.store(true, ordering: .relaxed)
            watchdog.cancel()
        }

        for reach in faults.recorded {
            let end = min(reach.end, range.upperBound)
            let expected = end - range.lowerBound
            let handed = reach.handedSeconds
            print(String(
                format: "RetimedReachProbe: %@ | sound %.4f–%.4f retimed %@ | handed %.4f of %.4f (%.4f, short %+.4f) | stamped to %.4f, past the end by more than %.2f s: %d | read %.4f | drained %@ | %@",
                label, reach.start, reach.end, reach.retimed ? "yes" : "no", handed, expected, expected > 0 ? handed / expected : 0,
                expected - handed, reach.reached, reach.pastTheEndMargin, reach.stampedPastTheEnd, output, flushed ? "yes" : "no",
                (reach.shortfall(from: range.lowerBound, through: range.upperBound) ?? "passes") + ", \(faults.count) faults"
            ))
        }
    }
}
