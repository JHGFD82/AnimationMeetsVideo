import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Exports whose sound legitimately doesn't fill the picture, starts late,
/// is trimmed, retimed or ends in silence pass the check that every tap
/// was handed its track to the end (F141, code-review-notes.md), and hold
/// their sound where the timeline has it and silence where it hasn't: as
/// a movie, through `AVAssetExportSession`, and as the mix alone. Retimed
/// sound is heard to within `endTolerance` of its clip's end, and sped up
/// with Change Pitch, which stalled the read, is read through (F142).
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
        var changesPitch = false
        var file = FileFormat.float
    }

    /// How a sound's file is written. A retimed clip's track is followed
    /// by silence in its file's own format (`RetimedSoundFlush`).
    enum FileFormat: Sendable {
        /// 32-bit float, 48 kHz stereo.
        case float
        /// 16-bit, 44.1 kHz mono.
        case int16Mono44k
        /// AAC, 48 kHz stereo.
        case aac
        /// AAC, 16 kHz stereo, as speech is often kept: sped up, it
        /// stalled a movie export from about 11 times (F147).
        case aac16k
        /// AC-3, 48 kHz stereo, which AVFoundation can't encode, so its
        /// silence can't be written: copied from `TestFixtures.ac3Tone`, a
        /// second of the tone, so `tone` is at most 1 and `silence` 0.
        case ac3
        /// Opus, 48 kHz stereo, in CAF, which says each packet holds 960
        /// samples.
        case opus
        /// Opus as `.opus`, but in MPEG-4, which says the packets vary.
        case opusMPEG4
        /// Opus in Ogg, an `.opus` file (`OpusFixture`).
        case opusOgg
        /// Opus in audio-only Matroska, as WebM sound is, read through its
        /// reference movie (`OpusFixture`).
        case opusMatroska

        var rate: Double {
            switch self {
            case .int16Mono44k: 44_100
            case .aac16k: 16_000
            default: 48_000
            }
        }
        var channels: Int { self == .int16Mono44k ? 1 : 2 }
        var pathExtension: String {
            switch self {
            case .aac, .aac16k, .ac3: "m4a"
            case .opusMPEG4: "mp4"
            case .opusOgg: "opus"
            case .opusMatroska: "webm"
            default: "caf"
            }
        }

        var codecName: String {
            switch self {
            case .aac, .aac16k: "AAC"
            case .ac3: "AC-3"
            case .opus, .opusMPEG4, .opusOgg, .opusMatroska: "Opus"
            default: "PCM"
            }
        }

        var settings: [String: Any] {
            switch self {
            case .float:
                [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
                 AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false]
            case .int16Mono44k:
                [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
                 AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
            case .aac, .aac16k:
                [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels]
            case .ac3:
                [:]
            case .opus, .opusMPEG4, .opusOgg, .opusMatroska:
                [AVFormatIDKey: kAudioFormatOpus, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels]
            }
        }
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
        Case(name: "at an eighth of its speed", sounds: [Sound(tone: 0.25, speed: 12.5)], heard: [0...2]),
        Case(name: "at half its speed, changing pitch", sounds: [Sound(tone: 1, speed: 50, changesPitch: true)], heard: [0...2]),
        Case(name: "at twice its speed, changing pitch", sounds: [Sound(tone: 2, speed: 200, changesPitch: true)], heard: [0...1]),
        Case(name: "at four times its speed, changing pitch", sounds: [Sound(tone: 1, speed: 400, changesPitch: true)], heard: [0...0.25]),
        Case(name: "at twice its speed changing pitch, a second in", sounds: [Sound(tone: 2, at: 1, speed: 200, changesPitch: true)], heard: [1...2]),
        // Too near the end for the silence that drains it, sound is cut to
        // make room (`RetimedSoundFlush.drain`): slowed, keeping its pitch,
        // a tenth of a second before the end; changing it, 40 ms.
        Case(name: "slowed, ending a frame before the timeline, cut to make room", sounds: [Sound(tone: 1, at: 23.0 / 24, speed: 50)], heard: [(23.0 / 24)...2.9]),
        Case(name: "slowed, ending with the timeline, cut to make room", sounds: [Sound(tone: 1, at: 1, speed: 50)], heard: [1...2.9]),
        Case(name: "sped up changing pitch, ending with the timeline, cut to make room", sounds: [Sound(tone: 2, at: 2, speed: 200, changesPitch: true)], heard: [2...2.96]),
        Case(name: "at half its speed, from 16-bit mono at 44.1 kHz", sounds: [Sound(tone: 1, speed: 50, file: .int16Mono44k)], heard: [0...2]),
        Case(name: "at half its speed, from AAC", sounds: [Sound(tone: 1, speed: 50, file: .aac)], heard: [0...2]),
        Case(name: "at twice its speed changing pitch, from AAC", sounds: [Sound(tone: 2, speed: 200, changesPitch: true, file: .aac)], heard: [0...1]),
        // Compressed sound sped up stalled the export for good, from a
        // speed falling with its rate (F147): these play from a decoded
        // copy (`DecodedSoundCopies`).
        Case(name: "at thirty-two times its speed from the start, from AAC", sounds: [Sound(tone: 64, speed: 3200, file: .aac)], heard: [0...2]),
        Case(name: "at twelve times its speed changing pitch, from AAC at 16 kHz", sounds: [Sound(tone: 24, speed: 1200, changesPitch: true, file: .aac16k)], heard: [0...2]),
        Case(name: "at half its speed, from Opus", sounds: [Sound(tone: 1, speed: 50, file: .opus)], heard: [0...2]),
        Case(name: "at twice its speed changing pitch, from Opus", sounds: [Sound(tone: 2, speed: 200, changesPitch: true, file: .opus)], heard: [0...1]),
        Case(name: "at half its speed, from Opus in MPEG-4", sounds: [Sound(tone: 1, speed: 50, file: .opusMPEG4)], heard: [0...2]),
        Case(name: "at an eighth of its speed, from Opus in MPEG-4", sounds: [Sound(tone: 0.25, speed: 12.5, file: .opusMPEG4)], heard: [0...2]),
        Case(name: "at twice its speed changing pitch, from Opus in MPEG-4", sounds: [Sound(tone: 2, speed: 200, changesPitch: true, file: .opusMPEG4)], heard: [0...1]),
        Case(name: "at half its speed, from Opus in Ogg", sounds: [Sound(tone: 1, speed: 50, file: .opusOgg)], heard: [0...2]),
        Case(name: "at an eighth of its speed, from Opus in Ogg", sounds: [Sound(tone: 0.25, speed: 12.5, file: .opusOgg)], heard: [0...2]),
        Case(name: "at twice its speed changing pitch, from Opus in Ogg", sounds: [Sound(tone: 2, speed: 200, changesPitch: true, file: .opusOgg)], heard: [0...1]),
        // Not at an eighth of its speed: slowed that far, sound read through
        // a reference movie, AAC as much as Opus, can drop out for a few
        // tenths of a second (docs/matroska.md).
        Case(name: "at half its speed, from Opus in Matroska", sounds: [Sound(tone: 1, speed: 50, file: .opusMatroska)], heard: [0...2]),
        Case(name: "at twice its speed changing pitch, from Opus in Matroska", sounds: [Sound(tone: 2, speed: 200, changesPitch: true, file: .opusMatroska)], heard: [0...1]),
        // Drained by the clip's own file, its silence can't be written
        // (F146); undrained, these reads ended early in some runs.
        Case(name: "at half its speed, from AC-3", sounds: [Sound(tone: 1, speed: 50, file: .ac3)], heard: [0...2]),
        Case(name: "at a quarter of its speed, from AC-3", sounds: [Sound(tone: 0.5, speed: 25, file: .ac3)], heard: [0...2]),
        Case(name: "at an eighth of its speed, from AC-3", sounds: [Sound(tone: 0.25, speed: 12.5, file: .ac3)], heard: [0...2]),
        Case(name: "slowed from AC-3, ending with the timeline, cut to make room", sounds: [Sound(tone: 1, at: 1, speed: 50, file: .ac3)], heard: [1...2.9]),
    ]

    private static func soundFile(_ sound: Sound, in directory: URL, index: Int) async throws -> URL {
        let rate = sound.file.rate, channels = sound.file.channels
        let url = directory.appending(path: "sound-\(index).\(sound.file.pathExtension)")
        if sound.file == .ac3 {
            try #require(sound.tone <= 1 && sound.silence == 0, "the AC-3 fixture holds a second of tone")
            try FileManager.default.copyItem(at: TestFixtures.ac3Tone, to: url)
            return url
        }
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(channels)))
        let toneFrames = Int(sound.tone * rate), frames = toneFrames + Int(sound.silence * rate)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        buffer.frameLength = AVAudioFrameCount(frames)
        for frame in 0..<frames {
            let sample = frame < toneFrames ? Float(0.25 * sin(2 * Double.pi * 440 * Double(frame) / rate)) : 0
            for channel in 0..<channels { buffer.floatChannelData![channel][frame] = sample }
        }
        switch sound.file {
        case .opusOgg:
            try OpusFixture.ogg(try await OpusFixture.encode(buffer)).write(to: url)
        case .opusMatroska:
            try OpusFixture.matroska(try await OpusFixture.encode(buffer)).write(to: url)
            // Made as an import makes it, so the export reads the movie.
            try MatroskaMedia.prepare(url, in: MatroskaMedia.folder(in: nil))
        default:
            // Closed, and so finished, before it is read.
            try AVAudioFile(forWriting: url, settings: sound.file.settings, commonFormat: .pcmFormatFloat32, interleaved: false).write(from: buffer)
        }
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
        let picture = MediaClip(name: "Picture", kind: .video, url: movie, duration: length, frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
        project.addMedia(picture)
        var clips: [TimelineClip] = []
        for (index, sound) in test.sounds.enumerated() {
            let seconds = sound.tone + sound.silence
            var media = MediaClip(
                name: "Sound \(index)", kind: .audio, url: try await soundFile(sound, in: directory, index: index),
                duration: CMTime(value: CMTimeValue(seconds * 48_000), timescale: 48_000), frameRate: 0, colorSpace: .rec709,
                codecName: sound.file.codecName
            )
            media.hasAudio = true
            project.addMedia(media)
            var clip = TimelineClip(
                source: .media(media.id), startOffset: CMTime(seconds: sound.at, preferredTimescale: 48_000),
                trimStart: CMTime(seconds: sound.from, preferredTimescale: 48_000),
                trimEnd: CMTime(seconds: sound.to ?? seconds, preferredTimescale: 48_000)
            )
            if sound.speed != 100 { clip.time.speed = AnimatedValue(sound.speed) }
            if sound.changesPitch { clip.time.sound = .changePitch }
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

    /// The loudest sample of each 100 ms of a file's mixed sound, and the
    /// times of its samples above -60 dB of the tone.
    struct Heard {
        var windows: [Float]
        var loud: [Double]
        /// The times of its samples above -20 dB of the tone: where sound
        /// starts, past the time-pitch stage's faint pre-echo, which at
        /// -60 dB reaches some 45 ms ahead slowed.
        var strong: [Double]

        /// The last time sound is heard after `start` and by `end`.
        func last(after start: Double, by end: Double) -> Double? {
            loud.last { $0 > start && $0 <= end }
        }

        init(windows: [Float], loud: [Double], strong: [Double]) {
            self.windows = windows
            self.loud = loud
            self.strong = strong
        }

        /// What a mix's left channel at 48 kHz, from the start, holds.
        init(left: [Float]) {
            windows = [Float](repeating: 0, count: Int(pictureSeconds * 10))
            loud = []
            strong = []
            for (frame, sample) in left.enumerated() {
                let time = Double(frame) / 48_000
                let window = Int(time * 10)
                if windows.indices.contains(window) { windows[window] = max(windows[window], abs(sample)) }
                if abs(sample) > 0.25 / 1000 { loud.append(time) }
                if abs(sample) > 0.25 / 10 { strong.append(time) }
            }
        }
    }

    static func windows(of url: URL) async throws -> Heard {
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
            var loud: [Double] = [], strong: [Double] = []
            while let buffer = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(buffer) {
                let start = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
                var samples = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
                _ = samples.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
                for frame in 0..<samples.count / 2 {
                    let window = Int((start + Double(frame) / 48_000) * 10)
                    if windows.indices.contains(window) { windows[window] = max(windows[window], abs(samples[2 * frame])) }
                    if abs(samples[2 * frame]) > 0.25 / 1000 { loud.append(start + Double(frame) / 48_000) }
                    if abs(samples[2 * frame]) > 0.25 / 10 { strong.append(start + Double(frame) / 48_000) }
                }
            }
            #expect(reader.status == .completed)
            return Heard(windows: windows, loud: loud, strong: strong)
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
    /// a boundary falls in, the one after each end, where sound may run
    /// on by up to half a frame (F140's trade-off), and the one ending where
    /// sound starts, which `.varispeed` starts a millisecond or two early.
    /// `expectHolds` times both ends closer.
    private static func mismatches(_ windows: [Float], heard: [ClosedRange<Double>]) -> [Mismatch] {
        windows.indices.compactMap { index in
            let window = (Double(index) / 10)...(Double(index + 1) / 10)
            let inside = heard.first { $0.lowerBound <= window.lowerBound && window.upperBound <= $0.upperBound }
            let outside = heard.allSatisfy { window.upperBound + 1e-9 < $0.lowerBound || $0.upperBound + 0.1 <= window.lowerBound }
            if let inside, windows[index] < 0.1 {
                return Mismatch(at: window.lowerBound, level: windows[index], silent: true, tail: inside.upperBound - window.upperBound < 0.3)
            }
            if outside, windows[index] > 0.01 { return Mismatch(at: window.lowerBound, level: windows[index], silent: false, tail: false) }
            return nil
        }
    }

    /// How close to the end of where it should be heard sound must last be
    /// heard. A tenth of a second at half speed was lost before (F142); the
    /// time-pitch stage's last window rings down over a few ms.
    static let endTolerance = 0.03

    /// The frame at 48 kHz a time falls on.
    static func frame(_ seconds: Double) -> Int { Int((seconds * 48_000).rounded()) }

    /// How many of its file's frames past where sound should end it may
    /// still be heard: the boundary, not a ring-down (see `expectHolds`).
    static let boundaryFrames = 8

    /// `boundaryFrames` of a file at `rate`, in frames at 48 kHz: converted
    /// up from a slower file, the boundary spreads over more of them.
    static func boundary(fromRate rate: Double) -> Int {
        max(boundaryFrames, Int((Double(boundaryFrames) * 48_000 / rate).rounded(.up)))
    }

    /// No mismatch, and over each range it should be heard over, sound
    /// heard from within `endTolerance` of its start to within it of its
    /// end, and none more than `boundaryFrames` past its end for the next
    /// tenth of a second, where the windows don't look (a cut to make
    /// room ends it early).
    private static func expectHolds(_ heard: Heard, for test: Case, sourceLocation: SourceLocation = #_sourceLocation) {
        for problem in problems(heard, for: test) { Issue.record(Comment(rawValue: problem), sourceLocation: sourceLocation) }
    }

    /// What `expectHolds` finds wrong, each said in a line.
    static func problems(_ heard: Heard, for test: Case) -> [String] {
        var problems: [String] = []
        let mismatches = mismatches(heard.windows, heard: test.heard)
        if !mismatches.isEmpty { problems.append("\(mismatches)") }
        for range in test.heard {
            let first = heard.strong.first { $0 > range.lowerBound - 0.1 } ?? range.upperBound
            if abs(first - range.lowerBound) > Self.endTolerance { problems.append("heard from \(first) s of \(range)") }
            let last = heard.last(after: range.lowerBound, by: range.upperBound + endTolerance) ?? range.lowerBound
            if range.upperBound - last > Self.endTolerance { problems.append("heard to \(last) s of \(range)") }
            // Nothing past the range's end but a few frames, in frames: the
            // time-pitch stage's ring-down into the silence that drains it
            // is cut there (F142), where it ran on 18 ms, or 32 ms on a
            // busy Mac. What is left is 1 to 7 frames at the boundary
            // (5 from a 44.1 kHz file, 23 from 16 kHz), likely from
            // converting after the cut, the same every export.
            let next = test.heard.map(\.lowerBound).filter { $0 > range.upperBound }.min() ?? .infinity
            let slowest = test.sounds.map(\.file.rate).min() ?? 48_000
            let endFrame = Self.frame(range.upperBound) + Self.boundary(fromRate: slowest), until = min(range.upperBound + 0.1, next)
            if let runOn = heard.loud.first(where: { Self.frame($0) >= endFrame && $0 < until }) {
                problems.append("heard at frame \(Self.frame(runOn)) (\(runOn) s), after \(range), ending at frame \(endFrame)")
            }
        }
        return problems
    }

    @Test(arguments: cases)
    func aMovieExportPassesAndHoldsItsSound(_ test: Case) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-reach-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let project = try await Self.project(test, in: directory)
        let movie = directory.appending(path: "export.mov")
        _ = try await CompositionExporter.export(project: project, timelineID: project.rootTimelineID, preset: .proRes422, to: movie)
        Self.expectHolds(try await Self.windows(of: movie), for: test)
    }

    @Test(arguments: cases)
    func aMixExportPassesAndHoldsItsSound(_ test: Case) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-reach-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let project = try await Self.project(test, in: directory)
        let mix = directory.appending(path: "export.wav")
        try await AudioExport.exportMix(project: project, timelineID: project.rootTimelineID, loudness: .asMixed, to: mix)
        Self.expectHolds(try await Self.windows(of: mix), for: test)
    }
}
