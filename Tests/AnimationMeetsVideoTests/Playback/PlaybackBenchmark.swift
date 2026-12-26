import AppKit
import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Scrubs and plays stacks of effects through the player the viewer uses
/// (`PlaybackModel`, at Auto), and prints what reached the screen: pictures
/// handed to `ViewerDisplay`, not frames the compositor finished, which
/// may be too late to show. Nothing is asserted but that pictures came.
///
/// Each case has a small layer on top whose frames are numbered, read
/// back from the pictures, so a late picture of another frame doesn't pass
/// for the one asked for.
///
/// - Jumps and steps: from asking for a frame to its own picture, on a paused
///   player, one at a time with a rest between.
/// - A fast drag back and forth, 60 moves a second: pictures shown a
///   second, the longest wait for one, and how long after the last move
///   the picture last changed (it lands exactly 100 ms after they rest).
/// - Playing for `PLAYBACK_SECONDS` (10), then again from the start at the
///   size Auto settled on: the share of the timeline's frames shown, the
///   longest wait between two, and the size.
///
/// The footage is 24 fps of moving noise over a gradient, with a key frame
/// every 120: H.264 at 1080p, HEVC at 4K. It has no sound, and no copies
/// or renders are made, so this is an edit just opened or changed.
///
/// Runs only with `PLAYBACK_BENCHMARK` set: `all`, or cases separated by
/// commas (`1080-plain`); `PLAYBACK_LOOKS=glow+lightRays` adds
/// `1080-looks` and `4k-looks`, one layer with those; `AMV_PROJECT` adds `saved`, that package's main
/// timeline. Run it alone, in a release build, with the screen on: a small
/// window in a corner paces the pictures, which doesn't take the focus.
///
///     PLAYBACK_BENCHMARK=all swift test -c release -Xswiftc -enable-testing --filter PlaybackBenchmark
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["PLAYBACK_BENCHMARK"] != nil))
struct PlaybackBenchmark {
    private static let environment = ProcessInfo.processInfo.environment
    private static let playSeconds = Double(environment["PLAYBACK_SECONDS"] ?? "") ?? 10
    private static let length = 12
    private static let fps: Int32 = 24

    private struct Stack {
        var name: String
        var layers: Int
        var looks: [String]
        var moves = false
    }

    private static let stacks = [
        Stack(name: "plain", layers: 1, looks: []),
        Stack(name: "blur", layers: 1, looks: ["gaussianBlur"]),
        Stack(name: "heavy", layers: 1, looks: ["glow", "lightRays", "surfaceBlur"]),
        Stack(name: "motion", layers: 1, looks: ["glow"], moves: true),
        Stack(name: "deep", layers: 3, looks: ["glow", "lightRays", "surfaceBlur"]),
    ] + (environment["PLAYBACK_LOOKS"].map { [Stack(name: "looks", layers: 1, looks: $0.split(separator: "+").map(String.init))] } ?? [])

    @Test func run() async throws {
        let wanted = Set((Self.environment["PLAYBACK_BENCHMARK"] ?? "all").split(separator: ",").map(String.init))
        func runs(_ name: String) -> Bool { wanted.contains("all") || wanted.contains(name) }
        // A paused player hands over no pictures while the display is asleep.
        try #require(CGDisplayIsAsleep(CGMainDisplayID()) == 0, "The display is asleep: wake it first (caffeinate -u -t 5)")
        let awake = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "PlaybackBenchmark")
        defer { ProcessInfo.processInfo.endActivity(awake) }
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-play-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let markerURL = root.appending(path: "marker.mov")
        try await ReviewFixtures.writeCompressedMovie(
            to: markerURL, picture: .held(hold: 2), timing: .constant(CMTime(value: 1, timescale: Self.fps)), count: Self.length * Int(Self.fps)
        )
        let marker = MediaClip(
            name: "marker.mov", kind: .video, url: markerURL, duration: CMTime(value: CMTimeValue(Self.length), timescale: 1),
            frameRate: Double(Self.fps), colorSpace: .rec709, codecName: "H.264"
        )

