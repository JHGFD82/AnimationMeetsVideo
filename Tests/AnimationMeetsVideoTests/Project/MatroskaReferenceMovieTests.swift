import AVFoundation
import CoreMedia
import CryptoKit
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// A Matroska fixture and the reference movie made from it, deleted when
/// the test is done.
private struct Made {
    var mkv: URL
    var movie: URL
    var source: MatroskaFixture.Source
    var index: MatroskaIndex

    static func make(_ options: MatroskaFixture.Options = .init()) async throws -> Made {
        let name = "amv-mkv-\(UUID().uuidString)"
        let mkv = FileManager.default.temporaryDirectory.appending(path: "\(name).mkv")
        let movie = FileManager.default.temporaryDirectory.appending(path: "\(name).mov")
        let source = try await MatroskaFixture.write(to: mkv, options: options)
        let index = try MatroskaIndex.read(mkv)
        try MatroskaReferenceMovie.write(index: index, source: mkv, to: movie)
        return Made(mkv: mkv, movie: movie, source: source, index: index)
    }

    func remove() {
        for url in [mkv, movie, source.movie] { try? FileManager.default.removeItem(at: url) }
    }
}

/// When the white frame is shown, and when the beep is first heard, read
/// from the movie as the app reads media.
private func flashAndBeep(_ url: URL) async throws -> (flash: Double, beep: Double) {
    let asset = AVURLAsset(url: url)
    let reader = try AVAssetReader(asset: asset)
    let video = AVAssetReaderTrackOutput(
        track: try #require(try await asset.loadTracks(withMediaType: .video).first),
        outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    )
    let sound = AVAssetReaderTrackOutput(
        track: try #require(try await asset.loadTracks(withMediaType: .audio).first),
        outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
                         AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1]
    )
    reader.add(video)
    reader.add(sound)
    try #require(reader.startReading())
    var flash: Double?
    try await OffPool.run {
        while let buffer = video.copyNextSampleBuffer() {
            guard flash == nil, let pixels = CMSampleBufferGetImageBuffer(buffer) else { continue }
            CVPixelBufferLockBaseAddress(pixels, .readOnly)
            let center = CVPixelBufferGetBaseAddress(pixels)!.load(
                fromByteOffset: CVPixelBufferGetBytesPerRow(pixels) * MatroskaFixture.height / 2 + MatroskaFixture.width * 2,
                as: UInt8.self
            )
            CVPixelBufferUnlockBaseAddress(pixels, .readOnly)
            if center > 200 { flash = CMSampleBufferGetPresentationTimeStamp(buffer).seconds }
        }
    }
    var beep: Double?
    try await OffPool.run {
        while let buffer = sound.copyNextSampleBuffer() {
            guard beep == nil, let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            var samples = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            _ = samples.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
            if let first = samples.firstIndex(where: { abs($0) > 0.05 }) {
                beep = CMSampleBufferGetPresentationTimeStamp(buffer).seconds + Double(first) / MatroskaFixture.sampleRate
            }
        }
    }
    return (try #require(flash), try #require(beep))
}

/// Every decoded frame's time and a hash of its pixels.
private func decodedFrames(_ url: URL) async throws -> [(time: Double, hash: String)] {
    let asset = AVURLAsset(url: url)
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(
        track: try #require(try await asset.loadTracks(withMediaType: .video).first),
        outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    )
    reader.add(output)
    try #require(reader.startReading())
    var frames: [(Double, String)] = []
    try await OffPool.run {
        while let buffer = output.copyNextSampleBuffer(), let pixels = CMSampleBufferGetImageBuffer(buffer) {
            CVPixelBufferLockBaseAddress(pixels, .readOnly)
            let data = Data(bytes: CVPixelBufferGetBaseAddress(pixels)!, count: CVPixelBufferGetDataSize(pixels))
            CVPixelBufferUnlockBaseAddress(pixels, .readOnly)
            frames.append((CMSampleBufferGetPresentationTimeStamp(buffer).seconds, SHA256.hash(data: data).description))
        }
    }
    try #require(reader.status == .completed)
    return frames
}

