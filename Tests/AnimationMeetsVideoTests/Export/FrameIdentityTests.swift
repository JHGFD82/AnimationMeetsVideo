import AVFoundation
import CoreImage
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Which source frame each timeline frame shows (docs/timeline.md, "Which
/// source frame a timeline frame shows"; code-review-notes.md, F119), in
/// the viewer's composition and in a ProRes 422 export, over numbered
/// footage (`ReviewFixtures`): equal and differing rates, forwards and
/// backwards, fixed and fractional speeds, a ramp, a variable rate, coarse
/// timescales and a split.
///
/// The expected frames are worked out here, not by the app's mapping: the
/// moment of the source from the clip's trim and speed in closed form
/// (speed is linear between keyframes in source time, so the timeline
/// time a span takes is a logarithm), and the frame presented then from
/// the stamps the file holds, read back from its track, with the nudge
/// the policy states (one tick of the track's timescale, at most a quarter
/// of a frame). Where the moment lies within 10 µs of a stamp, either
/// neighbour is taken: a ramp's times are kept to 1/240000 s.
///
/// Runs only with `FRAME_IDENTITY` set, alone:
///
///     FRAME_IDENTITY=1 swift test --filter FrameIdentityTests
///
/// Beside the rest of the suite, a read of its compositions three times
/// stalled for good, an export session's twice and a reader's once,
/// with the app's compositor idle (code-review-notes.md, F138); alone it
/// takes about 45 s and has always finished.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["FRAME_IDENTITY"] != nil))
struct FrameIdentityTests {
    /// A source movie, by how its frames are timed and stamped.
    struct Source: Sendable {
        var timing: ReviewFixtures.Timing
        var mediaTimeScale: CMTimeScale?
        /// Frames written.
        var count = 150
        /// Whether its stamps are its frame grid to within the nudge, so
        /// the frame its maker meant is the one shown (rule 4).
        var meantIsShown = true
        /// Written as an animated GIF, and read through the movie made of
        /// it, as the app does (`AnimatedPicture`).
        var isAnimatedPicture = false
    }

    static let sources: [String: Source] = [
        "23.976": Source(timing: .constant(CMTime(value: 1001, timescale: 24000))),
        "24": Source(timing: .constant(CMTime(value: 1, timescale: 24))),
        "29.97": Source(timing: .constant(CMTime(value: 1001, timescale: 30000))),
        "30": Source(timing: .constant(CMTime(value: 1, timescale: 30))),
        "60": Source(timing: .constant(CMTime(value: 1, timescale: 60)), count: 240),
        // A screen recording's: frames of 1/60, 1/30, 1/24 and 1/50 s.
        "variable": Source(timing: .variable([
            CMTime(value: 1, timescale: 60), CMTime(value: 1, timescale: 30), CMTime(value: 1, timescale: 24), CMTime(value: 1, timescale: 50),
        ]), mediaTimeScale: 600, meantIsShown: false),
        // An animated GIF's: drawings held for as long as each is wanted.
        "GIF": Source(timing: .variable([
            CMTime(value: 4, timescale: 100), CMTime(value: 12, timescale: 100), CMTime(value: 3, timescale: 100), CMTime(value: 7, timescale: 100),
        ]), count: 60, meantIsShown: false, isAnimatedPicture: true),
        // Short ones, to go round in a clip: the second round more than
        // once a timeline frame when sped up.
        "short GIF": Source(timing: .variable([
            CMTime(value: 4, timescale: 100), CMTime(value: 12, timescale: 100), CMTime(value: 3, timescale: 100), CMTime(value: 7, timescale: 100),
        ]), count: 12, meantIsShown: false, isAnimatedPicture: true),
        "tiny GIF": Source(timing: .variable([
            CMTime(value: 2, timescale: 100), CMTime(value: 3, timescale: 100),
        ]), count: 2, meantIsShown: false, isAnimatedPicture: true),
        // Remuxed from Matroska (1 ms), from MPEG-TS (90 kHz), and stamped
        // in 1/30 s, coarser than a quarter frame.
        "23.976@1000": Source(timing: .constant(CMTime(value: 1001, timescale: 24000)), mediaTimeScale: 1000),
        "23.976@90000": Source(timing: .constant(CMTime(value: 1001, timescale: 24000)), mediaTimeScale: 90000),
        "29.97@1000": Source(timing: .constant(CMTime(value: 1001, timescale: 30000)), mediaTimeScale: 1000),
        "23.976@30": Source(timing: .constant(CMTime(value: 1001, timescale: 24000)), mediaTimeScale: 30, meantIsShown: false),
    ]

    /// One clip on a timeline.
    struct Case: Sendable, CustomTestStringConvertible {
        var source: String
        var timeline: CMTime
        var speed = AnimatedValue(100.0)
        var trimStart = CMTime(value: 1, timescale: 4)
        var trimEnd = CMTime(value: 2, timescale: 1)
        /// A timeline frame to split the clip at.
        var splitAt: Int?
        /// For an animated picture, played past both its ends.
        var afterItsEnd: AfterItsEnd?
        /// The part of the source it repeats.
        var loop: ClipLoop?
        var testDescription: String {
            let rate = Double(timeline.timescale) / Double(timeline.value)
            let speeds = speed.keyframes.isEmpty ? "\(speed.value)%" : speed.keyframes.map { "\($0.value)%" }.joined(separator: "→")
            return "\(source) on \(String(format: "%.3f", rate)) at \(speeds)\(splitAt.map { ", split at \($0)" } ?? "")\(afterItsEnd.map { ", then \($0)" } ?? "")\(loop.map { ", looping \($0.length.seconds) s" } ?? "")"
        }

        /// The moment of the source `moment` plays, a looped clip's in the
        /// part it repeats.
        func wrapped(_ moment: Double) -> Double {
            guard let loop else { return moment }
            let into = moment - loop.start.seconds, length = loop.length.seconds
            return loop.start.seconds + into - (into / length).rounded(.down) * length
        }

        /// Whether `moment` is where an iteration starts but for rounding,
        /// which says whether it or the last one's end is shown.
        func isRestart(_ moment: Double) -> Bool {
            guard let loop else { return false }
            let rounds = (moment - loop.start.seconds) / loop.length.seconds
            return abs(rounds - rounds.rounded()) * loop.length.seconds < 1e-5
        }
    }

    static let t24 = CMTime(value: 1, timescale: 24), t2997 = CMTime(value: 1001, timescale: 30000), t60 = CMTime(value: 1, timescale: 60)

    static let cases: [Case] = {
        var cases: [Case] = []
        // Every rate onto 24, 29.97 and 60.
        for source in ["23.976", "24", "29.97", "30", "60"] {
            for timeline in [t24, t2997, t60] { cases.append(Case(source: source, timeline: timeline)) }
        }
        // Backwards.
        cases.append(Case(source: "24", timeline: t24, speed: AnimatedValue(-100)))
        cases.append(Case(source: "23.976", timeline: t2997, speed: AnimatedValue(-100)))
        cases.append(Case(source: "60", timeline: t24, speed: AnimatedValue(-100)))
        // Fixed and fractional speeds, both ways.
        for speed in [50.0, 200.0, 37.5, -50.0, -37.5] {
            cases.append(Case(source: "24", timeline: t24, speed: AnimatedValue(speed)))
            cases.append(Case(source: "29.97", timeline: t24, speed: AnimatedValue(speed)))
        }
        // A ramp from 50% to 200% over the trim, both ways.
        for sign in [1.0, -1.0] {
            let ramp = AnimatedValue(100.0, keyframes: [
                Keyframe(time: CMTime(value: 1, timescale: 4), value: 50 * sign),
                Keyframe(time: CMTime(value: 2, timescale: 1), value: 200 * sign),
            ])
            cases.append(Case(source: "24", timeline: t24, speed: ramp))
            cases.append(Case(source: "23.976", timeline: t60, speed: ramp))
        }
        // A variable rate.
        for timeline in [t24, t60] {
            cases.append(Case(source: "variable", timeline: timeline))
            cases.append(Case(source: "variable", timeline: timeline, speed: AnimatedValue(-100)))
        }
        // An animated picture's uneven frames, at each kind of speed.
        for speed in [AnimatedValue(100.0), AnimatedValue(-100), AnimatedValue(37.5), AnimatedValue(200), AnimatedValue(100.0, keyframes: [
            Keyframe(time: CMTime(value: 1, timescale: 4), value: 50), Keyframe(time: CMTime(value: 2, timescale: 1), value: 200),
        ])] {
            cases.append(Case(source: "GIF", timeline: t24, speed: speed))
            cases.append(Case(source: "GIF", timeline: t60, speed: speed))
        }
        // Past the end of an animated picture, and before its start.
        let before = CMTime(value: -13, timescale: 24), after = CMTime(value: 21, timescale: 10)
        let ramp = AnimatedValue(100.0, keyframes: [Keyframe(time: before, value: 50), Keyframe(time: after, value: 200)])
        for mode in AfterItsEnd.allCases {
            for speed in [AnimatedValue(100.0), AnimatedValue(-100), AnimatedValue(37.5), AnimatedValue(-37.5), AnimatedValue(200), ramp] {
                cases.append(Case(source: "short GIF", timeline: t24, speed: speed, trimStart: before, trimEnd: after, afterItsEnd: mode))
            }
            cases.append(Case(source: "short GIF", timeline: t2997, trimStart: before, trimEnd: after, afterItsEnd: mode))
        }
        cases.append(Case(source: "short GIF", timeline: t24, trimStart: before, trimEnd: after, splitAt: 17, afterItsEnd: .loop))
        for speed in [100.0, 400, -400] {
            cases.append(Case(source: "tiny GIF", timeline: t24, speed: AnimatedValue(speed), trimStart: before, trimEnd: after, afterItsEnd: .loop))
        }
        // Looped: from before the part repeated to partway through an
        // iteration, on its own rate and others, retimed and backwards.
        let loop = ClipLoop(start: CMTime(value: 10, timescale: 24), length: CMTime(value: 7, timescale: 24))
        let looped = (start: CMTime(value: 6, timescale: 24), end: CMTime(value: 49, timescale: 24))
        for source in ["24", "29.97", "60"] {
            for timeline in [t24, t2997] {
                cases.append(Case(source: source, timeline: timeline, trimStart: looped.start, trimEnd: looped.end, loop: loop))
            }
            for speed in [-100.0, 200, 37.5, -37.5] {
                cases.append(Case(source: source, timeline: t24, speed: AnimatedValue(speed), trimStart: looped.start, trimEnd: looped.end, loop: loop))
            }
        }
        cases.append(Case(source: "24", timeline: t24, trimStart: looped.start, trimEnd: looped.end, splitAt: 20, loop: loop))
        // Coarse timescales.
        cases.append(Case(source: "23.976@1000", timeline: t2997))
        cases.append(Case(source: "23.976@1000", timeline: t24))
        cases.append(Case(source: "23.976@90000", timeline: t60))
        cases.append(Case(source: "29.97@1000", timeline: t2997))
        cases.append(Case(source: "23.976@30", timeline: t24))
        // Split, and the halves show what the whole did.
        cases.append(Case(source: "23.976", timeline: t2997, splitAt: 13))
        cases.append(Case(source: "24", timeline: t24, speed: AnimatedValue(-50), splitAt: 7))
        return cases
    }()

    @Test(arguments: cases) func eachTimelineFrameShowsTheFrameItsSourceMomentPresents(_ testCase: Case) async throws {
        let source = try #require(Self.sources[testCase.source])
        let movie = try await Fixtures.shared.movie(testCase.source, source)
        let file = try await FileFacts.read(movie)
        let frame = testCase.timeline.seconds
        let oracle = Oracle(speed: testCase.speed, trimStart: testCase.trimStart.seconds, trimEnd: testCase.trimEnd.seconds)
        let frames = Int(((oracle.placed - 0.001) / frame).rounded(.down))
        try #require(frames > 4)

        let expected: [Set<Int>] = (0..<frames).map { k in
            let moment = oracle.shownSource(timelineFrame: k, frame: frame)
            guard let mode = testCase.afterItsEnd else {
                guard let loop = testCase.loop, testCase.isRestart(moment) else { return file.shown(atSource: testCase.wrapped(moment)) }
                return file.shown(atSource: loop.start.seconds).union(file.shown(atSource: loop.range.end.seconds - 1e-4))
            }
            return file.shown(atSource: moment, after: mode)
        }
        // The frame its maker meant, where the stamps allow it (rule 4):
        // within the nudge and half a tick of a frame's time, a stamp
        // rounded either way decides, so either frame is right there.
        if source.meantIsShown, case .constant(let duration) = source.timing {
            let window = file.exactGrid ? 1e-5 : file.nudge + file.tick / 2 + 1e-6
            for k in 0..<frames {
                let moment = testCase.wrapped(oracle.shownSource(timelineFrame: k, frame: frame))
                let meant = Int(((moment + 1e-9) / duration.seconds).rounded(.down))
                let nearestEdge = (moment / duration.seconds).rounded() * duration.seconds
                let ambiguous = abs(moment - nearestEdge) <= window
                #expect(expected[k].contains(meant) || ambiguous, "timeline frame \(k): the stamps give \(expected[k]), its maker meant \(meant)")
            }
        }

        let project = try Self.project(for: testCase, movie: movie, file: file)

        // The compositors alive as each read ends, and every 10 s while
        // one runs, for a stall's log (F138).
        let label = testCase.testDescription
        Self.census("\(label), before")
        let ticker = CensusTicker(label)
        defer { ticker.stop() }
        if Self.freshAssets { await MediaTrackCache.shared.forget(MediaFile.readableURL(for: movie)) }
        let viewer = try await Self.viewerFrames(of: project, count: frames, frame: testCase.timeline)
        Self.census("\(label), viewer read")
        if Self.freshAssets { await MediaTrackCache.shared.forget(MediaFile.readableURL(for: movie)) }
        let exported = try await Self.exportedFrames(of: project, count: frames, frame: frame)
        Self.census("\(label), export read")
        for (what, shown) in [("viewer", viewer), ("export", exported)] {
            // An empty frame reads as number 0.
            let wrong = (0..<frames).filter { k in shown[k].map { !expected[k].contains($0) && !(expected[k].isEmpty && $0 == 0) } ?? !expected[k].isEmpty }
            let listed = wrong.prefix(6).map { "\($0): \(shown[$0].map(String.init) ?? "unread") for \(expected[$0].sorted())" }
            #expect(wrong.isEmpty, "\(what): \(wrong.count) of \(frames) frames wrong: \(listed.joined(separator: "; "))")
        }
    }

    /// The case's one clip, cut from `movie`, alone on a timeline of its rate.
    static func project(for testCase: Case, movie: URL, file: FileFacts) throws -> EditingProject {
        var project = EditingProject.empty
        project.timelines[0].frameRate = 1 / testCase.timeline.seconds
        project.timelines[0].frameSize = CGSize(width: ReviewFixtures.width, height: ReviewFixtures.height)
        let media = MediaClip(
            name: "Numbered", kind: .video, url: movie, duration: testCase.afterItsEnd == nil ? file.duration : CMTimeSubtract(file.duration, AnimatedPicture.tail), frameRate: file.nominalRate, colorSpace: .rec709,
            codecName: testCase.afterItsEnd == nil ? "ProRes 422" : "GIF"
        )
        project.addMedia(media)
        var clip = TimelineClip(source: .media(media.id), startOffset: .zero, trimStart: testCase.trimStart, trimEnd: testCase.trimEnd)
        clip.time.speed = testCase.speed
        clip.afterItsEnd = testCase.afterItsEnd
        clip.loop = testCase.loop
        let layer = TimelineLayer(customName: nil, kind: .video, clips: [clip])
        project.timelines[0].layers = [layer]
        if let split = testCase.splitAt {
            project.split(clip.id, in: project.rootTimelineID, layer: layer.id, atTimelineTime: CMTimeMultiply(testCase.timeline, multiplier: Int32(split)))
            try #require(project.timelines[0].layers[0].clips.count == 2)
        }
        return project
    }

    // MARK: - The oracle

    /// The moment of the source each timeline frame shows, worked out from
    /// the clip's trim and speed alone, the clip starting the timeline.
    struct Oracle {
        /// Speed sizes (percent) at source times, linear between, constant
        /// outside: the speed's keyframes, or its one value.
        let points: [(time: Double, speed: Double)]
        let reversed: Bool
        let trimStart: Double, trimEnd: Double

        init(speed: AnimatedValue<Double>, trimStart: Double, trimEnd: Double) {
            reversed = (speed.keyframes.first?.value ?? speed.value) < 0
            points = speed.keyframes.isEmpty
                ? [(0, abs(speed.value))]
                : speed.keyframes.map { ($0.time.seconds, max(1, abs($0.value))) }
            self.trimStart = trimStart
            self.trimEnd = trimEnd
        }

        /// The speed at source time `s`.
        private func speed(_ s: Double) -> Double {
            guard let first = points.first, s > first.time else { return points[0].speed }
            for (a, b) in zip(points, points.dropFirst()) where s <= b.time {
                return a.speed + (b.speed - a.speed) * (s - a.time) / (b.time - a.time)
            }
            return points[points.count - 1].speed
        }

        /// Timeline seconds the source takes from `a` to `b` (a ≤ b): the
        /// integral of 100 / speed, exact on each linear piece.
        func length(_ a: Double, _ b: Double) -> Double {
            var edges = [a] + points.map(\.time).filter { $0 > a && $0 < b } + [b]
            edges.sort()
            var total = 0.0
            for (x, y) in zip(edges, edges.dropFirst()) {
                let vx = speed(x), vy = speed(y)
                if abs(vy - vx) < 1e-12 {
                    total += 100 * (y - x) / vx
                } else {
                    total += 100 * (y - x) / (vy - vx) * log(vy / vx)
                }
            }
            return total
        }

        var placed: Double { length(trimStart, trimEnd) }

        /// The source moment playing `elapsed` timeline seconds into the
        /// clip, by bisection on `length`.
        func source(afterElapsed elapsed: Double) -> Double {
            var low = trimStart, high = trimEnd
            for _ in 0..<80 {
                let middle = (low + high) / 2
                let used = reversed ? length(middle, trimEnd) : length(trimStart, middle)
                if reversed ? used > elapsed : used < elapsed { low = middle } else { high = middle }
            }
            return (low + high) / 2
        }

        /// Rule 1: forwards the moment playing at the frame's start;
        /// backwards, at its end.
        func shownSource(timelineFrame k: Int, frame: Double) -> Double {
            source(afterElapsed: Double(k) * frame + (reversed ? frame : 0))
        }
    }

    /// What the file says of itself.
    struct FileFacts {
        var stamps: [Double]
        var nudge: Double
        var nominalRate: Double
        var duration: CMTime
        /// One tick of the video track's timescale, in seconds.
        var tick: Double
        /// Whether a frame is a whole number of ticks, so its stamps are
        /// its frame times exactly.
        var exactGrid: Bool

        static func read(_ url: URL) async throws -> FileFacts {
            let asset = AVURLAsset(url: url)
            let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
            let timescale = try await track.load(.naturalTimeScale)
            let rate = Double(try await track.load(.nominalFrameRate))
            // Each frame decoded and its number read, with the time it is
            // presented at: what the file shows when, whatever its samples'
            // order or its edit list.
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            reader.add(output)
            #expect(reader.startReading())
            let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
            var presented: [Int: Double] = [:]
            try await OffPool.run {
                while let sample = output.copyNextSampleBuffer() {
                    let time = CMSampleBufferGetPresentationTimeStamp(sample)
                    guard time.isNumeric, let pixels = CMSampleBufferGetImageBuffer(sample) else { continue }
                    let image = CIImage(cvPixelBuffer: pixels)
                    if let number = context.createCGImage(image, from: image.extent).flatMap(FrameIdentityTests.numbered) {
                        // An animated picture's last is there twice.
                        if presented[number] == nil { presented[number] = time.seconds }
                    }
                }
            }
            let stamps = (0..<presented.count).compactMap { presented[$0] }
            #expect(stamps.count == presented.count, "the frames' numbers aren't 0 to \(presented.count - 1)")
            #expect(zip(stamps, stamps.dropFirst()).allSatisfy { $0 < $1 }, "frames out of order")
            // The policy's nudge (rule 2): a tick, at most a quarter frame,
            // or where a frame is a whole number of ticks, 1/240000 s.
            let ticksPerFrame = Double(timescale) / rate
            let exactGrid = ticksPerFrame >= 0.999 && abs(ticksPerFrame - ticksPerFrame.rounded()) < 0.01
            let tick = 1 / Double(timescale)
            let nudge = exactGrid ? min(tick, 1 / 240_000) : min(tick, 0.25 / rate)
            return FileFacts(
                stamps: stamps, nudge: nudge, nominalRate: rate, duration: try await asset.load(.duration), tick: tick, exactGrid: exactGrid
            )
        }

        /// The frames right at `moment` for a clip that plays on past the
        /// file's ends; none where it has stopped.
        func shown(atSource moment: Double, after mode: AfterItsEnd) -> Set<Int> {
            let length = duration.seconds - AnimatedPicture.tail.seconds, last = stamps.count - 1
            let rounds = moment / length
            // On an end, rounding says which side of it.
            if abs(rounds - rounds.rounded()) * length < 1e-5 {
                if mode == .loop { return [0, last] }
                if abs(moment) < 1e-5 { return [0] }
            }
            if rounds >= 0, rounds < 1 { return shown(atSource: moment) }
            return switch mode {
            case .loop: shown(atSource: moment - rounds.rounded(.down) * length)
            case .hold: [rounds < 0 ? 0 : last]
            case .stop: []
            }
        }

        /// Rule 2: the last frame stamped at or before `moment` plus the
        /// nudge, with its neighbour where that lies within 10 µs of a stamp.
        func shown(atSource moment: Double) -> Set<Int> {
            let reach = moment + nudge
            let index = max(0, (stamps.lastIndex { $0 <= reach + 1e-12 }) ?? 0)
            var accepted: Set<Int> = [index]
            if abs(reach - stamps[index]) < 1e-5, index > 0 { accepted.insert(index - 1) }
            if index + 1 < stamps.count, abs(stamps[index + 1] - reach) < 1e-5 { accepted.insert(index + 1) }
            return accepted
        }
    }

    /// Movies written once per run, shared between cases.
    actor Fixtures {
        static let shared = Fixtures()
        private let folder = FileManager.default.temporaryDirectory.appending(path: "amv-frame-identity-\(UUID().uuidString)", directoryHint: .isDirectory)
        /// Each movie's writing, kept from its start: suites run side by side
        /// ask for the same one, and the actor lets a second ask in while the
        /// first is writing, which wrote the file twice at once.
        private var made: [String: Task<URL, any Error>] = [:]

        func movie(_ name: String, _ source: Source) async throws -> URL {
            if let making = made[name] { return try await making.value }
            let folder = folder
            let making = Task {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                if source.isAnimatedPicture {
                    let gif = folder.appending(path: "\(name).gif")
                    try ReviewFixtures.writeGIF(to: gif, picture: .held(hold: 1), timing: source.timing, count: source.count)
                    return try MatroskaMedia.prepare(gif, in: folder)
                }
                let url = folder.appending(path: "\(name.replacingOccurrences(of: "@", with: "-")).mov")
                try await ReviewFixtures.writeMovie(
                    to: url, picture: .held(hold: 1), timing: source.timing, count: source.count, keyFrameInterval: 24, mediaTimeScale: source.mediaTimeScale
                )
                return url
            }
            made[name] = making
            return try await making.value
        }
    }

    // MARK: - Reading what was shown

    /// A picture as 8-bit RGBA, for the barcode.
    static func numbered(_ image: CGImage) -> Int? {
        let width = image.width, height = image.height
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage().flatMap(ReviewFixtures.frameNumber(in:))
    }

    /// The viewer's composition, drawn at each timeline frame's start.
    static func viewerFrames(of project: EditingProject, count: Int, frame: CMTime) async throws -> [Int?] {
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID, forPreview: true)
        let generator = AVAssetImageGenerator(asset: composed.composition)
        generator.videoComposition = composed.videoComposition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        var shown = [Int?](repeating: nil, count: count)
        let times = (0..<count).map { CMTimeMultiply(frame, multiplier: Int32($0)) }
        for await result in generator.images(for: times) {
            guard case .success(let requested, let image, _) = result else { continue }
            let k = Int((requested.seconds / frame.seconds).rounded())
            if k < count { shown[k] = numbered(image) }
        }
        return shown
    }

    /// The export's composition, built as an export builds it, read in
    /// order as an export reads it. Not through an export session: in the
    /// whole suite, beside other suites' exports, a session here twice
    /// never finished (code-review-notes.md, F138).
    static func exportedFrames(of project: EditingProject, count: Int, frame: Double) async throws -> [Int?] {
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        let reader = try AVAssetReader(asset: composed.composition)
        let output = AVAssetReaderVideoCompositionOutput(
            videoTracks: try await composed.composition.loadTracks(withMediaType: .video),
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        output.videoComposition = sdrExport
            ? composed.videoComposition?.changing { $0.customVideoCompositorClass = SDRLayeredCompositor.self }
            : composed.videoComposition
        reader.add(output)
        #expect(reader.startReading())
        let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        var shown = [Int?](repeating: nil, count: count)
        try await OffPool.run {
            while let sample = output.copyNextSampleBuffer() {
                guard let pixels = CMSampleBufferGetImageBuffer(sample) else { continue }
                let k = Int((CMSampleBufferGetPresentationTimeStamp(sample).seconds / frame).rounded())
                guard k < count else { continue }
                let image = CIImage(cvPixelBuffer: pixels)
                shown[k] = context.createCGImage(image, from: image.extent).flatMap(numbered)
            }
        }
        return shown
    }

    /// F138's trials, by environment: a composition's own asset rather
    /// than the one cached for its file, and the export drawn in BGRA, so
    /// a frame passed through is converted once rather than twice.
    static let freshAssets = ProcessInfo.processInfo.environment["F138_FRESH_ASSET"] != nil
    static let sdrExport = ProcessInfo.processInfo.environment["F138_SDR_EXPORT"] != nil

    /// The compositor census, written to standard error, which isn't
    /// buffered, so a stalled run's log ends with the last one.
    static func census(_ label: String) {
        FileHandle.standardError.write(Data("F138 census [\(label)]: \(CompositorCensus.report())\n".utf8))
    }
}

/// Writes the census every 10 s from a dispatch thread, which a read
/// stalled on the cooperative pool doesn't hold up.
private final class CensusTicker: @unchecked Sendable {
    private let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))

    init(_ label: String) {
        timer.schedule(deadline: .now() + 10, repeating: 10)
        timer.setEventHandler { FrameIdentityTests.census("\(label), still reading") }
        timer.resume()
    }

    func stop() {
        timer.cancel()
    }
}
