import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Exports whose sound legitimately doesn't fill the picture, starts late,
/// is trimmed, retimed or ends in silence pass the check that every tap
/// was handed its track to the end (F141, code-review-notes.md), and hold
/// their sound where the timeline has it and silence where it hasn't: as
/// a movie, through `AVAssetExportSession`, and as the mix alone.
@Suite(.serialized)
struct ExportReachTests {
    /// One sound clip: its file's tone and silence, where it goes, what of
    /// it is used, and how fast it plays, in percent.
    struct Sound: Sendable {
        var tone: Double
        var silence: Double = 0
        var at: Double = 0
        var from: Double = 0
        var to: Double?
        var speed: Double = 100
    }

    struct Case: Sendable, CustomTestStringConvertible {
        var name: String
        var sounds: [Sound]
        /// Where the mix should be heard, in timeline seconds.
        var heard: [ClosedRange<Double>]
        var testDescription: String { name }
    }

    static let pictureSeconds = 3.0

    static let cases: [Case] = [
        Case(name: "starting a second in, ending before the picture", sounds: [Sound(tone: 1, at: 1)], heard: [1...2]),
        Case(name: "trimmed at both ends", sounds: [Sound(tone: 2, from: 0.5, to: 1.5)], heard: [0...1]),
        Case(name: "at twice its speed", sounds: [Sound(tone: 2, speed: 200)], heard: [0...1]),
        Case(name: "at half its speed", sounds: [Sound(tone: 1, speed: 50)], heard: [0...2]),
        Case(name: "at a quarter of its speed", sounds: [Sound(tone: 0.5, speed: 25)], heard: [0...2]),
        Case(name: "at four times its speed", sounds: [Sound(tone: 1, speed: 400)], heard: [0...0.25]),
        Case(name: "at ten times its speed", sounds: [Sound(tone: 1, speed: 1000)], heard: [0...0.1]),
        Case(name: "ending in a second of its own silence", sounds: [Sound(tone: 1, silence: 1)], heard: [0...1]),
        Case(name: "of a length no buffer ends on", sounds: [Sound(tone: 1.037)], heard: [0...1.037]),
        Case(name: "two clips with a gap between", sounds: [Sound(tone: 0.5), Sound(tone: 0.5, at: 1.5)], heard: [0...0.5, 1.5...2]),
    ]

    private static func soundFile(_ sound: Sound, in directory: URL, index: Int) throws -> URL {
        let rate = 48_000.0
        let url = directory.appending(path: "sound-\(index).caf")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let toneFrames = Int(sound.tone * rate), frames = toneFrames + Int(sound.silence * rate)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        buffer.frameLength = AVAudioFrameCount(frames)
        for frame in 0..<frames {
            let sample = frame < toneFrames ? Float(0.25 * sin(2 * Double.pi * 440 * Double(frame) / rate)) : 0
            buffer.floatChannelData![0][frame] = sample
            buffer.floatChannelData![1][frame] = sample
        }
        try file.write(from: buffer)
        return url
    }

    static func project(_ test: Case, in directory: URL) async throws -> EditingProject {
        let frame = CMTime(value: 1, timescale: 24)
        let count = Int(pictureSeconds * 24)
        let movie = directory.appending(path: "picture.mov")
        try await ReviewFixtures.writeMovie(to: movie, picture: .held(hold: 1), timing: .constant(frame), count: count)
        var project = EditingProject.empty
        project.timelines[0].frameRate = 24
        project.timelines[0].frameSize = CGSize(width: ReviewFixtures.width, height: ReviewFixtures.height)
        let length = CMTimeMultiply(frame, multiplier: Int32(count))
        let picture = MediaClip(name: "Picture", kind: .video, url: movie, duration: length, frameRate: 24, colorSpace: .rec709, codecName: "H.264")
        project.addMedia(picture)
        var clips: [TimelineClip] = []
        for (index, sound) in test.sounds.enumerated() {
            let seconds = sound.tone + sound.silence
            var media = MediaClip(
                name: "Sound \(index)", kind: .audio, url: try soundFile(sound, in: directory, index: index),
                duration: CMTime(value: CMTimeValue(seconds * 48_000), timescale: 48_000), frameRate: 0, colorSpace: .rec709, codecName: "PCM"
            )
            media.hasAudio = true
            project.addMedia(media)
            var clip = TimelineClip(
                source: .media(media.id), startOffset: CMTime(seconds: sound.at, preferredTimescale: 48_000),
                trimStart: CMTime(seconds: sound.from, preferredTimescale: 48_000),
                trimEnd: CMTime(seconds: sound.to ?? seconds, preferredTimescale: 48_000)
            )
            if sound.speed != 100 { clip.time.speed = AnimatedValue(sound.speed) }
            clips.append(clip)
        }
        project.timelines[0].layers = [
            TimelineLayer(customName: nil, kind: .video, clips: [
                TimelineClip(source: .media(picture.id), startOffset: .zero, trimStart: .zero, trimEnd: length),
            ]),
            TimelineLayer(customName: nil, kind: .sound, clips: clips),
        ]
        return project
    }

