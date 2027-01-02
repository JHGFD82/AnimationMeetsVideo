import AVFoundation
import CoreImage
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Work stopped partway, over and over, at moments that fall anywhere in
/// it: renders by edits, the viewer's reads and seeks by scrubbing, and
/// exports by Stop. Everything is the app's own, with nothing stood in
/// for, and what is left at the end must be what doing it once, unhurried,
/// gives. The moments come from a seed, but what they fall on depends on
/// the Mac, so no two runs are alike.
///
/// Runs only with `CANCEL_STRESS` set to a number of rounds; run it alone:
///
///     CANCEL_STRESS=100 swift test --filter CancellationStress
///
/// `CANCEL_SEED` gives other moments.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["CANCEL_STRESS"] != nil))
struct CancellationStress {
    private static let rounds = Int(ProcessInfo.processInfo.environment["CANCEL_STRESS"] ?? "") ?? 100
    private static let seed = UInt64(ProcessInfo.processInfo.environment["CANCEL_SEED"] ?? "") ?? 1

    private static func say(_ row: String) {
        print("CancellationStress: \(row)")
        fflush(stdout)
    }

    private static func pause(_ milliseconds: Int) async {
        try? await Task.sleep(for: .milliseconds(milliseconds)) // real time: a stress test: stops land anywhere in real work
    }

    // MARK: Renders

    private final class Tally: @unchecked Sendable {
        private let lock = NSLock()
        private var counts: [String: Int] = [:]
        func add(_ what: String) { lock.withLock { counts[what, default: 0] += 1 } }
        subscript(_ what: String) -> Int { lock.withLock { counts[what] ?? 0 } }
    }

    /// Edits, undone and made again, with playing and drags between, while
    /// real renders run: what the scheduler says is rendered is on the
    /// disk, nothing stopped counts as failed, what no step uses is
    /// deleted, and the renders show what drawing the clips shows.
    @Test func editsDuringRenders() async throws {
        let sandbox = try await RenderSandbox()
        defer { sandbox.cleanUp() }
        var (project, top, _) = try sandbox.stackedProject()
        let t = project.rootTimelineID
        project.timelines[0].frameSize = CGSize(width: 1920, height: 1080)
        for second in [1, 2] {
            project.split(top.clipID, in: t, layer: top.layerID, atTimelineTime: CMTime(value: CMTimeValue(second), timescale: 1))
            let pieces = project.timeline(id: t)?.layer(id: top.layerID)?.clips ?? []
            top.clipID = try #require(pieces.last?.id)
        }
        let pieces = try #require(project.timeline(id: t)?.layer(id: top.layerID)?.clips.map(\.id))
        try #require(pieces.count == 3)

        let history = ProjectHistory(project: project)
        let scheduler = RenderScheduler()
        scheduler.idleSeconds = 0.01
        scheduler.history = history
        scheduler.packageURL = sandbox.packageURL
        let cache = try #require(scheduler.cache)
        let tally = Tally()
        scheduler.render = { segment, composed, cache, progress in
            tally.add("started")
            do {
                try await SegmentRenderer.render(segment, from: composed, into: cache, progress: progress)
                tally.add("finished")
            } catch {
                tally.add(error is CancellationError ? "stopped" : "failed: \(error)")
                throw error
            }
        }
        func files() -> Set<String> {
            Set(((try? FileManager.default.contentsOfDirectory(atPath: cache.folder.path)) ?? []).filter { !$0.hasPrefix(".") })
        }
        func build(_ project: EditingProject, cache: RenderCache? = nil) async throws -> ComposedTimeline {
            try await CompositionExporter.buildComposedTimeline(
                for: project, timelineID: t, forPreview: true, cache: cache, viewerCopies: scheduler.viewerCopies.index
            )
        }
        func show(_ project: EditingProject) async throws {
            scheduler.update(project: project, timelineID: t, segments: try await build(project).segments)
        }
        try await show(project)
        try await waitUntil("the copies to be made") { scheduler.viewerCopies.isSettled }
        try await show(project)

        var random = SeededGenerator(state: Self.seed)
        var now = Date()
        for round in 0..<Self.rounds {
            switch Int.random(in: 0..<10, using: &random) {
            case 0:
                scheduler.setPlaying(true)
                await Self.pause(Int.random(in: 0...50, using: &random))
                scheduler.setPlaying(false)
            case 1:
                scheduler.setInteracting(true)
                await Self.pause(Int.random(in: 0...50, using: &random))
                scheduler.setInteracting(false)
            case 2: scheduler.noteActivity()
            case 3: scheduler.renderNow()
            default:
                // Few values, so that it comes back to ones seen before, as undo does.
                let piece = pieces.randomElement(using: &random)!
                project.setOpacity([30, 50, 70].randomElement(using: &random)!, ofClip: piece, in: t)
                now += 5
                history.projectDidChange(project, now: now)
                // As the pipeline does: at the edit, then once it's built.
                if Bool.random(using: &random) { scheduler.noteActivity() }
                try await show(project)
            }
            // Half the time, the next lands in a render.
            if Bool.random(using: &random) {
                let asked = ContinuousClock.now
                while scheduler.active == nil, !scheduler.pending.isEmpty, ContinuousClock.now - asked < .seconds(1) { await Self.pause(1) }
                await Self.pause(Int.random(in: 0...80, using: &random))
            } else {
                await Self.pause(Int.random(in: 0...500, using: &random))
            }
            let there = files()
            let missing = scheduler.rendered.filter { !there.contains("\($0).mov") }
            #expect(missing.isEmpty, "round \(round): said to be rendered, but not there")
            #expect(scheduler.failed.isEmpty, "round \(round): \(scheduler.failed.values.sorted())")
        }
        scheduler.renderNow()
        try await waitUntil("the last renders") { scheduler.pending.isEmpty && scheduler.active == nil }
        try await show(project)
        Self.say("renders: \(tally["started"]) started, \(tally["stopped"]) stopped partway, \(tally["finished"]) finished")
        #expect(tally["started"] == tally["stopped"] + tally["finished"])
        #expect(tally["stopped"] > 0, "No render was stopped, so nothing was tried")

        #expect(scheduler.failed.isEmpty)
        let left = files()
        #expect(!left.contains { $0.contains("partial") }, "\(left)")
        // Each with the file beside it that names its frames.
        let kept = Set(RenderUse.of(package: sandbox.packageURL).kept.flatMap { ["\($0).mov", "\($0).frames"] })
        #expect(left.isSubset(of: kept), "\(left.subtracting(kept).count) renders no step uses")

        let drawn = try await build(project), played = try await build(project, cache: cache)
        let needed = drawn.segments.filter(\.needsRender)
        #expect(played.cachedKeys == Set(needed.map(\.key)))
        for segment in needed {
            let file = try #require(cache.file(for: segment.key))
            let length = try await AVURLAsset(url: file).load(.duration)
            #expect(abs(length.seconds - segment.range.duration.seconds) < 0.001)
            let middle = CMTimeAdd(segment.range.start, CMTimeMultiplyByRatio(segment.range.duration, multiplier: 1, divisor: 2))
            let from = try await grayLevel(of: drawn, at: middle), shown = try await grayLevel(of: played, at: middle)
            #expect(abs(from - shown) < 8, "\(middle.seconds) s: drawn \(from), rendered \(shown)")
        }
        scheduler.packageURL = nil
    }