@Suite(.serialized) struct MatroskaReferenceMovieTests {
    @Test func indexFindsEveryFrameWhereItsBytesAre() async throws {
        let made = try await Made.make()
        defer { made.remove() }
        let bytes = try Data(contentsOf: made.mkv)

        let video = try #require(made.index.tracks.first { $0.kind == .video })
        let sound = try #require(made.index.tracks.first { $0.kind == .audio })
        #expect(video.codecID == "V_MPEG4/ISO/AVC")
        #expect(video.frames.map { bytes[$0.offset..<($0.offset + $0.size)] } == made.source.video.map { $0.data[...] })
        #expect(video.frames.map(\.isKey) == made.source.video.map(\.isKey))
        #expect(sound.frames.map { bytes[$0.offset..<($0.offset + $0.size)] } == made.source.sound.map { $0.data[...] })
        #expect(sound.codecDelay > 0)
    }

    @Test(arguments: [
        MatroskaFixture.Options(lacing: .xiph),
        MatroskaFixture.Options(lacing: .ebml),
        MatroskaFixture.Options(unknownSizeClusters: true),
        MatroskaFixture.Options(blockGroups: true),
    ])
    func indexReadsEveryWayOfStoringFrames(_ options: MatroskaFixture.Options) async throws {
        let made = try await Made.make(options)
        defer { made.remove() }
        let bytes = try Data(contentsOf: made.mkv)

        let video = try #require(made.index.tracks.first { $0.kind == .video })
        let sound = try #require(made.index.tracks.first { $0.kind == .audio })
        #expect(video.frames.map { bytes[$0.offset..<($0.offset + $0.size)] } == made.source.video.map { $0.data[...] })
        #expect(video.frames.map(\.isKey) == made.source.video.map(\.isKey))
        #expect(sound.frames.map { bytes[$0.offset..<($0.offset + $0.size)] } == made.source.sound.map { $0.data[...] })
    }

    @Test func movieHoldsOnlyTheIndex() async throws {
        let made = try await Made.make()
        defer { made.remove() }

        // It points at the Matroska file, and none of the frames are in it.
        let movie = try Data(contentsOf: made.movie)
        #expect(movie.range(of: Data(made.mkv.lastPathComponent.utf8)) != nil)
        let largest = try #require(made.source.video.max { $0.data.count < $1.data.count })
        #expect(movie.range(of: largest.data) == nil)
        #expect(movie.count < (try Data(contentsOf: made.mkv)).count)
    }

    @Test func movieDecodesTheSameFramesAtTheSameTimes() async throws {
        let made = try await Made.make()
        defer { made.remove() }

        let original = try await decodedFrames(made.source.movie)
        let referenced = try await decodedFrames(made.movie)
        #expect(referenced.count == MatroskaFixture.frames)
        #expect(referenced.map(\.hash) == original.map(\.hash))
        #expect(zip(referenced, original).allSatisfy { abs($0.time - $1.time) < 0.000_1 })

        let asset = AVURLAsset(url: made.movie)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        #expect(try await track.load(.nominalFrameRate) == Float(MatroskaFixture.fps))
        #expect(try await track.load(.timeRange) == CMTimeRange(start: .zero, duration: CMTime(value: 2, timescale: 1)))
    }

    @Test(arguments: [
        MatroskaFixture.Options(sound: .aac, priming: .codecDelay),
        MatroskaFixture.Options(sound: .aac, priming: .videoStartsLater),
        MatroskaFixture.Options(sound: .flac),
        MatroskaFixture.Options(sound: .opus),
    ])
    func soundStaysInSyncWithThePicture(_ options: MatroskaFixture.Options) async throws {
        let made = try await Made.make(options)
        defer { made.remove() }

        let (flash, beep) = try await flashAndBeep(made.movie)
        // Matroska keeps times to the millisecond.
        #expect(abs(beep - flash) < 0.001_5, "flash at \(flash), beep at \(beep)")
        let late = options.priming == .videoStartsLater ? Double(made.source.priming) / MatroskaFixture.sampleRate : 0
        #expect(abs(flash - (1 + late)) < 0.001_5)
    }

