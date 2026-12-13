import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Sped-up compressed sound plays from a decoded copy, which stalls no read
/// (F147, code-review-notes.md): the copy holds the file's sound, sample for
/// sample at its own rate and channels, and only sped-up clips of compressed
/// files play from it. That the stalling exports now finish is
/// `ExportReachTests`' (32 times keeping pitch, 12 times from 16 kHz).
@Suite(.serialized)
struct DecodedSoundCopiesTests {
    /// A second of a 440 Hz tone, a little different on each channel, as
    /// AAC at `rate` (or as `settings` say).
    static func tone(
        seconds: Double = 1, rate: Double = 48_000, channels: Int = 2, layout: AudioChannelLayoutTag? = nil,
        settings extra: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC], in directory: URL, name: String = "tone.m4a"
    ) throws -> URL {
        let channelLayout = layout.flatMap { AVAudioChannelLayout(layoutTag: $0) }
        let format = try #require(channelLayout.map { AVAudioFormat(standardFormatWithSampleRate: rate, channelLayout: $0) }
            ?? AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(channels)))
        let frames = Int(seconds * rate)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        buffer.frameLength = AVAudioFrameCount(frames)
        for channel in 0..<channels {
            for frame in 0..<frames {
                buffer.floatChannelData![channel][frame] = Float(0.25 / Double(channel + 1) * sin(2 * Double.pi * 440 * Double(frame) / rate))
            }
        }
        var settings = extra
        settings[AVSampleRateKey] = rate
        settings[AVNumberOfChannelsKey] = channels
        if let channelLayout {
            settings[AVChannelLayoutKey] = Data(bytes: channelLayout.layout, count: MemoryLayout<AudioChannelLayout>.size)
        }
        let url = directory.appending(path: name)
        // Closed, and so finished, before it is read.
        try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false).write(from: buffer)
        return url
    }

    /// A file's sound decoded, interleaved, with its rate and channels.
    static func decoded(_ url: URL) async throws -> (samples: [Float], rate: Double, channels: Int) {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(output)
        #expect(reader.startReading())
        var samples: [Float] = [], rate = 0.0, channels = 0
        try await OffPool.run {
            while let sample = output.copyNextSampleBuffer() {
                guard let block = CMSampleBufferGetDataBuffer(sample),
                      let description = CMSampleBufferGetFormatDescription(sample),
                      let basic = CMAudioFormatDescriptionGetStreamBasicDescription(description) else { continue }
                rate = basic.pointee.mSampleRate
                channels = Int(basic.pointee.mChannelsPerFrame)
                var chunk = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
                _ = chunk.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
                samples += chunk
            }
        }
        #expect(reader.status == .completed)
        return (samples, rate, channels)
    }

    private static func directory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-decoded-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func removeCopy(of url: URL) {
        if let name = DecodedSoundCopies.cacheName(for: url) {
            try? FileManager.default.removeItem(at: StereoProxies.folder.appending(path: name))
        }
    }

    /// The copy is linear PCM holding what the file decodes to, frame for
    /// frame at the same times, to 24-bit rounding.
    @Test(arguments: [(48_000.0, 2), (16_000.0, 1)])
    func aCopyHoldsTheFilesSoundAsPCM(rate: Double, channels: Int) async throws {
        let directory = try Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try Self.tone(rate: rate, channels: channels, in: directory)
        defer { Self.removeCopy(of: url) }
        let info = try await MediaTrackCache.shared.info(for: url)
        #expect(!info.audioIsLinearPCM)
        let copy = try #require(try await DecodedSoundCopies.decoded(for: info))
        #expect(copy.audioIsLinearPCM)
        #expect(copy.audioChannels == channels)
        #expect(abs(copy.audioRange.duration.seconds - info.audioRange.duration.seconds) < 1 / rate)

        let original = try await Self.decoded(url), copied = try await Self.decoded(copy.url)
        #expect(copied.rate == rate && copied.channels == channels)
        #expect(copied.samples.count == original.samples.count)
        let worst = zip(original.samples, copied.samples).map { abs($0 - $1) }.max() ?? 1
        #expect(worst < 1e-6, "differs by \(worst)")
        #expect((original.samples.map(abs).max() ?? 0) > 0.2)
    }

    /// Past stereo, the copy keeps which channel is which.
    @Test func aCopyOfSurroundKeepsItsLayout() async throws {
        let directory = try Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try Self.tone(channels: 6, layout: kAudioChannelLayoutTag_AAC_5_1, in: directory)
        defer { Self.removeCopy(of: url) }
        let copy = try #require(try await DecodedSoundCopies.decoded(for: try await MediaTrackCache.shared.info(for: url)))
        #expect(copy.audioChannels == 6)
        let layouts = try await (try #require(copy.audio)).load(.formatDescriptions).compactMap { description -> AudioChannelLayoutTag? in
            var size = 0
            return CMAudioFormatDescriptionGetChannelLayout(description, sizeOut: &size)?.pointee.mChannelLayoutTag
        }
        let original = try await (try #require(try await MediaTrackCache.shared.info(for: url).audio)).load(.formatDescriptions)
            .compactMap { description -> AudioChannelLayoutTag? in
                var size = 0
                return CMAudioFormatDescriptionGetChannelLayout(description, sizeOut: &size)?.pointee.mChannelLayoutTag
            }
        #expect(!layouts.isEmpty && layouts == original)
        let (original6, copied6) = (try await Self.decoded(url), try await Self.decoded(copy.url))
        #expect(original6.samples.count == copied6.samples.count)
        #expect((zip(original6.samples, copied6.samples).map { abs($0 - $1) }.max() ?? 1) < 1e-6)
    }

    /// The files each clip's sound is read from in its composition.
    private static func sources(of project: EditingProject) async throws -> [URL] {
        sources(of: try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID))
    }

    /// Leaving out the silence that drains a retimed track
    /// (`RetimedSoundFlush`), which has a file of its own.
    private static func sources(of composed: ComposedTimeline) -> [URL] {
        composed.audioTracks.flatMap { ($0.track as? AVCompositionTrack)?.segments ?? [] }
            .compactMap { $0.isEmpty ? nil : $0.sourceURL?.standardizedFileURL }
            .filter { !$0.lastPathComponent.hasPrefix("silence-") }
    }

    /// From a compressed file, an export reads a clip's sound from the
    /// copy at any speed; from linear PCM, from its file.
    @Test(arguments: [
        ("sped up, from AAC", 400.0, true, true),
        ("sped up changing pitch, from AAC", -400.0, true, true),
        ("slowed, from AAC", 50.0, true, true),
        ("at its own speed, from AAC", 100.0, true, true),
        ("sped up, from linear PCM", 400.0, false, false),
    ])
    func compressedSoundPlaysFromACopy(_ name: String, speed: Double, compressed: Bool, copied: Bool) async throws {
        let directory = try Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = compressed
            ? try Self.tone(seconds: 4, in: directory)
            : try Self.tone(seconds: 4, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
                                                   AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false],
                            in: directory, name: "tone.caf")
        defer { Self.removeCopy(of: url) }
        let sound = ExportReachTests.Sound(tone: 4, to: abs(speed) >= 100 ? 4 : 1, speed: abs(speed), changesPitch: speed < 0)
        var project = try await ExportReachTests.project(ExportReachTests.Case(name: name, sounds: [sound], heard: []), in: directory)
        let index = try #require(project.clips.firstIndex { $0.name == "Sound 0" })
        project.clips[index].url = url
        let sources = try await Self.sources(of: project)
        #expect(!sources.isEmpty)
        let copy = StereoProxies.folder.appending(path: try #require(DecodedSoundCopies.cacheName(for: url))).standardizedFileURL
        #expect(sources.allSatisfy { $0 == (copied ? copy : url.standardizedFileURL) }, "\(sources)")
    }

    /// The viewer doesn't wait for the copy of sound at its own speed: it
    /// reads the file, has the copy made, and its next build plays from it.
    @Test func theViewerReadsTheFileUntilItsCopyIsMade() async throws {
        let directory = try Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try Self.tone(seconds: 4, in: directory)
        defer { Self.removeCopy(of: url) }
        let sound = ExportReachTests.Sound(tone: 4, to: 1, speed: 100)
        var project = try await ExportReachTests.project(ExportReachTests.Case(name: "viewer", sounds: [sound], heard: []), in: directory)
        let index = try #require(project.clips.firstIndex { $0.name == "Sound 0" })
        project.clips[index].url = url
        let copy = StereoProxies.folder.appending(path: try #require(DecodedSoundCopies.cacheName(for: url))).standardizedFileURL

        let first = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID, forPreview: true)
        #expect(Self.sources(of: first).allSatisfy { $0 == url.standardizedFileURL })
        try await waitUntil("the copy to be made", limit: .seconds(30)) { FileManager.default.fileExists(atPath: copy.path) }
        let next = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID, forPreview: true)
        let sources = Self.sources(of: next)
        #expect(!sources.isEmpty && sources.allSatisfy { $0 == copy }, "\(sources)")
    }

    /// Without its copy, an export of sped-up compressed sound would stall:
    /// it stops and says why, while the viewer goes on playing the file.
    @Test func aCopyThatCantBeMadeStopsTheExport() async throws {
        let directory = try Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try Self.tone(seconds: 4, in: directory)
        let sound = ExportReachTests.Sound(tone: 4, speed: 400)
        var project = try await ExportReachTests.project(ExportReachTests.Case(name: "unmade", sounds: [sound], heard: []), in: directory)
        let index = try #require(project.clips.firstIndex { $0.name == "Sound 0" })
        project.clips[index].url = url
        // A folder where the copy goes: it is taken for the copy, and
        // reading it fails.
        let copy = StereoProxies.folder.appending(path: try #require(DecodedSoundCopies.cacheName(for: url)), directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: copy) }

        await #expect(throws: CompositionError.self) {
            _ = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        }
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID, forPreview: true)
        let sources = Self.sources(of: composed)
        #expect(!sources.isEmpty && sources.allSatisfy { $0 == url.standardizedFileURL })
    }
}