    // MARK: Scrubbing

    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// A small copy of a picture, to compare.
    private static func small(_ buffer: CVPixelBuffer) -> [UInt8] {
        let width = 40, height = 22
        let image = CIImage(cvPixelBuffer: buffer)
        let scaled = image.transformed(by: CGAffineTransform(
            scaleX: CGFloat(width) / image.extent.width, y: CGFloat(height) / image.extent.height
        ))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        context.render(
            scaled, toBitmap: &pixels, rowBytes: width * 4, bounds: CGRect(x: 0, y: 0, width: width, height: height),
            format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        return pixels
    }

    /// How far apart two pictures are at their worst point, in 255ths.
    private static func difference(_ a: [UInt8], _ b: [UInt8]) -> Int {
        zip(a, b).map { abs(Int($0) - Int($1)) }.max() ?? 0
    }

    /// Fast moves of the playhead, rests of any length and edits of values
    /// and of structure, through the viewer's own pipeline. Left alone, it
    /// shows what a player that only ever went there shows, and goes on
    /// showing it; and so does every frame kept for scrubbing.
    @Test func scrubbingAndEdits() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-scrub-stress-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let count = 240, frame = CMTime(value: 1, timescale: 24)
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.timelines[0].frameSize = CGSize(width: ReviewFixtures.width, height: ReviewFixtures.height)
        var top: (layerID: UUID, clipID: UUID)?
        for (index, picture) in [ReviewFixtures.Picture.outlines, .held(hold: 1)].enumerated() {
            let url = folder.appending(path: "\(index).mov")
            try await ReviewFixtures.writeCompressedMovie(to: url, picture: picture, timing: .constant(frame), count: count)
            top = project.importClip(MediaClip(
                name: "\(index)", kind: .video, url: url, duration: CMTimeMultiply(frame, multiplier: Int32(count)),
                frameRate: 24, colorSpace: .rec709, codecName: "H.264"
            ), intoTimeline: t)
        }
        let clip = try #require(top)
        project.setOpacity(60, ofClip: clip.clipID, in: t)

        func source(_ project: EditingProject) -> ViewerSource {
            ViewerSource(project: project, renderProject: project, timelineID: t)
        }
        let playback = PlaybackModel()
        let pipeline = ViewerPipeline(playback: playback, renderer: nil)
        defer { playback.clearItem() }
        pipeline.send(.appeared(source(project), at: .zero))
        try await waitUntil("the first picture") { playback.display.buffer != nil && pipeline.phase == .ready }

        /// What an unhurried player shows at each of `times`.
        func expected(_ project: EditingProject, at times: [CMTime]) async throws -> [[UInt8]] {
            let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t, forPreview: true)
            let fresh = PlaybackModel()
            defer { fresh.clearItem() }
            fresh.scrubCache.settleSeconds = 1000
            var pictures: [[UInt8]] = []
            for time in times {
                await fresh.swap(to: composed, key: StructureKey(project: project), frameRate: 24, at: time)
                let buffer = try #require(fresh.display.buffer)
                pictures.append(Self.small(buffer))
            }
            return pictures
        }