    @Test func movieWorksInACompositionAndFrameByFrame() async throws {
        let made = try await Made.make()
        defer { made.remove() }
        let asset = AVURLAsset(url: made.movie)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let (_, shown) = try await generator.image(at: CMTime(value: 37, timescale: 25))
        #expect(shown == CMTime(value: 37, timescale: 25))

        let composition = AVMutableComposition()
        try await composition.insertTimeRange(
            CMTimeRange(start: CMTime(value: 1, timescale: 2), duration: CMTime(value: 1, timescale: 1)), of: asset, at: .zero
        )
        let output = FileManager.default.temporaryDirectory.appending(path: "amv-mkv-export-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: output) }
        let session = try #require(AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleProRes422LPCM))
        try await session.export(to: output, as: .mov)
        let exported = AVURLAsset(url: output)
        #expect(abs(try await exported.load(.duration).seconds - 1) < 0.001)
        #expect(try await exported.loadTracks(withMediaType: .audio).count == 1)
    }

    /// An open GOP's keyframe (F162): frames shown before it follow it,
    /// and need the pictures before it. Marked a full sync sample, a read
    /// starting after it began decoding there and failed outright
    /// (-11821, Cannot Decode), so renders of that stretch failed and the
    /// viewer went black or stalled after a seek into it. It is a partial
    /// sync sample, so a read starts at the keyframe before.
    @Test func aReadAfterAnOpenKeyframeDecodesFromTheKeyframeBefore() async throws {
        let made = try await Made.make(MatroskaFixture.Options(openKeyframeFrom: 1.2))
        defer { made.remove() }
        // The keyframe the fixture marked: the first from 1.2 s that a
        // frame shown before it follows. A later one can be the encoder's
        // own, closed, and rightly a full sync sample.
        let video = made.source.video
        let position = try #require(video.indices.dropLast().first { video[$0].isKey && video[$0].time >= 1.2 && video[$0 + 1].time < video[$0].time })
        let open = made.source.video[position].time
        let asset = AVURLAsset(url: made.movie)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)

        // Found by its place in decode order, which the movie keeps: the
        // cursor's times are the media's, before the track's edit.
        let sync = try await OffPool.run { () -> (full: Bool, partial: Bool)? in
            guard let cursor = track.makeSampleCursorAtFirstSampleInDecodeOrder(),
                  cursor.stepInDecodeOrder(byCount: Int64(position)) == Int64(position)
            else { return nil }
            let info = cursor.currentSampleSyncInfo
            return (info.sampleIsFullSync.boolValue, info.sampleIsPartialSync.boolValue)
        }
        #expect(sync?.full == false && sync?.partial == true, "open keyframe at \(open) s: \(String(describing: sync))")

        // A read from just after it, against the original movie's frames.
        let range = CMTimeRange(start: CMTime(seconds: open + 0.02, preferredTimescale: 1_000), duration: CMTime(value: 1, timescale: 4))
        func frames(_ url: URL) async throws -> (status: AVAssetReader.Status, error: String, hashes: [String]) {
            let asset = AVURLAsset(url: url)
            let reader = try AVAssetReader(asset: asset)
            reader.timeRange = range
            let output = AVAssetReaderTrackOutput(
                track: try #require(try await asset.loadTracks(withMediaType: .video).first),
                outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            )
            reader.add(output)
            try #require(reader.startReading())
            var hashes: [String] = []
            try await OffPool.run {
                while let buffer = output.copyNextSampleBuffer() {
                    guard let pixels = CMSampleBufferGetImageBuffer(buffer) else { continue }
                    CVPixelBufferLockBaseAddress(pixels, .readOnly)
                    let data = Data(bytes: CVPixelBufferGetBaseAddress(pixels)!, count: CVPixelBufferGetDataSize(pixels))
                    CVPixelBufferUnlockBaseAddress(pixels, .readOnly)
                    hashes.append(SHA256.hash(data: data).description)
                }
            }
            return (reader.status, reader.error.map { "\($0)" } ?? "", hashes)
        }
        let original = try await frames(made.source.movie)
        let referenced = try await frames(made.movie)
        #expect(referenced.status == .completed, "\(referenced.error)")
        #expect(!referenced.hashes.isEmpty)
        #expect(referenced.hashes == original.hashes)
    }