    /// The loudest sample of each 100 ms of `url`'s mixed sound.
    static func windows(of url: URL) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        try #require(!tracks.isEmpty)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: [tracks[0]], audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 2, AVSampleRateKey: 48_000,
        ])
        reader.add(output)
        let reading = HandedOver(value: (reader, output))
        return try await SampleReading.run { _ in
            let (reader, output) = reading.value
            #expect(reader.startReading())
            var windows = [Float](repeating: 0, count: Int(pictureSeconds * 10))
            while let buffer = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(buffer) {
                let start = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
                var samples = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
                _ = samples.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
                for frame in 0..<samples.count / 2 {
                    let window = Int((start + Double(frame) / 48_000) * 10)
                    if windows.indices.contains(window) { windows[window] = max(windows[window], abs(samples[2 * frame])) }
                }
            }
            #expect(reader.status == .completed)
            return windows
        }
    }

    /// A window that should be heard but isn't, or is heard and shouldn't
    /// be; `tail` when it is silence in the last 0.3 s of where sound
    /// should be heard.
    struct Mismatch: CustomStringConvertible {
        var at: Double
        var level: Float
        var silent: Bool
        var tail: Bool
        var description: String { "\(at) s \(silent ? "silent" : "heard") (\(level))\(tail ? ", its tail" : "")" }
    }

    /// The windows that don't hold what the timeline has, leaving out those
    /// a boundary falls in, and the one after each end, where sound may run
    /// on by up to half a frame (F140's trade-off).
    private static func mismatches(_ windows: [Float], heard: [ClosedRange<Double>]) -> [Mismatch] {
        windows.indices.compactMap { index in
            let window = (Double(index) / 10)...(Double(index + 1) / 10)
            let inside = heard.first { $0.lowerBound <= window.lowerBound && window.upperBound <= $0.upperBound }
            let outside = heard.allSatisfy { window.upperBound <= $0.lowerBound || $0.upperBound + 0.1 <= window.lowerBound }
            if let inside, windows[index] < 0.1 {
                return Mismatch(at: window.lowerBound, level: windows[index], silent: true, tail: inside.upperBound - window.upperBound < 0.3)
            }
            if outside, windows[index] > 0.01 { return Mismatch(at: window.lowerBound, level: windows[index], silent: false, tail: false) }
            return nil
        }
    }

    /// No mismatch, but for a slowed clip's silent tail, which is F142's,
    /// known and intermittent (code-review-notes.md).
    private static func expectHolds(_ mismatches: [Mismatch], for test: Case) {
        let slowed = test.sounds.contains { $0.speed < 100 }
        let known = mismatches.filter { slowed && $0.silent && $0.tail }
        let rest = mismatches.filter { !(slowed && $0.silent && $0.tail) }
        #expect(rest.isEmpty, "\(rest)")
        withKnownIssue("F142: a slowed clip's last tenths of a second export silent", isIntermittent: true) {
            #expect(known.isEmpty, "\(known)")
        }
    }

    @Test(arguments: cases)
    func aMovieExportPassesAndHoldsItsSound(_ test: Case) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-reach-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let project = try await Self.project(test, in: directory)
        let movie = directory.appending(path: "export.mov")
        _ = try await CompositionExporter.export(project: project, timelineID: project.rootTimelineID, preset: .proRes422, to: movie)
        Self.expectHolds(Self.mismatches(try await Self.windows(of: movie), heard: test.heard), for: test)
    }

    @Test(arguments: cases)
    func aMixExportPassesAndHoldsItsSound(_ test: Case) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-reach-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let project = try await Self.project(test, in: directory)
        let mix = directory.appending(path: "export.wav")
        try await AudioExport.exportMix(project: project, timelineID: project.rootTimelineID, loudness: .asMixed, to: mix)
        Self.expectHolds(Self.mismatches(try await Self.windows(of: mix), heard: test.heard), for: test)
    }
}
