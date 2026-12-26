import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// MP4s whose open keyframes are listed as ones to start decoding at
/// (F210). The fixtures are real encodes, 96 frames at 24 a second with a
/// keyframe a second, the later ones open, each frame numbered by its
/// barcode (`ReviewFixtures`): ffmpeg 8's, from x264 and x265 with
/// `open-gop=1:keyint=24:min-keyint=24:scenecut=0`.
@Suite(.serialized) struct OpenKeyframeMovieTests {
    private static let count = 96
    private let root = FileManager.default.temporaryDirectory.appending(path: "amv-open-gop-\(UUID().uuidString)")

    private func fixture(_ codec: String) throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // A name its movie has to spell out.
        let url = root.appending(path: "Épisode 1 #\(codec) 100%.mp4")
        try FileManager.default.copyItem(at: TestFixtures.openGOP(codec), to: url)
        return url
    }

    private func makePackage() throws -> URL {
        let package = root.appending(path: "Project.amv")
        try ProjectStore.preparePackage(at: package)
        return package
    }

    private func cleanUp() { try? FileManager.default.removeItem(at: root) }

    /// The frames that don't come, or come as another, each asked for alone.
    private func framesNotReached(in url: URL) async throws -> [Int] {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url, options: MediaFile.options))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        var missed: [Int] = []
        for number in 0..<Self.count {
            let image = try? await generator.image(at: CMTime(value: CMTimeValue(number), timescale: 24)).image
            if image.flatMap(ReviewFixtures.frameNumber) != number { missed.append(number) }
        }
        return missed
    }

    @Test(arguments: ["h264", "hevc"])
    func everyFrameOfAnOpenGOPFileIsReached(_ codec: String) async throws {
        defer { cleanUp() }
        let file = try fixture(codec)
        // What AVFoundation does with the file itself, which this is for.
        // Once it reads them, the movies aren't needed.
        let without = try await framesNotReached(in: file)
        #expect(without.count > 2)

        let clip = try await MediaImporter.importClip(at: file, packageURL: try makePackage())
        #expect(clip.url == file)
        #expect(clip.duration == CMTime(value: 4, timescale: 1))
        #expect(clip.frameRate == 24)
        let movie = MediaFile.readableURL(for: file)
        #expect(movie != file)
        #expect(try await framesNotReached(in: movie) == [])
        // Only the index is in it.
        let size = try #require(try movie.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        #expect(size < 5_000)
        // Its keyframes are all still there: with the open ones taken off,
        // a seek decodes from the last closed one, in many films the first
        // frame of all.
        let whole = try Data(contentsOf: file)
        let list = try #require(whole.range(of: Data("stss".utf8)))
        let keyframes = whole[list.lowerBound..<(list.upperBound + 8 + 4 * 4)]
        #expect(try Data(contentsOf: movie).range(of: keyframes) != nil)
    }

    /// The same H.264 in a Matroska file, whose movie Core Media writes:
    /// its open keyframes given as partial sync samples, frames were lost
    /// after each (F214).
    @Test func everyFrameOfAnOpenGOPMatroskaFileIsReached() async throws {
        defer { cleanUp() }
        let clip = try await MediaImporter.importClip(at: TestFixtures.openGOP("h264", in: "mkv"), packageURL: try makePackage())
        let file = try #require(clip.url)
        #expect(try await framesNotReached(in: MediaFile.readableURL(for: file)) == [])
    }

    /// The whole way: placed, composed and read from a time that failed.
    @Test func aClipOfOneIsReadFromTheMiddle() async throws {
        defer { cleanUp() }
        let file = try fixture("h264")
        let clip = try await MediaImporter.importClip(at: file, packageURL: try makePackage())
        var project = EditingProject.empty
        project.timelines[0].frameSize = CGSize(width: ReviewFixtures.width, height: ReviewFixtures.height)
        project.importClip(clip, intoTimeline: project.rootTimelineID)
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        let generator = AVAssetImageGenerator(asset: composed.composition)
        generator.videoComposition = composed.videoComposition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: CMTime(value: 60, timescale: 24)).image
        #expect(ReviewFixtures.frameNumber(in: image) == 60)
    }

    /// Opening a project keeps the movie, and doesn't make it again.
    @Test func anOpenedProjectKeepsItsMovie() async throws {
        defer { cleanUp() }
        let file = try fixture("h264"), package = try makePackage()
        var project = EditingProject.empty
        project.addMedia(try await MediaImporter.importClip(at: file, packageURL: nil))
        _ = try await ProjectStore.save(project, to: package)
        let movie = MatroskaMedia.folder(in: package).appending(path: try #require(MatroskaMedia.movieName(for: file)))
        #expect(FileManager.default.fileExists(atPath: movie.path))
        _ = try await ProjectStore.load(from: package)
        #expect(FileManager.default.fileExists(atPath: movie.path))
        #expect(MediaFile.readableURL(for: file) == movie)
    }

    /// A file replaced by one read as it is has no movie any more: the old
    /// one points at bytes that are gone.
    @Test func aFileReplacedByAnOrdinaryOneIsReadItself() async throws {
        defer { cleanUp() }
        let file = try fixture("h264")
        _ = try await MediaImporter.importClip(at: file, packageURL: try makePackage())
        try #require(MediaFile.readableURL(for: file) != file)
        try await writeCompressedMovie(to: file, segments: [(luma: 200, frames: 24)])
        #expect(MediaFile.readableURL(for: file) == file)
    }

    /// Apple's HEVC has open keyframes too, and says so: it is read
    /// rightly as it is, as are its H.264 and what isn't a movie.
    @Test(arguments: [AVVideoCodecType.hevc, .h264])
    func aFileThatDescribesItsKeyframesIsReadItself(_ codec: AVVideoCodecType) async throws {
        defer { cleanUp() }
        let file = root.appending(path: "apple.mov")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try await ReviewFixtures.writeMovie(
            to: file, picture: .held(hold: 1), timing: .constant(CMTime(value: 1, timescale: 24)), count: Self.count,
            keyFrameInterval: 24, codec: codec
        )
        #expect(!MatroskaMedia.needsMovie(file))
        #expect(try await framesNotReached(in: file) == [])
    }

    /// Cut short or scrambled anywhere, a file is refused, never a crash.
    @Test func aDamagedIndexIsLeftAlone() throws {
        defer { cleanUp() }
        let file = try fixture("h264"), whole = try Data(contentsOf: file)
        let damaged = root.appending(path: "damaged.mp4"), made = root.appending(path: "made.mov")
        var random = SeededGenerator(state: 1)
        let index = try #require(whole.range(of: Data("moov".utf8))).lowerBound
        for round in 0..<400 {
            var bytes = whole
            if round.isMultiple(of: 2) {
                bytes = bytes.prefix(Int.random(in: 0..<whole.count, using: &random))
            } else {
                for _ in 0..<4 { bytes[Int.random(in: (index - 4)..<whole.count, using: &random)] = UInt8.random(in: 0...255, using: &random) }
            }
            try bytes.write(to: damaged)
            if OpenKeyframeMovie.isNeeded(for: damaged) { try? OpenKeyframeMovie.write(for: damaged, to: made) }
        }
        #expect(!OpenKeyframeMovie.isNeeded(for: root.appending(path: "missing.mp4")))
    }
}