    @Test func refusesFilesItCantUse() throws {
        #expect(throws: MatroskaError.self) { try MatroskaIndex.read(Data("not a matroska file".utf8)) }

        var index = MatroskaIndex()
        index.tracks = [MatroskaIndex.Track(number: 1, kind: .video, codecID: "V_VP9")]
        let url = FileManager.default.temporaryDirectory.appending(path: "amv-mkv-\(UUID().uuidString).mov")
        #expect(throws: MatroskaError.self) { try MatroskaReferenceMovie.write(index: index, source: url, to: url) }
    }
}

@Suite struct MatroskaVideoTimingTests {
    private func track(frameNanoseconds: UInt64?) -> MatroskaIndex.Track {
        MatroskaIndex.Track(number: 1, kind: .video, codecID: "V_MPEG4/ISO/AVC", defaultDuration: frameNanoseconds)
    }

    @Test func millisecondTimesSnapToTheFramesOfACommonRate() throws {
        let timing = MatroskaReferenceMovie.VideoTiming(track: track(frameNanoseconds: 33_366_666), scale: 1_000_000, origin: 0)
        #expect(timing.timescale == 30_000_000)
        // Frame 100 of 29.97 fps is at 3336.67 ms, kept as 3337.
        #expect(CMTime(value: try timing.value(for: 3_337), timescale: timing.timescale) == CMTime(value: 100_100, timescale: 30_000))
    }

    @Test func thirtyIsntTakenForTwentyNineNineSeven() throws {
        let timing = MatroskaReferenceMovie.VideoTiming(track: track(frameNanoseconds: 33_333_333), scale: 1_000_000, origin: 0)
        #expect(CMTime(value: try timing.value(for: 3_333), timescale: timing.timescale) == CMTime(value: 100, timescale: 30))
    }

    @Test func aTrackThatStartsBetweenFramesKeepsItsStart() throws {
        let timing = MatroskaReferenceMovie.VideoTiming(track: track(frameNanoseconds: 40_000_000), scale: 1_000_000, origin: 21)
        #expect(CMTime(value: try timing.value(for: 21), timescale: timing.timescale) == CMTime(value: 21, timescale: 1_000))
        #expect(CMTime(value: try timing.value(for: 61), timescale: timing.timescale) == CMTime(value: 61, timescale: 1_000))
    }

    @Test func otherRatesKeepTheFilesTimes() throws {
        let timing = MatroskaReferenceMovie.VideoTiming(track: track(frameNanoseconds: nil), scale: 1_000_000, origin: 0)
        #expect(timing.timescale == 1_000)
        #expect(try timing.value(for: 1_234) == 1_234)
    }
}

/// Matroska files come from outside, so numbers a file makes up (sizes,
/// counts, times) that don't fit fail the import instead of trapping.
@Suite struct MatroskaMalformedFileTests {
    /// A file with `entries` as its tracks and `clusters` after them.
    private func file(tracks entries: [[Data]], clusters: [Data] = []) -> Data {
        var file = EBMLWriter.element(0x1A45DFA3, [EBMLWriter.string(0x4282, "matroska")])
        var segment = [EBMLWriter.element(0x1654AE6B, entries.map { EBMLWriter.element(0xAE, $0) })]
        segment.append(contentsOf: clusters)
        file.append(EBMLWriter.element(0x18538067, segment))
        return file
    }

    private let videoTrack = [
        EBMLWriter.unsigned(0xD7, 1), EBMLWriter.unsigned(0x83, 1), EBMLWriter.string(0x86, "V_MPEG4/ISO/AVC"),
    ]

    /// A cluster at `time` holding one SimpleBlock of track 1 with `body`
    /// after its relative time and flags.
    private func cluster(time: UInt64, relative: Int16 = 0, flags: UInt8 = 0x80, body: [UInt8] = [0]) -> Data {
        let relativeBytes = withUnsafeBytes(of: relative.bigEndian) { Array($0) }
        let block = Data([0x81] + relativeBytes + [flags] + body)
        return EBMLWriter.element(0x1F43B675, [EBMLWriter.unsigned(0xE7, time), EBMLWriter.element(0xA3, block)])
    }

