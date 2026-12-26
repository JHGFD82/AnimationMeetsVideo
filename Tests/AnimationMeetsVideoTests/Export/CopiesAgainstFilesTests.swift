import AVFoundation
import CoreImage
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Every edit looks the same read from its footage's ProRes copy
/// (`ViewerCopies`) as from the file itself, which is read until the copy
/// is made. The footage is H.264 with B-frames, stored after the frames
/// that follow them, which AVFoundation has shown in their place (F225);
/// each edit is made twice, a frame apart, so that what it stops on or
/// turns round at is a B-frame in one of them; and once from a copy of
/// the whole file, once from three of its parts, as scenes are copied.
/// The viewer is tried with some of them, and with all when
/// `COPIES_IN_VIEWER=1`.
@Suite(.serialized) struct CopiesAgainstFilesTests {
    enum Edit: String, CaseIterable, Sendable {
        case forward, pingPong, pingPongSlow, pingPongAt30, slowing, nearlyStill, ramp, rampBackwards, fast
        case nestedBackwards, nestedPingPong, nestedSlow, patternLoop, patternHold, patternPingPong, patternTiny
        case looped, loopedBackwards, loopedFast, loopedNested, loopedOneFrame
        case stutter, singleFrames, repeated, upAgain, stepBack, twoFrames, sliver, backwardsTwice
        case echo, echoBackwards, trails, blend, opticalFlow, slitScan, feedback, dissolve
    }

    static func frames(_ count: Int64) -> CMTime { CMTime(value: count, timescale: 24) }

