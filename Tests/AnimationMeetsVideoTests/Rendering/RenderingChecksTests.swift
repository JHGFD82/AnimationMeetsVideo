import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Phase 7's checks (code-review-notes.md, "Phase 7"), kept: what held is
/// held to here with room for the codec and the decoder, and each finding
/// that reproduces the same way every time is a known issue, which fails
/// once it is fixed so its test is turned into one that holds the fix. The
/// gated probes beside these (`PrecisionProbe`, `PreviewScaleProbe`,
/// `GeometryProbe`, `LineArtProbe`, `ViewerAgainstExportProbe`,
/// `ColorConversionProbe`, `MomentsProbe`, `TransitionsProbe`) print the
/// full measurements.
@Suite struct RenderingChecksTests {
    private static func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-rendering-checks-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private static func largestDifference(_ a: [[UInt8]], _ b: [[UInt8]]) -> (largest: Int, mean: Double) {
        var largest = 0, sum = 0.0, count = 0
        for (x, y) in zip(a, b) {
            for (p, q) in zip(x, y) {
                let d = abs(Int(p) - Int(q))
                largest = max(largest, d); sum += Double(d); count += 1
            }
        }
        return (largest, sum / Double(max(count, 1)))
    }

    // MARK: Precision

    /// A ramp about ten 8-bit levels high comes through the export's
    /// compositor as its movie decodes, and through a ProRes 4444 export as
    /// ProRes 4444 alone leaves the compositor's frame. Held to what the
    /// codec does on the Mac it runs on: the ramp decodes to 163 levels at
    /// 12 bits on the development Mac and 142 on CI's virtual one, before
    /// the app has touched it.
    @Test @MainActor func aShallowGradientLosesOnlyWhatProResDoes() async throws {
        let root = try Self.folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let ramp = root.appending(path: "ramp.mov")
        try await PrecisionProbe.writeRamp(to: ramp)
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.timelines[0].frameSize = CGSize(width: PrecisionProbe.width, height: PrecisionProbe.height)
        let media = MediaClip(name: "ramp", kind: .video, url: ramp, duration: CMTime(value: CMTimeValue(PrecisionProbe.frames), timescale: 24),
                              frameRate: 24, colorSpace: .rec709, codecName: "ProRes 4444")
        let placed = project.importClip(media, intoTimeline: t)
        let clip = try #require(placed)
        project.setOpacity(99, ofClip: clip.clipID, in: t)

        // The compositor, against the movie at 99%: a half float is a level
        // of 4,095 here, and each value is rounded to one.
        let source = try await PrecisionProbe.decodedRow(ramp)
        let frame = try await PrecisionProbe.drawnFrame(try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t))
        let drawn = try PrecisionProbe.row(frame)
        let off = zip(drawn, source).map { abs(Double($0) - Double($1) * 0.99) }.max() ?? .infinity
        #expect(off <= 1.5, "the compositor is \(off) of 4095 from its source")
        #expect(Set(source).count > 100, "the source: \(PrecisionProbe.describe(source))")