    @Test func aFileThatReadsIsReadAsBefore() throws {
        let index = try MatroskaIndex.read(file(tracks: [videoTrack], clusters: [cluster(time: 1_000, relative: -5)]))
        #expect(index.tracks.first?.frames.map(\.time) == [995])
    }

    @Test(arguments: [
        (UInt32(0xE0), UInt32(0xB0)), (0xE0, 0xBA), (0xE1, 0x9F), (0xE1, 0x6264),
    ])
    func sizesAndCountsBeyondTheSignedRangeAreMalformed(parent: UInt32, field: UInt32) {
        let track = videoTrack + [EBMLWriter.element(parent, [EBMLWriter.unsigned(field, UInt64.max)])]
        #expect(throws: MatroskaError.self) { try MatroskaIndex.read(file(tracks: [track])) }
    }

    @Test func aClusterTimeBeyondTheSignedRangeIsMalformed() {
        #expect(throws: MatroskaError.self) {
            try MatroskaIndex.read(file(tracks: [videoTrack], clusters: [cluster(time: UInt64(Int64.max) + 1)]))
        }
    }

    @Test func aBlockTimeThatOverflowsIsMalformed() {
        #expect(throws: MatroskaError.self) {
            try MatroskaIndex.read(file(tracks: [videoTrack], clusters: [cluster(time: UInt64(Int64.max) - 10, relative: 100)]))
        }
    }

    /// EBML lacing: 255 frames, the first of an enormous size and each
    /// next larger still, which added up would pass Int.max.
    @Test func laceSizesThatWouldOverflowAreMalformed() {
        let largest: [UInt8] = [0x01] + Array(repeating: 0xFF, count: 6) + [0xFE]
        var body: [UInt8] = [0xFE] + largest
        for _ in 0..<253 { body += largest }
        body += [0, 0, 0, 0]
        #expect(throws: MatroskaError.self) {
            try MatroskaIndex.read(file(tracks: [videoTrack], clusters: [cluster(time: 0, flags: 0x80 | 0x06, body: body)]))
        }
    }

    /// EBML lacing whose sizes run past the block: a block of 2 frames
    /// whose first size starts in its last byte, and one of 3 whose second
    /// does. Each left a backwards range that trapped, the app's crash.
    @Test(arguments: [[UInt8]([0x01, 0x40]), [0x02, 0x81, 0x40]])
    func laceSizesRunningPastTheBlockAreMalformed(body: [UInt8]) {
        #expect(throws: MatroskaError.self) {
            try MatroskaIndex.read(file(tracks: [videoTrack], clusters: [cluster(time: 0, flags: 0x86, body: body), cluster(time: 1)]))
        }
    }

    /// Fixed lacing of 256 frames over no bytes, and a block of nothing:
    /// frames of nothing aren't indexed, which a few bytes of each made
    /// hundreds of times over.
    @Test func framesOfNothingArentIndexed() throws {
        let laced = try MatroskaIndex.read(file(tracks: [videoTrack], clusters: [cluster(time: 0, flags: 0x84, body: [0xFF])]))
        #expect(laced.tracks.first?.frames.isEmpty == true)
        let empty = try MatroskaIndex.read(file(tracks: [videoTrack], clusters: [cluster(time: 0, body: [])]))
        #expect(empty.tracks.first?.frames.isEmpty == true)
    }

    /// A track's codec data claiming bytes past its track, in reach in
    /// the file: it would take in what follows, once for each such track.
    @Test func anElementLargerThanItsParentIsMalformed() {
        var overrun = EBMLWriter.id(0x63A2)
        overrun.append(EBMLWriter.size(1_000))
        overrun.append(Data([1, 2, 3]))
        let padding = cluster(time: 0, body: Array(repeating: 0, count: 2_000))
        #expect(throws: MatroskaError.self) {
            try MatroskaIndex.read(file(tracks: [videoTrack + [overrun]], clusters: [padding]))
        }
    }

    @Test func moreTracksThanAnyFileHasAreMalformed() {
        let tracks = Array(repeating: [EBMLWriter.unsigned(0xD7, 9)], count: 1_025)
        #expect(throws: MatroskaError.self) { try MatroskaIndex.read(file(tracks: tracks)) }
    }

    @Test func aTimestampScaleOfZeroIsMalformed() {
        var bad = EBMLWriter.element(0x1A45DFA3, [EBMLWriter.string(0x4282, "matroska")])
        bad.append(EBMLWriter.element(0x18538067, [
            EBMLWriter.element(0x1549A966, [EBMLWriter.unsigned(0x2AD7B1, 0)]),
            EBMLWriter.element(0x1654AE6B, [EBMLWriter.element(0xAE, videoTrack)]),
        ]))
        #expect(throws: MatroskaError.self) { try MatroskaIndex.read(bad) }
    }

    /// A small file with laced and unlaced blocks, cut at every length and
    /// with every byte set to 0x00, 0x01 and 0xFF in turn: each is read or
    /// refused, never a trap, which would end the test run.
    @Test func everyCutAndEveryChangedByteIsReadOrRefused() {
        let good = file(tracks: [videoTrack], clusters: [
            cluster(time: 0, flags: 0x86, body: [0x02, 0x82, 0xBF, 1, 2, 3, 4, 5, 6]),
            cluster(time: 40, flags: 0x82, body: [0x01, 0x02, 1, 2, 3, 4]),
            cluster(time: 80, flags: 0x84, body: [0x03, 1, 2, 3, 4]),
            cluster(time: 120),
        ])
        #expect((try? MatroskaIndex.read(good)) != nil)
        for length in 0..<good.count { _ = try? MatroskaIndex.read(good.prefix(length)) }
        for offset in good.indices {
            for byte: UInt8 in [0x00, 0x01, 0xFF] {
                var changed = good
                changed[offset] = byte
                _ = try? MatroskaIndex.read(changed)
            }
        }
    }

    // MARK: The movie's tracks

    private func pcm(channels: Int = 2, bitDepth: Int = 16, sampleRate: Double = 48_000) -> MatroskaIndex.Track {
        var track = MatroskaIndex.Track(number: 1, kind: .audio, codecID: "A_PCM/INT/LIT")
        track.channels = channels
        track.bitDepth = bitDepth
        track.sampleRate = sampleRate
        track.frames = [.init(offset: 0, size: 64, time: 0, isKey: true)]
        return track
    }

    private func plan(_ track: MatroskaIndex.Track) throws -> [MatroskaReferenceMovie.TrackPlan] {
        var index = MatroskaIndex()
        index.tracks = [track]
        return try MatroskaReferenceMovie.usableTracks(in: index, bytes: Data(count: 64))
    }

    @Test func aPCMTrackThatPlansIsPlannedAsBefore() throws {
        let plans = try plan(pcm())
        #expect(plans.first?.samples.first?.count == 16)
    }

    @Test func pcmWithNoChannelsIsRefused() {
        #expect(throws: MatroskaError.self) { try plan(pcm(channels: 0)) }
    }

    @Test func pcmWhoseFrameSizeOverflowsIsRefused() {
        #expect(throws: MatroskaError.self) { try plan(pcm(channels: Int(Int32.max), bitDepth: 32)) }
        #expect(throws: MatroskaError.self) { try plan(pcm(bitDepth: Int(UInt32.max) + 1)) }
    }

    /// A PCM block holding part of a sample was given a whole one, past
    /// its bytes and, at the file's end, past the file; and a sample size
    /// no PCM has made a frame hundreds of megabytes long.
    @Test func pcmBlocksOfPartSamplesAndOddSampleSizesAreRefused() {
        var partial = pcm()
        partial.frames = [.init(offset: 61, size: 3, time: 0, isKey: true)]
        #expect(throws: MatroskaError.self) { try plan(partial) }
        #expect(throws: MatroskaError.self) { try plan(pcm(bitDepth: 12)) }
        #expect(throws: MatroskaError.self) { try plan(pcm(bitDepth: 0x7FFF_FFF8)) }
    }

    @Test(arguments: [Double.infinity, 1e300, 0.25])
    func sampleRatesNoTimescaleHoldsAreRefused(rate: Double) {
        #expect(throws: MatroskaError.self) { try plan(pcm(sampleRate: rate)) }
    }

    @Test func soundTimesOutOfRangeAreMalformed() {
        var late = pcm()
        late.frames[0].time = Int64.max
        #expect(throws: MatroskaError.self) { try plan(late) }
        // A priming of centuries, at a rate high enough that in samples it
        // passes Int64.
        var primed = pcm(sampleRate: 1e9)
        primed.codecDelay = UInt64.max
        #expect(throws: MatroskaError.self) { try plan(primed) }
    }

    @Test func videoSizesBeyondThirtyTwoBitsAreRefused() {
        var track = MatroskaIndex.Track(number: 1, kind: .video, codecID: "V_MPEG4/ISO/AVC", codecPrivate: Data([1]))
        track.pixelWidth = Int(Int32.max) + 1
        track.pixelHeight = 72
        #expect(throws: MatroskaError.self) { try plan(track) }
    }

    @Test func videoTimesOutOfRangeAreMalformed() {
        for duration: UInt64? in [nil, 40_000_000] {
            let track = MatroskaIndex.Track(number: 1, kind: .video, codecID: "V_MPEG4/ISO/AVC", defaultDuration: duration)
            let timing = MatroskaReferenceMovie.VideoTiming(track: track, scale: 1_000_000, origin: 0)
            #expect(throws: MatroskaError.self) { try timing.value(for: Int64.max) }
            #expect(throws: MatroskaError.self) { try timing.value(for: Int64.min) }
        }
    }
}