        var random = SeededGenerator(state: Self.seed)
        var moves = 0, edits = 0, keptChecked = 0, slowest = 0.0
        for round in 0..<Self.rounds {
            var at = Int.random(in: 0..<count, using: &random)
            // Every other round ends in edits among the last moves, whose new
            // items go in as the playhead goes elsewhere, and is over sooner.
            let isQuick = !round.isMultiple(of: 2)
            let steps = Int.random(in: 3...(isQuick ? 8 : 25), using: &random)
            for step in 0..<steps {
                if Int.random(in: 0..<6, using: &random) == 0 || isQuick && step >= steps - 2 {
                    edits += 1
                    if Bool.random(using: &random) {
                        project.setOpacity(Double(Int.random(in: 2...9, using: &random) * 10), ofClip: clip.clipID, in: t)
                    } else {
                        project.moveClip(clip.clipID, in: t, layer: clip.layerID, onto: nil, to: CMTimeMultiply(frame, multiplier: Int32.random(in: 0...20, using: &random)))
                    }
                    pipeline.show(source(project))
                }
                at = Int.random(in: 0..<4, using: &random) == 0
                    ? Int.random(in: 0..<count, using: &random) : min(max(at + Int.random(in: -12...12, using: &random), 0), count - 1)
                playback.seek(to: CMTimeMultiply(frame, multiplier: Int32(at)))
                moves += 1
                // Mostly a drag's pace; now and then a rest long enough for
                // the reads around the playhead to have begun.
                await Self.pause(Int.random(in: 0..<8, using: &random) == 0 ? Int.random(in: 300...900, using: &random) : Int.random(in: 0...16, using: &random))
            }
            let time = CMTimeMultiply(frame, multiplier: Int32(at))
            let picture = try await expected(project, at: [time])[0]
            let rested = ContinuousClock.now
            var apart = 256
            while apart > 10, ContinuousClock.now - rested < .seconds(8) {
                await Self.pause(10)
                apart = playback.display.buffer.map { Self.difference(Self.small($0), picture) } ?? 256
            }
            let took = ContinuousClock.now - rested
            slowest = max(slowest, Double(took.components.seconds) + Double(took.components.attoseconds) / 1e18)
            #expect(apart <= 10, "round \(round), frame \(at): another picture after 8 s, \(apart) apart, the player at \(playback.player.currentTime().seconds * 24); \(playback.player.currentItem.map(playback.display.diagnostics) ?? "no item")")
            // Long enough for anything left over to land on it, and for
            // the frames around to be read.
            await Self.pause(isQuick ? 300 : 900)
            let later = playback.display.buffer.map { Self.difference(Self.small($0), picture) } ?? 256
            #expect(later <= 10, "round \(round), frame \(at): changed while at rest, \(later) apart")

            if isQuick { continue }
            let near = [-20, -7, 5, 30].map { at + $0 }.filter { (0..<count).contains($0) }.map { CMTimeMultiply(frame, multiplier: Int32($0)) }
            let held = near.compactMap { time in playback.scrubCache.frame(at: time).map { (time, Self.small($0)) } }
            for ((time, kept), fresh) in zip(held, try await expected(project, at: held.map(\.0))) {
                keptChecked += 1
                let apart = Self.difference(kept, fresh)
                #expect(apart <= 24, "round \(round), at frame \(at): the frame kept at \(time.seconds) s is another, \(apart) apart")
            }
        }
        Self.say(String(format: "scrubbing: %d moves, %d edits, %d kept frames checked; the slowest rest took %.2f s more to show its picture; %d new items prerolled without theirs", moves, edits, keptChecked, slowest, playback.latePictures))
        #expect(keptChecked > 0, "No kept frame was checked")
    }

    // MARK: Exports

    /// Exports stopped anywhere, from their first copy to their last frame,
    /// and started again to the same place. Stopped, one says so and leaves
    /// the file that was there and nothing else; the last, let run, is whole.
    @Test func stoppingAndRestartingExports() async throws {
        let sandbox = try await RenderSandbox()
        defer { sandbox.cleanUp() }
        var (project, _, _) = try sandbox.stackedProject()
        let t = project.rootTimelineID
        project.timelines[0].frameSize = CGSize(width: 1920, height: 1080)
        let song = try SnapshotSupport.clickSong(named: "cancel-stress-song", seconds: 3)
        project.addMedia(song)
        project.putOnMusicLayer([song.id])
        let folder = sandbox.root.appending(path: "Exports", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let renderer = RenderScheduler()
        renderer.packageURL = sandbox.packageURL
        defer { renderer.packageURL = nil }
        let export = ExportWindow()
        export.packageURL = sandbox.packageURL
        var announced = 0
        export.announceEnd = { _ in announced += 1 }
        let formats: [(ExportFormat, String)] = [(.proRes422, "422.mov"), (.proRes4444, "4444.mov"), (.wavMix, "Mix.wav")]
        let before = Data("what was there before".utf8)
        for (_, name) in formats { try before.write(to: folder.appending(path: name)) }
        func job(_ index: Int) -> ExportWindow.Job {
            ExportWindow.Job(
                project: project, timelineID: t, timelineName: "Main", format: formats[index].0,
                loudness: .asMixed, audioTracks: .mix, destination: folder.appending(path: formats[index].1)
            )
        }
        let temporary = FileManager.default.temporaryDirectory
        func scratch() -> Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: temporary.path)) ?? []) }
        let scratchBefore = scratch()

        var random = SeededGenerator(state: Self.seed)
        var finished: Set<String> = []
        var stopped = 0, done = 0
        for round in 0..<Self.rounds {
            let index = Int.random(in: 0..<formats.count, using: &random)
            let first = job(index), second = job((index + 1) % formats.count)
            let contents = { (name: String) in try? Data(contentsOf: folder.appending(path: name)) }
            let held = formats.map { contents($0.1) }
            export.add(first, clearingOutcomes: true, renderer: renderer)
            let queued = Int.random(in: 0..<3, using: &random) == 0
            if queued { export.add(second, clearingOutcomes: false, renderer: renderer) }
            await Self.pause(Int.random(in: 0...(round.isMultiple(of: 4) ? 60 : 900), using: &random))
            if queued, Bool.random(using: &random) {
                // Only the one under way: the next starts as it winds down.
                _ = export.stop(first.id)
                await Self.pause(Int.random(in: 0...300, using: &random))
            }
            export.cancel()
            // Again, as an impatient person does.
            if Bool.random(using: &random) { export.cancel() }
            try await waitUntil("the export to stop, round \(round)") { !export.isRunning }
            #expect(!renderer.isExporting)
            for ended in export.outcomes {
                switch ended.outcome {
                case .finished(let url, _):
                    done += 1
                    finished.insert(url.lastPathComponent)
                case .stopped(let url):
                    stopped += 1
                    let name = url.lastPathComponent
                    let at = try #require(formats.firstIndex { $0.1 == name })
                    #expect(contents(name) == held[at], "round \(round): stopping changed \(name)")
                case .failed(let why): Issue.record("round \(round): stopped, but said it failed: \(why)")
                }
            }
            let there = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
            #expect(there == Set(formats.map(\.1)), "round \(round): \(there)")
        }
        Self.say("exports: \(stopped) stopped partway, \(done) finished first")
        #expect(stopped > 0)

        for index in formats.indices { export.add(job(index), clearingOutcomes: index == 0, renderer: renderer) }
        try await waitUntil("the last exports") { !export.isRunning }
        for ended in export.outcomes {
            guard case .finished(let url, _) = ended.outcome else {
                Issue.record("The last export: \(ended.outcome)")
                continue
            }
            let length = try await AVURLAsset(url: url).load(.duration)
            #expect(abs(length.seconds - 3) < 0.05, "\(url.lastPathComponent): \(length.seconds) s")
        }
        #expect(announced > 0)
        let left = scratch().subtracting(scratchBefore)
        Self.say("left in the temporary folder: \(left.sorted())")
        #expect(!left.contains { $0.hasPrefix("export-") })
    }
}