        // The export, against the same frame through the codec alone.
        let exported = root.appending(path: "4444.mov"), alone = root.appending(path: "alone.mov")
        _ = try await CompositionExporter.export(project: project, timelineID: t, preset: .proRes4444, to: exported)
        try await PrecisionProbe.write(frame, to: alone)
        let written = try await PrecisionProbe.decodedRow(exported), codec = try await PrecisionProbe.decodedRow(alone)
        func error(_ row: [Int]) -> Double { zip(row, drawn).map { Double(abs($0 - $1)) }.reduce(0, +) / Double(max(row.count, 1)) }
        #expect(error(written) <= error(codec) + 0.25, "the export is \(error(written)) of 4095 from its frame on average, ProRes alone \(error(codec))")
        #expect(Set(written).count >= Set(codec).count - 8, "the export: \(Set(written).count) levels, ProRes alone \(Set(codec).count)")
    }

    // MARK: Preview quality

    /// Measured 2.1, 1.5 and 5.1 levels on average; one drawn twice as large
    /// at Half would differ far more.
    @Test(arguments: ["gaussianBlur", "glow", "pixelate"])
    @MainActor func aPixelMeasuredEffectLooksTheSameAtHalf(_ kind: String) async throws {
        let (full, half) = try await PreviewScaleProbe.fullAndHalf(kind)
        let found = PreviewScaleProbe.difference(full: full, half: half)
        #expect(found.mean < 8, "\(kind): mean \(found.mean) levels")
    }

    /// Halftone's dots fall elsewhere at Half, but as many cross the frame:
    /// measured 57 at Full, 56 at Half; unscaled would be about twice.
    @Test @MainActor func halftonesDotsAreAsManyAcrossAtHalf() async throws {
        let (full, half) = try await PreviewScaleProbe.fullAndHalf("halftone")
        let ratio = Double(PreviewScaleProbe.crossings(half)) / Double(max(PreviewScaleProbe.crossings(full), 1))
        #expect(ratio > 0.8 && ratio < 1.25, "Half against Full crossings \(ratio)")
    }

    // MARK: Geometry

    /// Turned a quarter clockwise in its track, the stored top left lands at
    /// the top right.
    @Test @MainActor func aTurnedMovieLandsTurned() async throws {
        let found = try await GeometryProbe.land(GeometryProbe.cases[1])
        #expect(abs(found.redAt.x - 108) <= 3 && abs(found.redAt.y - 13) <= 3, "red block \(found.red)")
    }

    /// A 4:3 movie of square pixels in a 16:9 timeline is pillarboxed in the
    /// middle.
    @Test @MainActor func aNarrowerMovieIsPillarboxedInTheMiddle() async throws {
        let found = try await GeometryProbe.land(GeometryProbe.cases[4])
        #expect(abs(found.pictureAt.minX - 40) <= 1 && abs(found.pictureAt.width - 240) <= 2 && abs(found.pictureAt.height - 180) <= 2,
                "picture \(found.picture)")
    }

    // MARK: Line art

    /// Scaled, one-pixel lines on flat color ring no light edge: measured
    /// 3.4 to 3.6 levels below the flat color at its brightest.
    @Test(arguments: [150.0, 67.0])
    @MainActor func scaledLineArtDoesntRing(_ scale: Double) async throws {
        let found = try await LineArtProbe.measure(LineArtProbe.Case(name: "scaled", scale: scale))
        #expect(found.rise <= 1, "rises \(found.rise) levels above the flat color at \(scale)%")
    }

    // MARK: Viewer against export

    /// The SDR viewer at Full draws what the export's compositor does, but
    /// for its 8-bit decode at sharp color edges: measured mean 1.0, largest
    /// 23 levels.
    @Test @MainActor func theViewerAtFullDrawsWhatTheExportsCompositorDoes() async throws {
        let root = try Self.folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = try await Self.stackedProject(in: root, effect: nil)
        let t = project.rootTimelineID
        let reference = try await ViewerAgainstExportProbe.drawn(try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t))
        let viewer = try await ViewerAgainstExportProbe.drawn(try await CompositionExporter.buildComposedTimeline(
            for: project, timelineID: t, forPreview: true, options: DrawingOptions(liveValues: LiveValues())
        ))
        let found = Self.largestDifference(viewer, reference)
        #expect(found.mean < 2 && found.largest < 32, "mean \(found.mean), largest \(found.largest) levels")
    }

    /// With Chromatic Aberration's fringes, the export loses what ProRes
    /// 4444 alone loses on its compositor's frames, no more: measured
    /// largest 104 against the codec's own 100 (F154, closed: the
    /// difference was the codec's, not the export pass's).
    @Test @MainActor func anExportWithChromaticAberrationLosesOnlyWhatProResDoes() async throws {
        let root = try Self.folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = try await Self.stackedProject(in: root, effect: .chromaticAberration)
        let t = project.rootTimelineID
        let reference = try await ViewerAgainstExportProbe.drawn(try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t))
        let exported = root.appending(path: "4444.mov")
        _ = try await CompositionExporter.export(project: project, timelineID: t, preset: .proRes4444, to: exported)
        let export = Self.largestDifference(try await ViewerAgainstExportProbe.decoded(exported), reference)
        let codec = Self.largestDifference(try await TransitionsProbe.throughProRes(reference, at: root.appending(path: "codec.mov")), reference)
        #expect(export.largest <= codec.largest + 12, "the export's largest \(export.largest) levels, ProRes alone \(codec.largest)")
    }

    // MARK: Transitions

    /// Two-picture transitions of four categories in a real build, at the
    /// timeline's start, across a joined cut and at its end
    /// (`TransitionsProbe`): the frames outside them are the timeline's
    /// without them, a frame drawn alone after a seek is the frame drawn in
    /// playback order, and the timeline keeps its length. Measured for all
    /// 25 kinds: both 0. Not on the main actor: comparing the frames takes
    /// seconds, and held up the players of the tests beside it (F247).
    @Test(arguments: [TransitionKind.matteWipe, .push, .cube, .glitch])
    func aTransitionChangesOnlyItsOwnFramesAndASeekDrawsItTheSame(_ kind: TransitionKind) async throws {
        let root = try Self.folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let (outlines, disc) = try await TransitionsProbe.movies(in: root)
        let project = try TransitionsProbe.project(kind, outlines: outlines, disc: disc)
        let plainProject = try TransitionsProbe.project(nil, outlines: outlines, disc: disc)
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        let length = TransitionsProbe.length
        #expect(Int((composed.composition.duration.seconds * 24).rounded()) == length)
        let inOrder = try await MomentsProbe.drawn(composed, from: 0, count: length)
        let plain = try await MomentsProbe.drawn(
            try await CompositionExporter.buildComposedTimeline(for: plainProject, timelineID: plainProject.rootTimelineID), from: 0, count: length
        )
        try #require(inOrder.count == length && plain.count == length)
        let inside = Set(TransitionsProbe.spans.flatMap { $0.start..<$0.end })
        for frame in 0..<length where !inside.contains(frame) {
            #expect(MomentsProbe.difference(inOrder[frame], plain[frame]).largest == 0, "frame \(frame)")
        }
        for frame in [0, 4, 7, 8, 19, 20, 24, 27, 28, 40, 44, 47] {
            let alone = try #require(try await MomentsProbe.drawn(composed, from: frame, count: 1).first)
            #expect(MomentsProbe.difference(alone, inOrder[frame]).largest == 0, "frame \(frame)")
        }
    }

    /// The outlines movie at half opacity, with `effect`, over the gradient.
    @MainActor
    private static func stackedProject(in root: URL, effect: EffectKind?) async throws -> EditingProject {
        let frames = ViewerAgainstExportProbe.frames + 6
        let gradient = root.appending(path: "gradient.mov"), outlines = root.appending(path: "outlines.mov")
        try await ReviewFixtures.writeMovie(to: gradient, picture: .gradient, timing: .constant(CMTime(value: 1, timescale: 24)), count: frames)
        try await ReviewFixtures.writeMovie(to: outlines, picture: .outlines, timing: .constant(CMTime(value: 1, timescale: 24)), count: frames)
        func media(_ url: URL) -> MediaClip {
            MediaClip(name: url.lastPathComponent, kind: .video, url: url, duration: CMTime(value: CMTimeValue(frames), timescale: 24),
                      frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
        }
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.timelines[0].frameSize = CGSize(width: ReviewFixtures.width, height: ReviewFixtures.height)
        let placedBottom = project.importClip(media(gradient), intoTimeline: t)
        let placedTop = project.importClip(media(outlines), intoTimeline: t)
        _ = try #require(placedBottom)
        let top = try #require(placedTop)
        project.setOpacity(50, ofClip: top.clipID, in: t)
        if let effect { #expect(project.addEffect(effect, toClip: top.clipID, in: t) != nil) }
        return project
    }

    // MARK: Effects that read other moments

    /// F156, fixed: Feedback, Slit-Scan and Flow Smear change the frame in
    /// a real build (their copies were dropped from every stretch they
    /// started inside), and a frame drawn alone after a seek is the frame
    /// drawn in playback order. Measured at frame 6: means 68.9, 9.7 and 10.3
    /// levels from the clip without them, and a seek identical.
    @Test(arguments: ["feedback", "slitScan", "flowSmear"])
    @MainActor func anEffectReadingOtherMomentsChangesTheFrameAndASeekDrawsItTheSame(_ kind: String) async throws {
        let root = try Self.folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let movie = try await MomentsProbe.movie(in: root)
        let project = try MomentsProbe.project(kind, movie: movie)
        let plain = try MomentsProbe.project("none", movie: movie)
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        let inOrder = try await MomentsProbe.drawn(composed, from: 0, count: 7)
        let without = try await MomentsProbe.drawn(
            try await CompositionExporter.buildComposedTimeline(for: plain, timelineID: plain.rootTimelineID), from: 0, count: 7
        )
        let seek = try #require(try await MomentsProbe.drawn(composed, from: 6, count: 1).first)
        try #require(inOrder.count == 7 && without.count == 7)
        let changed = MomentsProbe.difference(inOrder[6], without[6])
        #expect(changed.mean > 0.5, "\(kind) changed frame 6 by a mean of \(changed.mean) levels")
        #expect(MomentsProbe.difference(seek, inOrder[6]).largest == 0)
    }

    // MARK: Findings, reproduced every time

    /// F153: a clip is converted from its own colors to its timeline's,
    /// passed through or drawn, and the export is tagged as the timeline.
    /// Before, nothing converted: SDR white stayed 1.0 in a PQ timeline
    /// (about 9,000 nits read as PQ), a PQ clip in a Rec. 709 one came out a
    /// light grey (0.58), and a clip passed through kept its own tags in the
    /// export file. Expected values are the standard conversions worked out
    /// apart from the app: SDR white at 203 nits in PQ, PQ's 203-nit white
    /// rolled off to 95% of white in Rec. 709, SMPTE C primaries into Rec.
    /// 709's. H.264's 8-bit 4:2:0 alone is off by up to 0.014 on the
    /// orange, so its sources get 0.02.
    @Test(arguments: [
        (ColorConversionProbe.Tags.rec709, ProjectColorSpace.rec709, [Float(1), 1, 1], [Float(0.9), 0.45, 0.1], Float(0.02)),
        (.rec601, .rec709, [1, 1, 1], [0.8786, 0.4585, 0.0913], 0.02),
        (.rec709, .rec2020PQ, [0.5807, 0.5807, 0.5807], [0.5244, 0.4428, 0.3042], 0.01),
        (.rec2020PQ, .rec709, [0.9741, 0.9741, 0.9741], [0.9816, 0.4265, 0.0582], 0.01),
        (.rec2020PQ, .rec2020PQ, [0.58, 0.58, 0.58], [0.55, 0.45, 0.3], 0.01),
    ])
    @MainActor func f153AClipIsConvertedToItsTimelinesColors(
        _ tags: ColorConversionProbe.Tags, _ timeline: ProjectColorSpace, _ white: [Float], _ color: [Float], _ tolerance: Float
    ) async throws {
        let root = try Self.folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "source.mov")
        let hdr = tags == .rec2020PQ
        try await ColorConversionProbe.writeMovie(
            to: url, tags: tags, white: hdr ? [0.58, 0.58, 0.58] : [1, 1, 1], color: hdr ? [0.55, 0.45, 0.3] : [0.9, 0.45, 0.1]
        )
        func near(_ found: [Float], _ wanted: [Float], scale: Float = 1) -> Bool {
            zip(found, wanted).allSatisfy { abs($0 - $1 * scale) < tolerance }
        }
        for opacity in [nil, 99.0] {
            let project = try ColorConversionProbe.project(url, clipSpace: tags.clipColorSpace, timelineSpace: timeline, opacity: opacity)
            // Drawn at 99%, over black, its encoded values are 99% as large.
            let scale: Float = opacity == nil ? 1 : 0.99
            // The first frame of a read, and one after it: AVFoundation
            // converted those itself, and they were converted twice (F235).
            for frame in [0, 3] {
                let out = try await ColorConversionProbe.composited(project, frame: frame)
                #expect(near(out.white, white, scale: scale) && near(out.color, color, scale: scale),
                        "opacity \(opacity ?? 100), frame \(frame): white \(out.white), color \(out.color)")
                let exported = try await ColorConversionProbe.exported(project, in: root, frame: frame)
                let wanted = "file " + [timeline.tags.primaries, timeline.tags.transfer].map { $0 as String }.joined(separator: ", ")
                #expect(exported.tags == wanted, "opacity \(opacity ?? 100): the file is tagged \(exported.tags)")
                #expect(near(exported.white, white, scale: scale) && near(exported.color, color, scale: scale),
                        "opacity \(opacity ?? 100), frame \(frame): exported white \(exported.white), color \(exported.color)")
            }
        }
    }

    /// F235: SD footage that names no colors is taken to be in SMPTE C with
    /// the 601 matrix, and drawn, in every frame, as the same footage that
    /// says so; from a copy of the composition too, as renders read it.
    @Test @MainActor func f235UntaggedFootageIsDrawnAsWhatItIsTakenToBe() async throws {
        let root = try Self.folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let frames = Array(try await TransitionsProbe.decoded(try await MomentsProbe.movie(in: root)).prefix(12))
        let untagged = root.appending(path: "untagged.mov"), tagged = root.appending(path: "tagged.mov")
        _ = try await TransitionsProbe.throughProRes(frames, at: untagged)
        _ = try await TransitionsProbe.throughProRes(frames, at: tagged, colors: ColorConversionProbe.Tags.rec601.properties)
        func built(_ movie: URL) async throws -> ComposedTimeline {
            let media = MediaClip(name: "outlines", kind: .video, url: movie, duration: CMTime(value: 12, timescale: 24),
                                  frameRate: 24, colorSpace: .rec709, codecName: "ProRes 4444")
            var project = EditingProject.empty
            let t = project.rootTimelineID
            project.timelines[0].frameSize = CGSize(width: ReviewFixtures.width, height: ReviewFixtures.height)
            #expect(project.importClip(media, intoTimeline: t) != nil)
            return try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t)
        }
        let named = try await MomentsProbe.drawn(try await built(tagged), from: 0, count: 6)
        var composed = try await built(untagged)
        let drawn = try await MomentsProbe.drawn(composed, from: 0, count: 6)
        composed.composition = try #require(composed.composition.mutableCopy() as? AVMutableComposition)
        let copied = try await MomentsProbe.drawn(composed, from: 0, count: 6)
        try #require(named.count == 6 && drawn.count == 6 && copied.count == 6)
        for frame in 0..<6 {
            let found = MomentsProbe.difference(drawn[frame], named[frame])
            #expect(found.mean < 0.5, "frame \(frame): mean \(found.mean) levels")
            #expect(copied[frame] == drawn[frame], "frame \(frame) of a copy of the composition")
        }
    }

    /// F155: footage whose pixels aren't square is drawn at the shape it
    /// is shown at. Pixels 4:3 wide were drawn square, the block coming
    /// out 1.00 wide for each high where it is 1.33, and the picture
    /// pillarboxed at its stored 240×180; a DVD's 720×480 at 32:27 the
    /// same; and turned in its track, it is stretched before it is turned.
    @Test(arguments: [(2, 4.0 / 3, CGRect(x: 0, y: 0, width: 320, height: 180)),
                      (5, 32.0 / 27, CGRect(x: 0, y: 0, width: 640, height: 360)),
                      (6, 3.0 / 4, CGRect(x: 0, y: 0, width: 180, height: 320))])
    @MainActor func f155NonSquarePixelsAreDrawnAtTheirShape(_ index: Int, _ ratio: Double, _ picture: CGRect) async throws {
        let found = try await GeometryProbe.land(GeometryProbe.cases[index])
        #expect(abs(found.ratio - ratio) < 0.05, "the block \(found.red), \(found.ratio) wide for each high")
        #expect(abs(found.pictureAt.minX - picture.minX) <= 1 && abs(found.pictureAt.minY - picture.minY) <= 1
                && abs(found.pictureAt.width - picture.width) <= 2 && abs(found.pictureAt.height - picture.height) <= 2,
                "picture \(found.picture)")
    }

    /// A viewer copy of footage with pixels that aren't square keeps their
    /// stored size and shape, so the original's drawing reads it right;
    /// and Conform Timeline to Clip takes the size it is shown at.
    @Test @MainActor func nonSquarePixelsKeepTheirShapeInACopyAndConformToTheirShownSize() async throws {
        let root = try Self.folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let original = root.appending(path: "dvd.mov"), copy = root.appending(path: "copy.mov")
        try await GeometryProbe.writeMovie(GeometryProbe.cases[5], to: original)
        try await ViewerCopies.copy(original, range: CMTimeRange(start: .zero, duration: CMTime(value: 4, timescale: 24)), to: copy) { _ in }
        func shape(_ url: URL) async throws -> PixelShape? {
            let track = try #require(try await AVURLAsset(url: url).loadTracks(withMediaType: .video).first)
            return try await track.load(.formatDescriptions).first.flatMap(PixelShape.init)
        }
        let made = try #require(try await shape(original))
        #expect(made.stored == CGSize(width: 720, height: 480))
        #expect(try await shape(copy) == made)

        let media = MediaClip(name: "dvd", kind: .video, url: original, duration: CMTime(value: 6, timescale: 24),
                              frameRate: 24, colorSpace: .rec709, codecName: "ProRes 4444")
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.conformTimeline(t, to: media, frameSize: await MediaFile.pictureSize(of: media))
        #expect(project.timeline(id: t)?.frameSize == CGSize(width: 853, height: 480))
    }

    /// F157: an SD source, untagged (read as SMPTE C, 601) or tagged 601,
    /// in a Rec. 709 timeline, exports what its compositor draws. Before,
    /// the export file took the source's tags, which the frames passed
    /// through kept, so the frames the compositor drew (here those with
    /// trails) came out shifted: red −4.2, green −2.3, blue +2.7 levels on
    /// average, a mean of 3.3, where the same movie tagged Rec. 709 was
    /// within the codec's 0.9.
    @Test(arguments: ["untagged", "601"])
    @MainActor func f157AnExportOfAClipWithTrailsIsWhatItsCompositorDraws(_ source: String) async throws {
        let root = try Self.folder()
        defer { try? FileManager.default.removeItem(at: root) }
        var movie = try await MomentsProbe.movie(in: root)
        if source == "601" {
            let tagged = root.appending(path: "outlines-601.mov")
            _ = try await TransitionsProbe.throughProRes(
                try await TransitionsProbe.decoded(movie), at: tagged, colors: ColorConversionProbe.Tags.rec601.properties
            )
            movie = tagged
        }
        let project = try MomentsProbe.project("trails", movie: movie)
        let t = project.rootTimelineID
        let reference = try await MomentsProbe.drawn(try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t), from: 0, count: 7)
        let exported = root.appending(path: "4444.mov")
        _ = try await CompositionExporter.export(project: project, timelineID: t, preset: .proRes4444, to: exported)
        let frames = try await ViewerAgainstExportProbe.decoded(exported)
        try #require(reference.count == 7 && frames.count > 6)
        for frame in [0, 6] {
            let found = MomentsProbe.difference(frames[frame], reference[frame])
            #expect(found.mean < 1.5, "frame \(frame): mean \(found.mean), by channel \(found.signed)")
        }
    }

    /// F158: copies of a clip from earlier moments ran past its end and
    /// lengthened the composition, so the export of a 48-frame timeline
    /// whose clip had Trails two frames apart, four of them, ended with 8
    /// black frames (Feedback at its defaults 8, Slit-Scan 12). Each copy
    /// now ends with its clip: retimed, a copy cut inside a piece reads its
    /// share of the file, and backwards, cut between frames, keeps its
    /// moment. Flow Smear's copy reads ahead and never lengthened anything.
    @Test(arguments: ["trails", "echo", "feedback", "slitScan", "flowSmear", "slowTrails", "reversedEcho"])
    @MainActor func f158AnExportWithCopiesFromOtherMomentsIsAsLongAsItsTimeline(_ kind: String) async throws {
        let root = try Self.folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let movie = try await MomentsProbe.movie(in: root)
        var project = try MomentsProbe.project(["feedback", "slitScan", "flowSmear"].contains(kind) ? kind : "none", movie: movie)
        let t = project.rootTimelineID
        let clipID = try #require(project.timeline(id: t)?.layers.first?.clips.first?.id)
        project.editClip(clipID, in: t) { clip in
            switch kind {
            case "trails":
                clip.shutter.trails = Trails(count: 4, delay: CMTime(value: 2, timescale: 24))
            case "echo":
                clip.time.echo = Echo(count: 3, delay: CMTime(value: 3, timescale: 24), decay: 0.6)
            case "slowTrails":
                clip.time.speed = AnimatedValue(50)
                clip.shutter.trails = Trails(count: 4, delay: CMTime(value: 5, timescale: 48))
            case "reversedEcho":
                clip.time.speed = AnimatedValue(-100)
                clip.time.echo = Echo(count: 3, delay: CMTime(value: 3, timescale: 48), decay: 0.6)
            default:
                break
            }
        }
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t)
        let timeline = try #require(project.timeline(id: t)?.duration)
        #expect(abs(composed.composition.duration.seconds - timeline.seconds) < 0.001, "composed \(composed.composition.duration.seconds) s of a \(timeline.seconds) s timeline")
        let exported = root.appending(path: "4444.mov")
        _ = try await CompositionExporter.export(project: project, timelineID: t, preset: .proRes4444, to: exported)
        let length = try await AVURLAsset(url: exported).load(.duration)
        #expect(abs(length.seconds - timeline.seconds) < 0.5 / 24, "exported \(length.seconds) s of a \(timeline.seconds) s timeline")
    }
}