@Suite struct FLACConfigurationTests {
    @Test func readsBlockSizesFromFrameHeaders() {
        // Sync code, then the block size code in the high nibble.
        #expect(FLACConfiguration.blockSize(of: Data([0xFF, 0xF8, 0xC9, 0x08, 0x00])[...]) == 4_096)
        #expect(FLACConfiguration.blockSize(of: Data([0xFF, 0xF8, 0x19, 0x08, 0x00])[...]) == 192)
        // Code 7: a 16-bit size minus one after the frame number.
        #expect(FLACConfiguration.blockSize(of: Data([0xFF, 0xF8, 0x79, 0x08, 0x05, 0x01, 0x2B])[...]) == 300)
        #expect(FLACConfiguration.blockSize(of: Data([0x00, 0x00, 0x00, 0x00, 0x00])[...]) == nil)
    }

    /// Codes 6 and 7 put the size after the frame number, whose length
    /// is its lead byte's count of leading one bits once it is 128 or more.
    @Test func readsTheSizeAfterMultiByteFrameNumbers() {
        // Frame 200, two bytes (0xC3 0x88).
        #expect(FLACConfiguration.blockSize(of: Data([0xFF, 0xF8, 0x69, 0x08, 0xC3, 0x88, 0x2B])[...]) == 44)
        #expect(FLACConfiguration.blockSize(of: Data([0xFF, 0xF8, 0x79, 0x08, 0xC3, 0x88, 0x01, 0x2B])[...]) == 300)
        // Frame 5000, three bytes (0xE1 0x8E 0x88).
        #expect(FLACConfiguration.blockSize(of: Data([0xFF, 0xF8, 0x69, 0x08, 0xE1, 0x8E, 0x88, 0x2B])[...]) == 44)
        #expect(FLACConfiguration.blockSize(of: Data([0xFF, 0xF8, 0x79, 0x08, 0xE1, 0x8E, 0x88, 0x01, 0x2B])[...]) == 300)
        // Frame 127 is still one byte.
        #expect(FLACConfiguration.blockSize(of: Data([0xFF, 0xF8, 0x69, 0x08, 0x7F, 0x2B])[...]) == 44)
    }

    @Test func refusesFrameNumbersThatCantLead() {
        // A continuation byte, and 0xFF, can't start a UTF-8 coded number.
        #expect(FLACConfiguration.blockSize(of: Data([0xFF, 0xF8, 0x69, 0x08, 0x88, 0x2B, 0x00])[...]) == nil)
        #expect(FLACConfiguration.blockSize(of: Data([0xFF, 0xF8, 0x69, 0x08, 0xFF, 0x2B, 0x00])[...]) == nil)
        // The size runs past what's there.
        #expect(FLACConfiguration.blockSize(of: Data([0xFF, 0xF8, 0x79, 0x08, 0xE1, 0x8E, 0x88, 0x01])[...]) == nil)
    }
}
