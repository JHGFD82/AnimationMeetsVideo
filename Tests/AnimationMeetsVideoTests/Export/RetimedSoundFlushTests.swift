import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The silence that follows retimed sound on its track (F142,
/// code-review-notes.md): in its source's own format, since a track that
/// changes format partway stalls or silences its read, or the source
/// itself where silence can't be written in it (F146), after the sound and
/// never past the composition's end. `ExportReachTests` hears what it does.
@Suite(.serialized)
struct RetimedSoundFlushTests {
    static var formats: [(name: String, settings: [String: Any], pathExtension: String)] { [
        ("float 48 kHz stereo", [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
                                 AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false], "caf"),
        ("16-bit 44.1 kHz mono", [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
                                  AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false], "caf"),
        ("24-bit 48 kHz stereo WAV", [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
                                      AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false], "wav"),
        ("AAC 44.1 kHz stereo", [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2], "m4a"),
        // CAF says each packet holds 960 samples; MPEG-4 says they vary,
        // which silence written as CAF doesn't match.
        ("Opus 48 kHz stereo in CAF", [AVFormatIDKey: kAudioFormatOpus, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2], "caf"),
        ("Opus 48 kHz stereo in MPEG-4", [AVFormatIDKey: kAudioFormatOpus, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2], "mp4"),
    ] }

    private static func file(_ settings: [String: Any], pathExtension: String, seconds: Double, in directory: URL) throws -> URL {
        let url = directory.appending(path: "\(UUID().uuidString).\(pathExtension)")
        let rate = try #require(settings[AVSampleRateKey] as? NSNumber).doubleValue
        let channels = try #require(settings[AVNumberOfChannelsKey] as? NSNumber).intValue
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(channels)))
        let frames = AVAudioFrameCount(seconds * rate)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        for channel in 0..<channels {
            for frame in 0..<Int(frames) { buffer.floatChannelData![channel][frame] = Float(0.25 * sin(Double(frame) / 10)) }
        }
        try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false).write(from: buffer)
        return url
    }

    private static func directory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-flush-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    @Test(arguments: formats.indices)
    func theSilenceIsInItsSourcesFormat(_ index: Int) async throws {
        let (_, settings, pathExtension) = Self.formats[index]
        let directory = try Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let asset = AVURLAsset(url: try Self.file(settings, pathExtension: pathExtension, seconds: 0.5, in: directory))
        let source = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let format = try #require(try await RetimedSoundFlush.format(of: source))
        let silence = try #require(try await RetimedSoundFlush.silence(like: format))
        let written = try #require(try await RetimedSoundFlush.format(of: silence.track))
        #expect(written.matches(format))
        #expect(silence.range.duration.seconds > RetimedSoundFlush.length.seconds)
    }

    @Test func aFormatOfAnotherSampleLayoutDoesNotMatch() {
        var float = AudioStreamBasicDescription()
        float.mFormatID = kAudioFormatLinearPCM
        float.mSampleRate = 48_000
        float.mChannelsPerFrame = 2
        float.mBitsPerChannel = 32
        float.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked
        var int16 = float
        int16.mBitsPerChannel = 16
        int16.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked
        var otherRate = float
        otherRate.mSampleRate = 44_100
        let a = RetimedSoundFlush.Format(description: float)
        #expect(a.matches(RetimedSoundFlush.Format(description: float)))
        #expect(!a.matches(RetimedSoundFlush.Format(description: int16)))
        #expect(!a.matches(RetimedSoundFlush.Format(description: otherRate)))
    }

    /// A composition `length` seconds long whose one retimed sound, at
    /// `rate` times its speed, starts at `at` and lasts `seconds` on the
    /// timeline.
    private static func composition(
        soundAt at: Double, lasting seconds: Double, rate: Double = 0.5, length: Double, in directory: URL
    ) async throws -> (AVMutableComposition, AVMutableCompositionTrack, AVAssetTrack, [AVURLAsset]) {
        let (_, settings, pathExtension) = formats[0]
        let sound = AVURLAsset(url: try file(settings, pathExtension: pathExtension, seconds: seconds * rate, in: directory))
        let filler = AVURLAsset(url: try file(settings, pathExtension: pathExtension, seconds: length, in: directory))
        let source = try #require(try await sound.loadTracks(withMediaType: .audio).first)
        let fillerTrack = try #require(try await filler.loadTracks(withMediaType: .audio).first)
        let composition = AVMutableComposition()
        let track = try #require(composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
        let start = CMTime(seconds: at, preferredTimescale: 48_000)
        let range = try await source.load(.timeRange)
        try track.insertTimeRange(range, of: source, at: start)
        track.scaleTimeRange(CMTimeRange(start: start, duration: range.duration), toDuration: CMTime(seconds: seconds, preferredTimescale: 48_000))
        let other = try #require(composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
        try other.insertTimeRange(try await fillerTrack.load(.timeRange), of: fillerTrack, at: .zero)
        return (composition, track, source, [sound, filler])
    }

    private static func soundEnd(of track: AVCompositionTrack) -> Double {
        track.segments.last { !$0.isEmpty }.map { CMTimeRangeGetEnd($0.timeMapping.target).seconds } ?? 0
    }

    /// The scaled segment's end and its speed, and where the track's
    /// silence ends.
    private static func layout(of track: AVCompositionTrack) throws -> (soundEnd: Double, rate: Double, silenceEnd: Double) {
        let segments = track.segments.filter { !$0.isEmpty }
        let scaled = try #require(segments.first)
        let mapping = scaled.timeMapping
        return (CMTimeRangeGetEnd(mapping.target).seconds, mapping.source.duration.seconds / mapping.target.duration.seconds, soundEnd(of: track))
    }

    @Test func silenceFollowsTheSoundWithoutLengtheningTheComposition() async throws {
        let directory = try Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (composition, track, source, assets) = try await Self.composition(soundAt: 0.5, lasting: 1, length: 3, in: directory)
        try await RetimedSoundFlush.flush([.init(track: track, source: source, pitch: .spectral)], in: composition)
        #expect(abs(composition.duration.seconds - 3) < 1e-4)
        let last = try #require(track.segments.last)
        #expect(abs(last.timeMapping.target.start.seconds - 1.5) < 1e-4)
        #expect(abs(Self.soundEnd(of: track) - 1.75) < 1e-4)
        // At its own speed.
        #expect(last.timeMapping.source.duration == last.timeMapping.target.duration)
        withExtendedLifetime(assets) {}
    }

    @Test func silenceNearTheEndStopsThere() async throws {
        let directory = try Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (composition, track, source, assets) = try await Self.composition(soundAt: 1.9, lasting: 1, length: 3, in: directory)
        try await RetimedSoundFlush.flush([.init(track: track, source: source, pitch: .spectral)], in: composition)
        #expect(abs(composition.duration.seconds - 3) < 1e-4)
        let layout = try Self.layout(of: track)
        #expect(abs(layout.soundEnd - 2.9) < 1e-4)
        #expect(abs(layout.silenceEnd - 3) < 1e-4)
        withExtendedLifetime(assets) {}
    }

    /// Slowed, keeping its pitch, sound too near the end is cut to make the
    /// tenth of a second that drains it, at the speed it played.
    @Test func slowedSoundEndingWithTheCompositionIsCutToMakeRoom() async throws {
        let directory = try Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (composition, track, source, assets) = try await Self.composition(soundAt: 2, lasting: 1, length: 3, in: directory)
        try await RetimedSoundFlush.flush([.init(track: track, source: source, pitch: .spectral)], in: composition)
        #expect(abs(composition.duration.seconds - 3) < 1e-4)
        let layout = try Self.layout(of: track)
        #expect(abs(layout.soundEnd - 2.9) < 1e-4)
        #expect(abs(layout.rate - 0.5) < 1e-3)
        #expect(abs(layout.silenceEnd - 3) < 1e-4)
        withExtendedLifetime(assets) {}
    }

    /// Changing pitch, it is cut always, by 40 ms, or the read would stall
    /// (F143).
    @Test func spedUpSoundChangingPitchEndingWithTheCompositionIsCutToMakeRoom() async throws {
        let directory = try Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (composition, track, source, assets) = try await Self.composition(soundAt: 2, lasting: 1, rate: 2, length: 3, in: directory)
        try await RetimedSoundFlush.flush([.init(track: track, source: source, pitch: .varispeed)], in: composition)
        let layout = try Self.layout(of: track)
        #expect(abs(layout.soundEnd - 2.96) < 1e-4)
        #expect(abs(layout.rate - 2) < 1e-3)
        #expect(abs(layout.silenceEnd - 3) < 1e-4)
        withExtendedLifetime(assets) {}
    }

    /// Sped up, keeping its pitch, it would lose less undrained than the
    /// cut, so it is left as it was.
    @Test func spedUpSoundKeepingPitchEndingWithTheCompositionIsLeft() async throws {
        let directory = try Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (composition, track, source, assets) = try await Self.composition(soundAt: 2, lasting: 1, rate: 2, length: 3, in: directory)
        let segments = track.segments.count
        try await RetimedSoundFlush.flush([.init(track: track, source: source, pitch: .spectral)], in: composition)
        #expect(track.segments.count == segments)
        #expect(abs(Self.soundEnd(of: track) - 3) < 1e-4)
        withExtendedLifetime(assets) {}
    }

    /// AC-3 can't be encoded, so no silence can be written in it: the
    /// clip's own file follows its sound instead, unscaled, from where the
    /// clip's sound ends in it, and `flush` says where its sound ends.
    @Test func soundWhoseSilenceCantBeWrittenGoesOnWithItsOwnFile() async throws {
        let directory = try Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let sound = AVURLAsset(url: TestFixtures.ac3Tone)
        let source = try #require(try await sound.loadTracks(withMediaType: .audio).first)
        let format = try #require(try await RetimedSoundFlush.format(of: source))
        #expect(try await RetimedSoundFlush.silence(like: format) == nil)
        let composition = AVMutableComposition()
        let track = try #require(composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
        let half = CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 2))
        try track.insertTimeRange(half, of: source, at: .zero)
        track.scaleTimeRange(CMTimeRange(start: .zero, duration: half.duration), toDuration: CMTime(value: 1, timescale: 1))
        let filler = AVURLAsset(url: try Self.file(Self.formats[0].settings, pathExtension: "caf", seconds: 3, in: directory))
        let fillerTrack = try #require(try await filler.loadTracks(withMediaType: .audio).first)
        let other = try #require(composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
        try other.insertTimeRange(try await fillerTrack.load(.timeRange), of: fillerTrack, at: .zero)

        let ends = try await RetimedSoundFlush.flush([.init(track: track, source: source, pitch: .spectral)], in: composition)
        #expect(ends[track.trackID].map { abs($0.seconds - 1) < 1e-4 } == true)
        let last = try #require(track.segments.last)
        #expect(last.sourceURL == TestFixtures.ac3Tone)
        #expect(abs(last.timeMapping.target.start.seconds - 1) < 1e-4)
        #expect(abs(last.timeMapping.source.start.seconds - 0.5) < 1e-4)
        #expect(abs(last.timeMapping.target.duration.seconds - 0.25) < 1e-4)
        #expect(last.timeMapping.source.duration == last.timeMapping.target.duration)
        withExtendedLifetime([sound, filler]) {}
    }

    /// An export's own copy drains sound that ends with the timeline past
    /// its end, as long as any other, and gives a mix no longer for it
    /// (code-review-notes.md, F249).
    @Test func anExportReadsSoundEndingWithTheTimelineDrainedPastIt() async throws {
        let url = try AudioMixSupport.tone(frequency: 440, seconds: 4)
        defer { try? FileManager.default.removeItem(at: url) }
        var (project, clipID, _) = try AudioMixSupport.project(playing: url, seconds: 4)
        let t = project.rootTimelineID
        project.editClip(clipID, in: t) { clip in
            clip.time.speed = AnimatedValue(200)
            clip.time.sound = .changePitch
        }
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t)
        let entry = try #require(composed.audioTracks.first)
        let track = try #require(entry.track as? AVCompositionTrack)
        let soundEnd = try #require(entry.soundEnd).seconds
        #expect(entry.isDrained)
        let length = composed.composition.duration.seconds
        #expect(abs(length - soundEnd - 0.04) < 1e-3)
        let mix = try await TapFreeMix.prepare(composed, curves: MixCurves(MixCurves.of(project)), sampleRate: 48_000)
        let read = try #require(mix.tracks.first?.reading as? AVCompositionTrack)
        #expect(read.trackID == track.trackID)
        #expect(abs(Self.soundEnd(of: read) - soundEnd - RetimedSoundFlush.length.seconds) < 1e-3)
        // The timeline's own is as it was.
        #expect(abs(Self.soundEnd(of: track) - length) < 1e-3)
        #expect(composed.composition.duration.seconds == length)
        let samples = try await SampleReading.run { _ in
            var samples: [Float] = []
            try mix.read { left, _, count, _ in samples += UnsafeBufferPointer(start: left, count: count) }
            return samples
        }
        #expect(samples.count == Int((length * 48_000).rounded()))
        let end = Int((soundEnd * 48_000).rounded())
        #expect((samples[(end - 2_400)..<(end - 480)].map(abs).max() ?? 0) > 0.2)
        #expect((samples[(end + 48)...].map(abs).max() ?? 1) == 0)
    }

    /// A frame of picture after a sped-up clip is too short for silence to
    /// drain its sound, which rang on into it, in an export too
    /// (code-review-notes.md, F204).
    @Test func soundWithNoRoomToDrainStopsAtItsEnd() async throws {
        let url = try AudioMixSupport.tone(frequency: 440, seconds: 4)
        defer { try? FileManager.default.removeItem(at: url) }
        var (project, clipID, _) = try AudioMixSupport.project(playing: url, seconds: 4)
        let t = project.rootTimelineID
        project.timelines[0].frameRate = 30
        project.editClip(clipID, in: t) { clip in
            clip.time.speed = AnimatedValue(200)
            clip.time.sound = .keepPitch
        }
        let added = project.addShapeLayer(.ellipse, to: t, duration: CMTime(value: 61, timescale: 30))
        try #require(added != nil)
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t)
        #expect(composed.audioTracks.map(\.isDrained) == [false])
        let mix = try await TapFreeMix.prepare(composed, curves: MixCurves(MixCurves.of(project)), sampleRate: 48_000)
        let samples = try await SampleReading.run { _ in
            var samples: [Float] = []
            try mix.read { left, _, count, _ in samples += UnsafeBufferPointer(start: left, count: count) }
            return samples
        }
        #expect(samples.count == 97_600)
        let before = samples[90_000..<96_000].map(abs).max() ?? 0
        let after = samples[96_000...].map(abs).max() ?? 1
        #expect(before > 0.2)
        #expect(after == 0, "it rang on past its end: \(after)")
    }
}
