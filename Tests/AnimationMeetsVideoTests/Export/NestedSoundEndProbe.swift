import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Which moment of a sped-up clip's sound repeated reads of one mix give,
/// and what they give past the timeline's end (code-review-notes.md,
/// F204): 4 s of a rising tone at twice its speed, ending the timeline.
/// Its pitch names the moment, when the clip keeps its pitch. Reads are
/// counted by what they gave. `bounded` is the taps' mix with the reader's
/// `timeRange` ending with the timeline; `scrub` reads half a second past
/// it, as the scrubbers can.
///
///     NESTED_END=<reads> NESTED_CASE=plain|nested \
///         NESTED_SOUND=keepPitch|changePitch \
///         NESTED_READ=taps|bounded|scrub|export \
///         swift test --filter NestedSoundEndProbe
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["NESTED_END"] != nil))
struct NestedSoundEndProbe {
    @Test func run() async throws {
        let environment = ProcessInfo.processInfo.environment
        let reads = Int(environment["NESTED_END"] ?? "") ?? 500
        let how = environment["NESTED_READ"] ?? "taps"
        let sound: SoundMode = environment["NESTED_SOUND"] == "changePitch" ? .changePitch : .keepPitch
        let url = FileManager.default.temporaryDirectory.appending(path: "amv-rising-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try Self.writeRisingTone(to: url)
        var (project, clipID, _) = try AudioMixSupport.project(playing: url, seconds: 4)
        let outer = project.rootTimelineID
        if environment["NESTED_CASE"] == "plain" {
            project.editClip(clipID, in: outer) { $0.time.speed = AnimatedValue(200); $0.time.sound = sound }
        } else {
            project.editClip(clipID, in: outer) { clip in
                clip.volume.setAnimated(true, at: .zero)
                clip.volume.set(AudioLevel.silence, at: .zero)
                clip.volume.toggleHold(at: .zero)
                clip.volume.set(0, at: CMTime(value: 2, timescale: 1))
            }
            let inner = project.addTimeline(name: "Inner", frameSize: project.timelines[0].frameSize, frameRate: 24, colorSpace: .rec709)
            let index = try #require(project.timelines.firstIndex { $0.id == inner })
            project.timelines[index].layers = project.timelines[0].layers
            for layer in project.timelines[index].layers.indices { project.timelines[index].layers[layer].kind = .sound }
            var clip = TimelineClip(source: .timeline(inner), startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 4, timescale: 1))
            clip.time.speed = AnimatedValue(200)
            clip.time.sound = sound
            project.timelines[0].layers = [TimelineLayer(clips: [clip])]
        }
        var seen: [String: Int] = [:]
        for _ in 0..<reads {
            let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: outer)
            let curves = MixCurves(MixCurves.of(project))
            let samples = switch how {
            case "export": try await Self.exported(composed, curves)
            case "scrub": try await Self.scrubbed(composed, curves)
            default: try await Self.tapped(composed, curves, bounded: how == "bounded")
            }
            seen[Self.describe(samples), default: 0] += 1
        }
        for (line, count) in seen.sorted(by: { $0.value > $1.value }) { print("F204 \(count)x \(line)") }
    }

    private static func writeRisingTone(to url: URL) throws {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false))
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 192_000))
        buffer.frameLength = 192_000
        for frame in 0..<192_000 {
            // Rising 500 Hz a second, from 500: its pitch says which
            // moment is heard.
            let at = Double(frame) / 48_000
            let value = 0.25 * Float(sin(2 * .pi * (500 * at + 250 * at * at)))
            for channel in 0..<2 { buffer.floatChannelData![channel][frame] = value }
        }
        try file.write(from: buffer)
    }

    private static func exported(_ composed: ComposedTimeline, _ curves: MixCurves) async throws -> [Float] {
        let mix = try await TapFreeMix.prepare(composed, curves: curves, sampleRate: 48_000)
        return try await SampleReading.run { _ in
            var samples: [Float] = []
            try mix.read { left, _, count, _ in samples += UnsafeBufferPointer(start: left, count: count) }
            return samples
        }
    }

    /// As the scrubbers read, half a second past the end.
    private static func scrubbed(_ composed: ComposedTimeline, _ curves: MixCurves) async throws -> [Float] {
        let handed = HandedOver(value: (composed, curves))
        return try await SampleReading.run { _ in
            let (composed, curves) = handed.value
            guard let read = MixReading.read(composed, curves: curves, from: 1, duration: 1.5, sampleRate: 48_000) else { return [] }
            return [Float](repeating: 0, count: Int((read.start * 48_000).rounded())) + read.left
        }
    }

    private static func tapped(_ composed: ComposedTimeline, _ curves: MixCurves, bounded: Bool) async throws -> [Float] {
        let reader = try AVAssetReader(asset: composed.composition)
        let output = AVAssetReaderAudioMixOutput(audioTracks: composed.composition.tracks(withMediaType: .audio), audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 2,
        ])
        output.audioMix = composed.audioMix(curves: curves, meter: nil)
        reader.add(output)
        if bounded { reader.timeRange = CMTimeRange(start: .zero, duration: composed.composition.duration) }
        let reading = HandedOver(value: (reader, output))
        return try await SampleReading.run { _ in
            let (reader, output) = reading.value
            reader.startReading()
            var samples: [Float] = []
            while let buffer = output.copyNextSampleBuffer() {
                guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
                var chunk = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
                _ = chunk.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
                let first = Int((CMSampleBufferGetPresentationTimeStamp(buffer).seconds * 48_000).rounded())
                if samples.count < first { samples += [Float](repeating: 0, count: first - samples.count) }
                samples += stride(from: 0, to: chunk.count, by: 2).map { chunk[$0] }
            }
            return samples
        }
    }

    /// Which moment of the source is heard at moments of the read, from the
    /// pitch there, in seconds of the source less what it should be, to a
    /// tenth; and after the end, which moment is.
    private static func describe(_ samples: [Float]) -> String {
        func source(at time: Double) -> Double? {
            let from = Int(time * 48_000), count = 960
            guard from + count <= samples.count else { return nil }
            let part = samples[from..<from + count]
            guard part.contains(where: { abs($0) > 0.05 }) else { return nil }
            var crossings: [Double] = []
            for i in from + 1..<from + count where samples[i - 1] < 0 && samples[i] >= 0 {
                crossings.append(Double(i) - Double(samples[i] / (samples[i] - samples[i - 1])))
            }
            guard crossings.count > 2 else { return nil }
            let pitch = Double(crossings.count - 1) / (crossings[crossings.count - 1] - crossings[0]) * 48_000
            return (pitch - 500) / 500
        }
        let inside = [1.1, 1.3, 1.5, 1.7, 1.8, 1.9, 1.95, 1.975].map { time in
            source(at: time).map { String(format: "%+.1f", $0 - 2 * (time + 0.01)) } ?? "quiet"
        }
        let after = [2.005, 2.03, 2.06, 2.09].map { time in source(at: time).map { String(format: "%.1f", $0) } ?? "quiet" }
        let last = samples.lastIndex { abs($0) > 0.02 }.map { Double($0) / 48_000 } ?? 0
        return "off by " + inside.joined(separator: " ") + "; after the end " + after.joined(separator: " ")
            + String(format: "; ends %.2f s, %d frames", last, samples.count)
    }
}