    static func project(_ edit: Edit, later: Int64, footage url: URL) throws -> EditingProject {
        var project = EditingProject.empty
        let size = CGSize(width: ReviewFixtures.width, height: ReviewFixtures.height)
        project.timelines[0].frameSize = size
        let main = project.rootTimelineID
        let media = MediaClip(name: "Numbered", kind: .video, url: url, duration: frames(60), frameRate: 24, colorSpace: .rec709, codecName: "H.264")
        project.clips.append(media)
        func clip(_ from: Int64, _ to: Int64, at start: CMTime = .zero, speed: AnimatedValue<Double> = AnimatedValue(100)) -> TimelineClip {
            var clip = TimelineClip(source: .media(media.id), startOffset: start, trimStart: frames(from + later), trimEnd: frames(to + later))
            clip.time.speed = speed
            return clip
        }
        /// Forwards, then on from there: what is held or turned round at
        /// is what was just shown.
        func then(_ from: Int64, _ to: Int64, _ speed: AnimatedValue<Double>) -> [TimelineClip] {
            [clip(20, 28), clip(from, to, at: frames(8), speed: speed)]
        }
        func nested(_ clips: [TimelineClip], isPattern: Bool = false) -> UUID {
            let id: UUID
            if isPattern {
                id = project.addPattern(name: "Inner", like: project.timelines[0])
                project.editPattern(id) { $0.cell.changeControl(.cellSize) { $0.number = AnimatedValue(ComponentValue(values: [size.width, size.height])) } }
            } else {
                id = project.addTimeline(name: "Inner", frameSize: size, frameRate: 24, colorSpace: .rec709)
            }
            project.updateTimeline(id) { $0.layers = [TimelineLayer(clips: clips)] }
            return id
        }
        func playing(_ id: UUID, _ length: Int64, speed: Double = 100, after: AfterItsEnd? = nil) -> TimelineClip {
            var clip = TimelineClip(source: .timeline(id), startOffset: .zero, trimStart: .zero, trimEnd: frames(length))
            clip.time.speed = AnimatedValue(speed)
            clip.afterItsEnd = after
            return clip
        }
        /// `clip` repeating the footage between two of its frames, for four
        /// iterations.
        func looped(_ from: Int64, _ to: Int64, speed: Double = 100) -> [TimelineClip] {
            var looped = clip(from, from + 4 * (to - from), speed: AnimatedValue(speed))
            looped.loop = ClipLoop(start: looped.trimStart, length: frames(to - from))
            return [looped]
        }
        func ramp(_ a: Double, _ b: Double) -> AnimatedValue<Double> {
            AnimatedValue(a, keyframes: [Keyframe(time: frames(20 + later), value: a), Keyframe(time: frames(32 + later), value: b)])
        }
        var clips: [TimelineClip]
        var effect: EffectKind?
        switch edit {
        case .forward: clips = then(28, 40, AnimatedValue(100))
        case .pingPong: clips = then(20, 28, AnimatedValue(-100))
        case .pingPongSlow: clips = then(20, 28, AnimatedValue(-37.5))
        case .pingPongAt30:
            project.timelines[0].frameRate = 30
            clips = then(20, 28, AnimatedValue(-100))
        case .slowing: clips = then(28, 34, AnimatedValue(25))
        case .nearlyStill: clips = then(28, 29, AnimatedValue(2))
        case .ramp: clips = [clip(20, 32, speed: ramp(100, 10))]
        case .rampBackwards: clips = [clip(20, 32, speed: ramp(-10, -200))]
        case .fast: clips = then(28, 48, AnimatedValue(300))
        case .nestedBackwards: clips = [playing(nested(then(28, 36, AnimatedValue(100))), 16, speed: -100)]
        case .nestedPingPong: clips = [playing(nested(then(20, 28, AnimatedValue(-100))), 16, speed: 50)]
        case .nestedSlow: clips = [playing(nested(then(28, 36, AnimatedValue(100))), 16, speed: 37.5)]
        case .patternLoop: clips = [playing(nested([clip(20, 27)], isPattern: true), 24)]
        case .patternHold: clips = [playing(nested([clip(20, 27)], isPattern: true), 24, after: .hold)]
        case .patternPingPong: clips = [playing(nested(then(20, 28, AnimatedValue(-100)), isPattern: true), 40)]
        case .patternTiny: clips = [playing(nested([clip(20, 22)], isPattern: true), 96, speed: 400)]
        case .looped: clips = looped(20, 27)
        case .loopedBackwards: clips = looped(20, 27, speed: -100)
        case .loopedFast: clips = looped(20, 27, speed: 300)
        case .loopedNested:
            clips = [playing(nested(then(28, 36, AnimatedValue(100))), 28)]
            clips[0].loop = ClipLoop(start: frames(4), length: frames(7))
        case .loopedOneFrame: clips = looped(20, 21) + [clip(20, 28, at: frames(4))]
        case .stutter: clips = [clip(20, 28), clip(26, 28, at: frames(8)), clip(26, 28, at: frames(10)), clip(26, 34, at: frames(12))]
        case .singleFrames:
            clips = [clip(20, 28)] + [40, 33, 27, 21, 34, 28].enumerated().map { clip($1, $1 + 1, at: frames(8 + Int64($0))) }
        case .twoFrames:
            clips = [clip(20, 28)] + [40, 33, 27, 21, 34, 28].enumerated().map { clip($1, $1 + 2, at: frames(8 + 2 * Int64($0))) }
        case .repeated: clips = [clip(20, 28)] + (0..<5).map { clip(27, 28, at: frames(8 + $0)) }
        case .upAgain: clips = [clip(20, 28, speed: AnimatedValue(-100)), clip(20, 28, at: frames(8))]
        case .sliver:
            clips = then(27, 28, AnimatedValue(5))
            clips[1].trimEnd = CMTimeAdd(clips[1].trimStart, CMTime(value: 1, timescale: 96))
        case .backwardsTwice: clips = then(20, 28, AnimatedValue(-100)) + [clip(20, 28, at: frames(16), speed: AnimatedValue(-200)), clip(20, 28, at: frames(20))]
        case .stepBack: clips = then(27, 35, AnimatedValue(100))
        case .echo, .echoBackwards:
            clips = then(20, 28, AnimatedValue(edit == .echo ? 100 : -100))
            clips[1].time.echo = Echo(count: 3, delay: frames(2), decay: 0.6)
        case .trails:
            clips = then(28, 40, AnimatedValue(100))
            clips[1].shutter.trails = Trails(count: 3, delay: frames(2))
        case .blend, .opticalFlow:
            clips = then(28, 34, AnimatedValue(40))
            clips[1].time.frameBlending = edit == .blend ? .blend : .opticalFlow
        case .slitScan, .feedback:
            clips = then(28, 40, AnimatedValue(100))
            effect = edit == .slitScan ? .slitScan : EffectKind(rawValue: "feedback")
        case .dissolve: clips = [clip(20, 28), clip(40, 50, at: frames(8))]
        }
        project.updateTimeline(main) { $0.layers = [TimelineLayer(clips: clips)] }
        project.settlePatternClips()
        if let effect { _ = project.addEffect(effect, toClip: clips[1].id, in: main) }
        if edit == .dissolve {
            let layer = project.timelines[0].layers[0].id
            project.setTransition(.crossDissolve, at: .leading, of: clips[1].id, in: main, layer: layer)
            project.applyJointEdit(.place(duration: frames(6), lead: frames(3)), at: clips[1].id, in: main, layer: layer)
        }
        return project
    }