        var rows = 0
        for (label, size, codec) in [
            ("1080", CGSize(width: 1920, height: 1080), AVVideoCodecType.h264), ("4k", CGSize(width: 3840, height: 2160), .hevc),
        ] {
            let chosen = Self.stacks.filter { runs("\(label)-\($0.name)") }
            guard !chosen.isEmpty else { continue }
            var sources: [MediaClip] = []
            for index in 0..<(chosen.map(\.layers).max() ?? 1) {
                let url = root.appending(path: "\(label)-\(index).mov")
                try await Self.writeFootage(to: url, size: size, codec: codec, seed: index)
                sources.append(MediaClip(
                    name: url.lastPathComponent, kind: .video, url: url, duration: CMTime(value: CMTimeValue(Self.length), timescale: 1),
                    frameRate: Double(Self.fps), colorSpace: .rec709, codecName: codec == .h264 ? "H.264" : "HEVC"
                ))
            }
            for stack in chosen {
                let project = try Self.project(stack, size: size, sources: sources, marker: marker)
                rows += try await measure("\(label)-\(stack.name)", project: project, isMarked: true)
            }
        }
        if let path = Self.environment["AMV_PROJECT"], runs("saved") {
            rows += try await measure("saved", project: ProjectStore.load(from: URL(fileURLWithPath: path)).project, isMarked: false)
        }
        try #require(rows > 0, "No case named \(wanted)")
    }

    private static func project(_ stack: Stack, size: CGSize, sources: [MediaClip], marker: MediaClip) throws -> EditingProject {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.timelines[0].frameSize = size
        for index in 0..<stack.layers {
            let added = project.importClip(sources[index], intoTimeline: t)
            let placed = try #require(added)
            // First, since it replaces the clip's stack.
            if index > 0 { project.setOpacity(60, ofClip: placed.clipID, in: t) }
            for look in stack.looks {
                let effect = project.addEffect(EffectKind(package: look), toClip: placed.clipID, in: t)
                try #require(effect != nil, "Couldn't add \(look)")
            }
            guard stack.moves else { continue }
            var move = Effect(kind: .transform, controls: [EffectControl(kind: .position)])
            move.controls[0].number.setAnimated(true, at: .zero)
            move.controls[0].number.set(ComponentValue(values: [size.width / 2, size.height / 4]), at: CMTime(value: 2, timescale: 1))
            move.controls[0].number.set(ComponentValue(values: [0, 0]), at: CMTime(value: 4, timescale: 1))
            project.editClip(placed.clipID, in: t) {
                $0.effects.append(move)
                $0.shutter.motionBlur = MotionBlur()
            }
        }
        let marked = project.importClip(marker, intoTimeline: t)
        let placed = try #require(marked)
        var shrink = Effect(kind: .transform, controls: [EffectControl(kind: .scale)])
        shrink.controls[0].number = AnimatedValue(ComponentValue(values: [Self.markerShare * 100, Self.markerShare * 100]))
        project.editClip(placed.clipID, in: t) { $0.effects = [shrink] }
        return project
    }

    /// How much of the frame's width and height the marker takes, in its
    /// middle: a small movie of `ReviewFixtures`, whose frames are numbered.
    private static let markerShare = 0.25

    /// The frame number in the marker of `buffer`, a picture of the
    /// timeline; nil when it can't be read. Read by the CPU, from sixteen
    /// places, so that looking doesn't wait behind what the GPU draws.
    private static func frameNumber(in buffer: CVPixelBuffer) -> Int? {
        let width = Double(CVPixelBufferGetWidth(buffer)), height = Double(CVPixelBufferGetHeight(buffer))
        let format = CVPixelBufferGetPixelFormatType(buffer)
        guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let planar = CVPixelBufferIsPlanar(buffer)
        guard let base = planar ? CVPixelBufferGetBaseAddressOfPlane(buffer, 0) : CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let stride = planar ? CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) : CVPixelBufferGetBytesPerRow(buffer)
        let share = Double(ReviewFixtures.barHeight) / Double(ReviewFixtures.height)
        let row = Int(height * (0.5 - markerShare / 2 + markerShare * share / 2))
        var number = 0
        for bar in 0..<ReviewFixtures.bars {
            let across = (Double(bar) + 0.5) / Double(ReviewFixtures.bars)
            let place = base + row * stride, x = Int(width * (0.5 - markerShare / 2 + markerShare * across))
            let level: Double
            switch format {
            case kCVPixelFormatType_32BGRA: level = Double(place.load(fromByteOffset: x * 4 + 1, as: UInt8.self)) / 255
            case kCVPixelFormatType_64RGBAHalf: level = Double(place.load(fromByteOffset: x * 8 + 2, as: Float16.self))
            case kCVPixelFormatType_ARGB2101010LEPacked: level = Double(place.load(fromByteOffset: x * 4, as: UInt32.self) >> 10 & 1023) / 1023
            default: return nil
            }
            number = number << 1 | (level > 0.5 ? 1 : 0)
        }
        return number
    }

    // MARK: Measuring

    /// Prints each row as it comes, past the buffer of a pipe, so a run
    /// stopped early keeps what it measured.
    private struct Rows {
        private(set) var count = 0

        mutating func append(_ row: String) {
            count += 1
            print("PlaybackBenchmark: \(row)")
            fflush(stdout)
        }
    }

    /// The pictures shown, by when, noticed by asking often.
    @MainActor private final class Watch {
        private let display: ViewerDisplay
        private var last: CVPixelBuffer?
        private(set) var shown: [Double] = []
        /// The number each shown frame holds; nil when it has none.
        private(set) var numbers: [Int?] = []

        init(_ display: ViewerDisplay) {
            self.display = display
            last = display.buffer
        }

        func look() {
            guard display.buffer !== last else { return }
            last = display.buffer
            shown.append(CACurrentMediaTime())
            numbers.append(last.flatMap(PlaybackBenchmark.frameNumber))
        }

        func look(for seconds: Double, until done: @MainActor () -> Bool = { false }) async {
            let end = CACurrentMediaTime() + seconds
            while CACurrentMediaTime() < end, !done() {
                try? await Task.sleep(for: .milliseconds(1)) // real time: a benchmark: watches the screen as it goes
                look()
            }
        }
    }

    private static func spread(_ times: [Double]) -> String {
        let sorted = times.sorted()
        guard !sorted.isEmpty else { return "none" }
        return String(
            format: "median %.0f, 9 in 10 under %.0f, most %.0f ms", sorted[sorted.count / 2] * 1000,
            sorted[min(sorted.count - 1, sorted.count * 9 / 10)] * 1000, sorted[sorted.count - 1] * 1000
        )
    }

    nonisolated private static func draw(_ time: CMTime, with generator: HandedOver<AVAssetImageGenerator>) async throws {
        _ = try await generator.value.image(at: time)
    }

    private func measure(_ name: String, project: EditingProject, isMarked: Bool) async throws -> Int {
        let t = project.rootTimelineID
        let timeline = try #require(project.timeline(id: t))
        let rate = timeline.frameRate
        let playback = PlaybackModel()
        let quality = playback.quality
        playback.quality = .auto
        defer { playback.quality = quality }

        // A window for the display link to follow a screen by.
        let window = NSPanel(
            contentRect: CGRect(x: 40, y: 40, width: 480, height: 270), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.level = .floating
        let view = NSView(frame: CGRect(x: 0, y: 0, width: 480, height: 270))
        view.wantsLayer = true
        window.contentView = view
        window.orderFrontRegardless()
        let layer = try #require(view.layer)
        playback.display.attach(layer, host: view)
        defer {
            playback.pause()
            playback.clearItem()
            playback.display.detach(layer, host: view)
            window.orderOut(nil)
        }

        // As the viewer's pipeline builds it: Auto goes by the meter.
        playback.storeValues(project.clipsByID)
        let composed = try await CompositionExporter.buildComposedTimeline(
            for: project, timelineID: t, forPreview: true, meter: playback.meter, options: playback.drawingOptions
        )
        // Drawn without the player, for how much of the times below is drawing.
        let generator = AVAssetImageGenerator(asset: composed.composition)
        generator.videoComposition = composed.videoComposition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let drawing = HandedOver(value: generator)
        var alone: [Double] = []
        for frame in 0..<12 {
            let start = CACurrentMediaTime()
            try await Self.draw(CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(rate.rounded())), with: drawing)
            alone.append(CACurrentMediaTime() - start)
        }
        _ = playback.meter.drain()
        let opened = CACurrentMediaTime()
        let swapped = await playback.swap(to: composed, key: StructureKey(project: project), frameRate: rate, at: .zero)
        try #require(swapped)
        var rows = Rows()
        rows.append(String(format: "%@: first picture %.0f ms after the build", name, (CACurrentMediaTime() - opened) * 1000))
        rows.append("\(name), a frame drawn alone: \(Self.spread(Array(alone.dropFirst(2)))), memory kept to \(playback.memoryScale)")
        let frames = Int(min(timeline.duration.seconds, 60) * rate)
        func time(_ frame: Int) -> CMTime { CMTime(seconds: Double(frame) / rate, preferredTimescale: 24_000) }
        let watch = Watch(playback.display)
        await watch.look(for: 1)

        var others = 0
        /// Asks for `frame` and gives how long its own picture took,
        /// counting those of other frames shown first; without numbers to
        /// go by, the first picture.
        func wait(for frame: Int) async -> Double? {
            let before = watch.shown.count, asked = CACurrentMediaTime()
            playback.seek(to: time(frame))
            await watch.look(for: 5) { watch.shown.count > before && (!isMarked || watch.numbers.last == frame) }
            let came = isMarked ? watch.numbers[before...].firstIndex(of: frame) : watch.shown.indices.contains(before) ? before : nil
            others += (came ?? watch.shown.count) - before
            let took = came.map { watch.shown[$0] - asked }
            // So that the next isn't taken for part of a fast drag.
            await watch.look(for: 0.15)
            return took
        }
        func paused(_ what: String) async {
            var jumps: [Double] = [], steps: [Double] = [], missed = 0
            others = 0
            for index in 1...30 {
                if let took = await wait(for: (index * 397) % (frames - 2) + 1) { jumps.append(took) } else { missed += 1 }
            }
            let from = frames / 3
            _ = await wait(for: from)
            for index in 1...24 {
                if let took = await wait(for: from + index) { steps.append(took) } else { missed += 1 }
            }
            rows.append("\(name), \(what) at \(playback.level.label): jumps \(Self.spread(jumps)); steps \(Self.spread(steps)); \(missed) never came, \(others) pictures of other frames came first")
        }
        func drag(_ what: String) async {
            await watch.look(for: 1)
            let before = watch.shown.count, start = CACurrentMediaTime()
            var move = 0, asked = 0
            while CACurrentMediaTime() - start < 3 {
                move += 1
                // Over two thirds of the timeline and most of the way back.
                let place = 0.5 - 0.5 * cos(Double(move) / 180 * 1.6 * .pi)
                asked = Int(place * Double(frames) * 2 / 3)
                playback.seek(to: time(asked))
                let next = start + Double(move) / 60
                await watch.look(for: next - CACurrentMediaTime())
            }
            let stopped = CACurrentMediaTime()
            let shown = watch.shown[before...].filter { $0 <= stopped }
            let waits = zip([start] + shown, shown + [stopped]).map { $1 - $0 }
            await watch.look(for: 3)
            let landed = (watch.shown.last ?? stopped) - stopped
            let last = isMarked ? (watch.numbers.last ?? nil).map(String.init) ?? "unreadable" : "not read"
            rows.append(String(
                format: "%@, %@: %.0f pictures a second, longest wait %.0f ms, settled %.0f ms after the last move, on frame %@ of %d asked", name, what,
                Double(shown.count) / (stopped - start), (waits.max() ?? 0) * 1000, landed * 1000, last, asked
            ))
        }
        func play(_ what: String) async {
            playback.seek(to: .zero)
            await watch.look(for: 1.5)
            let before = watch.shown.count, start = CACurrentMediaTime()
            let seconds = min(Self.playSeconds, Double(frames) / rate - 0.5)
            playback.togglePlayback()
            var levels: [String] = [], load = 0.0
            var last: PreviewLevel?
            await watch.look(for: seconds) {
                if playback.level != last {
                    last = playback.level
                    levels.append(String(format: "%@ from %.1f s", playback.level.label, CACurrentMediaTime() - start))
                }
                load = playback.meter.load?.share ?? load
                return false
            }
            let shown = Array(watch.shown[before...])
            let position = playback.player.currentTime().seconds
            playback.pause()
            guard let first = shown.first else { return rows.append("\(name), \(what): nothing shown") }
            /// The share of the frames due from `a` on that were shown.
            func share(from a: Double) -> Double {
                let part = shown.filter { $0 >= a }
                guard let begun = part.first, let ended = part.last, ended > begun else { return 0 }
                return Double(part.count - 1) / ((ended - begun) * rate)
            }
            let waits = zip(shown, shown.dropFirst()).map { $1 - $0 }
            rows.append(String(
                format: "%@, %@: first picture %.0f ms, %.0f%% of frames shown (%.0f%% in the last half), longest wait %.0f ms, load %.2f, reached %.1f s of %.1f; %@",
                name, what, (first - start) * 1000, share(from: first) * 100, share(from: start + seconds / 2) * 100,
                (waits.max() ?? 0) * 1000, load, position, seconds, levels.joined(separator: ", ")
            ))
            await watch.look(for: 1)
        }

        await paused("paused")
        await drag("dragging")
        await play("playing")
        await play("playing again")
        if playback.level != .full { await paused("paused after playing") }
        #expect(!watch.shown.isEmpty)
        // Without it Auto can't have been tried.
        #expect(playback.meter.load != nil)
        return rows.count
    }

    // MARK: Footage

    /// `seconds` long, 24 fps, with no cuts: a drifting gradient under drifting blotches.
    static func writeFootage(to url: URL, size: CGSize, codec: AVVideoCodecType, seed: Int, seconds: Int = length) async throws {
        let width = Int(size.width), height = Int(size.height)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: codec, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoMaxKeyFrameIntervalKey: 120, AVVideoAllowFrameReorderingKey: true,
                AVVideoAverageBitRateKey: width > 2000 ? 50_000_000 : 16_000_000,
            ] as [String: Any],
        ])
        input.mediaTimeScale = fps
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        let context = CIContext()
        let bounds = CGRect(origin: .zero, size: size)
        let noise = try #require(CIFilter.randomGenerator().outputImage)
        for frame in 0..<(seconds * Int(fps)) {
            while !input.isReadyForMoreMediaData {
                if writer.status == .failed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
                try await Task.sleep(for: .milliseconds(1)) // real time: polls the writer's input, ready again within milliseconds
            }
            let gradient = CIFilter.linearGradient()
            gradient.point0 = CGPoint(x: Double(frame * 12), y: 0)
            gradient.point1 = CGPoint(x: Double(frame * 12) + size.width, y: size.height)
            gradient.color0 = CIColor(red: 0.1, green: 0.2, blue: 0.5)
            gradient.color1 = CIColor(red: 0.9, green: 0.6, blue: 0.3)
            // Blotches a few dozen pixels across, drifting.
            let drift = CGAffineTransform(scaleX: 24, y: 24)
                .concatenating(CGAffineTransform(translationX: Double(-frame * 7 - seed * 500), y: Double(-frame * 3)))
            let texture = noise.transformed(by: drift).applyingFilter("CIColorMatrix", parameters: [
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0.35),
            ])
            let image = texture.composited(over: try #require(gradient.outputImage)).cropped(to: bounds)
            let pool = try #require(adaptor.pixelBufferPool)
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            let pixels = try #require(buffer)
            context.render(image, to: pixels, bounds: bounds, colorSpace: CGColorSpace(name: CGColorSpace.itur_709))
            guard adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: fps)) else {
                throw writer.error ?? CocoaError(.fileWriteUnknown)
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }
}