    /// Each frame's brightness at every other pixel.
    static func pictures(of project: EditingProject, from copies: ViewerCopyIndex?, inViewer: Bool) async throws -> [Int: [UInt8]] {
        let id = project.rootTimelineID, rate = project.timelines[0].frameRate
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: id, forPreview: inViewer, viewerCopies: copies)
        func brightness(_ image: CIImage) -> [UInt8] {
            let width = Int(image.extent.width), height = Int(image.extent.height)
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            context.render(image, toBitmap: &bytes, rowBytes: width * 4, bounds: image.extent, format: .RGBA8, colorSpace: nil)
            return stride(from: 0, to: height, by: 2).flatMap { y in stride(from: 0, to: width, by: 2).map { bytes[(y * width + $0) * 4 + 1] } }
        }
        let count = Int((project.timelines[0].duration.seconds * rate).rounded(.down))
        var found: [Int: [UInt8]] = [:]
        if inViewer {
            let generator = AVAssetImageGenerator(asset: composed.composition)
            generator.videoComposition = composed.videoComposition
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            // Backwards, so each is a seek.
            for frame in (0..<count).reversed() {
                let image = try await generator.image(at: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(rate))).image
                found[frame] = brightness(CIImage(cgImage: image, options: [.colorSpace: NSNull()]))
            }
            return found
        }
        let reader = try AVAssetReader(asset: composed.composition)
        let output = AVAssetReaderVideoCompositionOutput(
            videoTracks: try await composed.composition.loadTracks(withMediaType: .video),
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        output.videoComposition = composed.videoComposition
        reader.add(output)
        #expect(reader.startReading())
        try await OffPool.run {
            while let sample = output.copyNextSampleBuffer() {
                guard let pixels = CMSampleBufferGetImageBuffer(sample) else { continue }
                found[Int((CMSampleBufferGetPresentationTimeStamp(sample).seconds * rate).rounded())] =
                    brightness(CIImage(cvPixelBuffer: pixels, options: [.colorSpace: NSNull()]))
            }
        }
        return found.filter { $0.key < count }
    }

    static let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

    static func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 255 }
        return Double(zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(a.count)
    }

    private actor Footage {
        static let shared = Footage()
        private var making: Task<(URL, [ViewerCopyIndex]), Error>?

        func made() async throws -> (URL, [ViewerCopyIndex]) {
            if let making { return try await making.value }
            let task = Task {
                let folder = FileManager.default.temporaryDirectory.appending(path: "amv-copies-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let file = folder.appending(path: "file.mov")
                try await ReviewFixtures.writeCompressedMovie(to: file, picture: .gradient, timing: .constant(CMTime(value: 1, timescale: 24)), count: 60)
                var indexes: [ViewerCopyIndex] = []
                for (number, cuts) in [[0, 60], [0, 27, 34, 60]].enumerated() as EnumeratedSequence<[[Int64]]> {
                    var copies: [ViewerCopyIndex.Copy] = []
                    for (from, to) in zip(cuts, cuts.dropFirst()) {
                        let range = CMTimeRange(start: frames(from), end: frames(to)), copy = folder.appending(path: "copy-\(number)-\(from).mov")
                        copies.append(.init(range: range, url: copy, offset: try await ViewerCopies.copy(file, range: range, to: copy) { _ in }))
                    }
                    indexes.append(ViewerCopyIndex(copies: [file.standardizedFileURL: copies]))
                }
                return (file, indexes)
            }
            making = task
            return try await task.value
        }
    }

    @Test(arguments: Edit.allCases, [Int64(0), 1])
    func anEditLooksTheSameFromEither(_ edit: Edit, later: Int64) async throws {
        let (file, indexes) = try await Footage.shared.made()
        let project = try Self.project(edit, later: later, footage: file)
        let everyViewer = ProcessInfo.processInfo.environment["COPIES_IN_VIEWER"] != nil
        for inViewer in everyViewer || [.pingPong, .patternHold, .nestedSlow].contains(edit) ? [false, true] : [false] {
            let fromFile = try await Self.pictures(of: project, from: nil, inViewer: inViewer)
            let fromCopy = try await Self.pictures(of: project, from: indexes[Int(later)], inViewer: inViewer)
            #expect(!fromCopy.isEmpty && fromFile.count == fromCopy.count)
            let apart = fromCopy.keys.sorted().compactMap { frame -> String? in
                let difference = Self.difference(fromFile[frame] ?? [], fromCopy[frame]!)
                // Encoding makes about 0.4, and the next frame 2 at least.
                return difference > 1 ? "\(frame): \((difference * 10).rounded() / 10)" : nil
            }
            #expect(apart.isEmpty, "\(inViewer ? "viewer" : "export"), \(apart.count) of \(fromCopy.count) frames: \(apart.prefix(12))")
        }
    }
}
