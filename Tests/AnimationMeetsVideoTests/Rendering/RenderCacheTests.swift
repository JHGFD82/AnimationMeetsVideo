import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// A scratch folder with two small gray movies and a package to cache into.
struct RenderSandbox {
    let root: URL
    let dark: URL
    let light: URL
    let packageURL: URL

    init() async throws {
        root = FileManager.default.temporaryDirectory.appending(path: "amv-render-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        dark = root.appending(path: "dark.mov")
        light = root.appending(path: "light.mov")
        try await writeMovie(to: dark, segments: [(luma: 40, frames: 72)])
        try await writeMovie(to: light, segments: [(luma: 220, frames: 72)])
        packageURL = root.appending(path: "Test.amv", directoryHint: .isDirectory)
        try ProjectStore.preparePackage(at: packageURL)
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: root)
    }

    private func media(_ url: URL) -> MediaClip {
        MediaClip(name: url.lastPathComponent, kind: .video, url: url, duration: CMTime(value: 72, timescale: 24),
                  frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
    }

    /// The light movie at half opacity over the dark one, in a frame the
    /// size of the movies so renders stay small.
    func stackedProject() throws -> (project: EditingProject, top: (layerID: UUID, clipID: UUID), bottom: (layerID: UUID, clipID: UUID)) {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.timelines[0].frameSize = CGSize(width: 128, height: 72)
        let placedBottom = project.importClip(media(dark), intoTimeline: t)
        let placedTop = project.importClip(media(light), intoTimeline: t)
        let bottom = try #require(placedBottom)
        let top = try #require(placedTop)
        project.setOpacity(50, ofClip: top.clipID, in: t)
        return (project, top, bottom)
    }

    /// The dark movie with a Matte taking `input`; the light movie is in
    /// the browser, and a timeline "Card" holds it, for inputs to name.
    func mattedProject() throws -> (project: EditingProject, clipID: UUID, matteID: UUID, light: UUID, dark: UUID, card: UUID) {
        var project = try singleClipProject()
        let t = project.rootTimelineID
        let clip = try #require(project.timeline(id: t)?.layers.first?.clips.first)
        guard case .media(let dark) = clip.source else { throw CancellationError() }
        let light = media(self.light)
        project.clips.append(light)
        let card = project.addTimeline(name: "Card", frameSize: CGSize(width: 128, height: 72), frameRate: 24, colorSpace: .rec709)
        _ = project.addPieces([MediaPiece(assetID: light.id, start: .zero, end: CMTime(value: 72, timescale: 24))], intoTimeline: card, at: .zero)
        var matte = Effect(kind: .matte)
        matte.input = EffectInput(source: .asset(light.id))
        project.editClip(clip.id, in: t) { $0.effects = [matte] }
        return (project, clip.id, matte.id, light.id, dark, card)
    }

    func singleClipProject() throws -> EditingProject {
        var project = EditingProject.empty
        project.timelines[0].frameSize = CGSize(width: 128, height: 72)
        let placed = project.importClip(media(dark), intoTimeline: project.rootTimelineID)
        _ = try #require(placed)
        return project
    }
}

/// The green level at the center of the frame at `time`.
private func centerGray(of composed: ComposedTimeline, at time: CMTime) async throws -> Int {
    try await centerGray(of: composed.composition, videoComposition: composed.videoComposition, at: time)
}

private func centerGray(of asset: AVAsset, videoComposition: AVVideoComposition? = nil, at time: CMTime) async throws -> Int {
    let generator = AVAssetImageGenerator(asset: asset)
    generator.videoComposition = videoComposition
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let image = try await generator.image(at: time).image
    var pixel = [UInt8](repeating: 0, count: 4)
    let context = try #require(CGContext(
        data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.draw(image, in: CGRect(x: -image.width / 2, y: -image.height / 2, width: image.width, height: image.height))
    return Int(pixel[1])
}

@Suite struct RenderPlanTests {
    @Test func aSingleUntouchedClipNeedsNoRender() async throws {
        let sandbox = try await RenderSandbox()
        defer { sandbox.cleanUp() }
        let project = try sandbox.singleClipProject()

        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)

        #expect(!composed.segments.isEmpty)
        #expect(composed.segments.allSatisfy { !$0.needsRender })
    }

    @Test func stackedLayersNeedRenderingInShortPiecesNamingTheirClips() async throws {
        let sandbox = try await RenderSandbox()
        defer { sandbox.cleanUp() }
        let (project, top, bottom) = try sandbox.stackedProject()

        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        let rendered = composed.segments.filter(\.needsRender)

        // Three seconds at 24 fps is 72 frames, under one piece.
        #expect(rendered.count == 1)
        #expect(rendered.first?.clipIDs == [top.clipID, bottom.clipID])
        #expect(rendered.first?.key.count == 32)
        let frames = try #require(rendered.first).range.duration.seconds * 24
        #expect(frames <= Double(RenderSegment.maxFrames))
    }

    @Test func movingEverythingKeepsTheKeyAndChangingTheLookDoesNot() async throws {
        let sandbox = try await RenderSandbox()
        defer { sandbox.cleanUp() }
        var (project, top, bottom) = try sandbox.stackedProject()
        let t = project.rootTimelineID
        func key(_ project: EditingProject) async throws -> String? {
            try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t).segments.first(where: \.needsRender)?.key
        }
        let original = try await key(project)

        let later = CMTime(value: 48, timescale: 24)
        project.moveClip(bottom.clipID, in: t, layer: bottom.layerID, to: later)
        project.moveClip(top.clipID, in: t, layer: top.layerID, to: later)
        #expect(try await key(project) == original)

        project.setOpacity(60, ofClip: top.clipID, in: t)
        #expect(try await key(project) != original)
    }

    /// A render shows the picture an effect takes as well as the clip's,
    /// so a stretch's key follows the input: which file, which of its
    /// times, and what a nested timeline taken whole has in it. Without
    /// that, a changed input played, and exported as ProRes 422, the old
    /// render.
    @Test func theKeyFollowsWhatAnEffectsInputShows() async throws {
        let sandbox = try await RenderSandbox()
        defer { sandbox.cleanUp() }
        var (project, clipID, matteID, _, dark, card) = try sandbox.mattedProject()
        let t = project.rootTimelineID
        func key() async throws -> String? {
            try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t).segments.first(where: \.needsRender)?.key
        }
        func input(_ change: (inout EffectInput) -> Void) {
            project.editEffect(matteID, ofClip: clipID, in: t) { effect in
                guard var input = effect.input else { return }
                change(&input)
                effect.input = input
            }
        }
        let light = try #require(try await key())

        input { $0.offset = CMTime(value: 1, timescale: 1) }
        let later = try #require(try await key())
        #expect(later != light)

        input { $0.offset = .zero; $0.source = .asset(dark) }
        let other = try await key()
        #expect(other != light && other != later)

        input { $0.source = .timeline(card) }
        let nested = try #require(try await key())
        let cardClip = try #require(project.timeline(id: card)?.layers.first?.clips.first)
        project.setOpacity(40, ofClip: cardClip.id, in: card)
        #expect(try await key() != nested)
    }

    /// Frames between keyframes that hold one value are keyed from the
    /// frame resolved before them rather than resolved again; the keys must
    /// still be the ones resolving every frame gives, including around a
    /// change that falls between two frames and a hold that jumps.
    @Test func keysSkippingStillFramesMatchResolvingEveryFrame() async throws {
        let sandbox = try await RenderSandbox()
        defer { sandbox.cleanUp() }
        var (project, top, _) = try sandbox.stackedProject()
        let t = project.rootTimelineID
        func at(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 24000) }
        var jump = Keyframe(time: at(2.1), value: ComponentValue(values: [50]))
        jump.hold = true
        let opacity = AnimatedValue(ComponentValue(values: [100]), keyframes: [
            Keyframe(time: at(0), value: ComponentValue(values: [0])),
            Keyframe(time: at(0.5), value: ComponentValue(values: [100]), easeIn: .init(influence: 0.6, speed: 2)),
            Keyframe(time: at(1.01), value: ComponentValue(values: [100])),
            // Between the frames at 1 s and 1 1/24 s.
            Keyframe(time: at(1.02), value: ComponentValue(values: [70])),
            Keyframe(time: at(2.0), value: ComponentValue(values: [70])),
            jump,
            Keyframe(time: at(2.4), value: ComponentValue(values: [20])),
            Keyframe(time: at(2.9), value: ComponentValue(values: [20])),
        ])
        var effect = Effect(kind: .transform, controls: [EffectControl(kind: .opacity)])
        effect.controls[0].number = opacity
        project.editClip(top.clipID, in: t) { $0.effects = [effect] }

        let skipping = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t)
        let everyFrame = try await CompositionExporter.$keysSkipStillFrames.withValue(false) {
            try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t)
        }
        let keys = skipping.segments.filter(\.needsRender).map(\.key)
        #expect(!keys.isEmpty)
        #expect(keys == everyFrame.segments.filter(\.needsRender).map(\.key))
    }
}

@Suite struct RenderCacheTests {
    @Test func aRenderedSegmentPlaysFromTheCacheAndLooksTheSame() async throws {
        let sandbox = try await RenderSandbox()
        defer { sandbox.cleanUp() }
        let (project, _, _) = try sandbox.stackedProject()
        let t = project.rootTimelineID
        let cache = RenderCache(packageURL: sandbox.packageURL)

        let exported = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t)
        let firstRendered = exported.segments.first(where: \.needsRender)
        let segment = try #require(firstRendered)
        try await SegmentRenderer.render(segment, from: exported, into: cache)
        #expect(cache.file(for: segment.key) != nil)

        let live = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t, forPreview: true)
        let cached = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t, forPreview: true, cache: cache)
        #expect(live.cachedKeys.isEmpty)
        #expect(cached.cachedKeys == [segment.key])

        let time = CMTime(value: 30, timescale: 24)
        let expected = try await centerGray(of: live, at: time)
        let drawn = try await centerGray(of: cached, at: time)
        #expect(expected > 100 && expected < 160)
        #expect(abs(drawn - expected) < 8)

        // The item can instead draw the stretch from its clips, without
        // being built again, as a drag during playback needs.
        #expect(live.unrenderedVideoComposition == nil)
        var unrendered = cached
        let composition = try #require(cached.unrenderedVideoComposition)
        unrendered.videoComposition = composition
        let fromClips = try await centerGray(of: unrendered, at: time)
        #expect(abs(fromClips - expected) < 8)
    }

    /// The viewer keeps decoding, under a render, the footage the stretch
    /// drawn live after it draws, so that stretch doesn't start from cold;
    /// export doesn't, since it never waits on a frame being late.
    @Test func aRenderKeepsTheFootageAfterItDecoding() async throws {
        let sandbox = try await RenderSandbox()
        defer { sandbox.cleanUp() }
        var (project, top, _) = try sandbox.stackedProject()
        let t = project.rootTimelineID
        // The top clip ends halfway, so the dark one plays on alone.
        project.editClip(top.clipID, in: t) { $0.trimEnd = CMTime(value: 36, timescale: 24) }
        let cache = RenderCache(packageURL: sandbox.packageURL)
        let exported = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t)
        let needed = exported.segments.filter(\.needsRender)
        #expect(!needed.isEmpty)
        for segment in needed {
            try await SegmentRenderer.render(segment, from: exported, into: cache)
        }

        func instructions(_ composed: ComposedTimeline) throws -> [LayeredInstruction] {
            try #require(composed.videoComposition).instructions.compactMap { $0 as? LayeredInstruction }
        }
        let viewer = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t, forPreview: true, cache: cache)
        #expect(viewer.cachedKeys == Set(needed.map(\.key)))
        let drawn = try instructions(viewer)
        let live = try #require(drawn.last)
        let liveTracks = Set(live.clips.flatMap(\.allTrackIDs))
        #expect(liveTracks.count == 1)
        let rendered = drawn.filter { !$0.decodedOnly.isEmpty }
        #expect(rendered.count == needed.count)
        for instruction in rendered {
            #expect(Set(instruction.decodedOnly) == liveTracks)
            let asked = Set((instruction.requiredSourceTrackIDs ?? []).compactMap { ($0 as? NSNumber)?.int32Value })
            #expect(asked.isSuperset(of: liveTracks))
            // Only the render is drawn.
            #expect(instruction.clips.count == 1)
        }

        let export = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t, cache: cache)
        #expect(try instructions(export).allSatisfy { $0.decodedOnly.isEmpty })
    }

    @Test func aRenderOfAStretchEndingBetweenFramesIsStillUsed() async throws {
        // At 29.97 fps the clips' three seconds end between two frames, so
        // the render holds whole frames that don't add up to the stretch.
        let sandbox = try await RenderSandbox()
        defer { sandbox.cleanUp() }
        var (project, _, _) = try sandbox.stackedProject()
        project.timelines[0].frameRate = 29.97
        let t = project.rootTimelineID
        let cache = RenderCache(packageURL: sandbox.packageURL)

        let exported = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t)
        let needed = exported.segments.filter(\.needsRender)
        #expect(!needed.isEmpty)
        for segment in needed {
            try await SegmentRenderer.render(segment, from: exported, into: cache)
        }

        let cached = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t, forPreview: true, cache: cache)
        #expect(cached.cachedKeys == Set(needed.map(\.key)))
    }

    @Test func a422ExportReusesRendersAndA4444ExportDoesNot() async throws {
        let sandbox = try await RenderSandbox()
        defer { sandbox.cleanUp() }
        let (project, _, _) = try sandbox.stackedProject()
        let t = project.rootTimelineID
        let cache = RenderCache(packageURL: sandbox.packageURL)
        let exported = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t)
        let firstRendered = exported.segments.first(where: \.needsRender)
        try await SegmentRenderer.render(try #require(firstRendered), from: exported, into: cache)

        let fast = sandbox.root.appending(path: "fast.mov")
        let full = sandbox.root.appending(path: "full.mov")
        let reused = try await CompositionExporter.export(project: project, timelineID: t, preset: .proRes422, to: fast, cache: cache)
        let notReused = try await CompositionExporter.export(project: project, timelineID: t, preset: .proRes4444, to: full, cache: cache)

        #expect(reused == 1)
        #expect(notReused == 0)
        let live = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t)
        let time = CMTime(value: 30, timescale: 24)
        let expected = try await centerGray(of: live, at: time)
        let fromRender = try await centerGray(of: AVURLAsset(url: fast), at: time)
        #expect(abs(fromRender - expected) < 8)
    }

    @Test func evictionDropsTheLeastRecentlyUsedFirstAndSparesKeptKeys() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-evict-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let cache = RenderCache(packageURL: root)
        for (index, key) in ["old", "kept", "new"].enumerated() {
            let partial = try cache.partialURL(for: key)
            try Data(count: 100).write(to: partial)
            try cache.finish(key)
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSinceNow: Double(index - 10) * 60)], ofItemAtPath: cache.url(for: key).path
            )
        }
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: cache.url(for: "kept").path)

        cache.evict(toFit: 150, keeping: ["kept"])

        #expect(cache.file(for: "old") == nil)
        #expect(cache.file(for: "kept") != nil)
        #expect(cache.file(for: "new") == nil)
    }

    @Test func pruningDeletesRendersNotKeptAndLeavesPartials() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-prune-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let cache = RenderCache(packageURL: root)
        for key in ["used", "unused"] {
            try Data(count: 10).write(to: try cache.partialURL(for: key))
            try cache.finish(key)
        }
        let writing = try cache.partialURL(for: "writing")
        try Data(count: 10).write(to: writing)

        cache.prune(keeping: ["used"])

        #expect(cache.file(for: "used") != nil)
        #expect(cache.file(for: "unused") == nil)
        #expect(FileManager.default.fileExists(atPath: writing.path))
    }

    @Test func leftoverPartialsAreRemoved() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-partial-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let cache = RenderCache(packageURL: root)
        try Data(count: 10).write(to: try cache.partialURL(for: "abandoned"))

        cache.removePartials()

        let partial = try cache.partialURL(for: "abandoned")
        #expect(!FileManager.default.fileExists(atPath: partial.path))
    }
}

@MainActor
@Suite struct RenderSchedulerTests {
    @Test func rendersWhatThePlanNeedsOnceIdleAndNotWhilePlaying() async throws {
        let sandbox = try await RenderSandbox()
        defer { sandbox.cleanUp() }
        let (project, top, _) = try sandbox.stackedProject()
        let t = project.rootTimelineID
        let scheduler = RenderScheduler()
        scheduler.idleSeconds = 0.2
        scheduler.packageURL = sandbox.packageURL
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t, forPreview: true)

        // Asked for before the plan arrives, as a clip block may be.
        let cell = scheduler.progressCell(forClip: top.clipID)
        #expect(cell.value == nil)

        scheduler.setPlaying(true)
        scheduler.update(project: project, timelineID: t, segments: composed.segments)
        #expect(scheduler.progress(forClip: top.clipID) == 0)
        #expect(cell.value == 0)
        try await Task.sleep(for: .milliseconds(600)) // real time: checks that nothing starts over three times the scheduler's wall-clock quiet
        #expect(scheduler.finishedCount == 0)

        scheduler.setPlaying(false)
        try await waitUntil("a render to finish", every: .milliseconds(25)) { scheduler.finishedCount != 0 }
        #expect(scheduler.finishedCount == 1)
        #expect(scheduler.pending.isEmpty)
        #expect(scheduler.progress(forClip: top.clipID) == nil)
        #expect(cell.value == nil)
        #expect(scheduler.progressCell(forClip: top.clipID) === cell)
        let key = try #require(composed.segments.first(where: \.needsRender)?.key)
        #expect(scheduler.cache?.file(for: key) != nil)
    }

    /// The folder is looked at in the background (F242); no render starts
    /// before it has been, or one already there was made again.
    @Test func aRenderAlreadyThereIsFoundAndNotMadeAgain() async throws {
        let sandbox = try await RenderSandbox()
        defer { sandbox.cleanUp() }
        let (project, top, _) = try sandbox.stackedProject()
        let t = project.rootTimelineID
        let scheduler = RenderScheduler()
        scheduler.idleSeconds = 0
        scheduler.packageURL = sandbox.packageURL
        let started = Counter()
        scheduler.render = { _, _, _, _ in started.add() }
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t, forPreview: true)
        let key = try #require(composed.segments.first(where: \.needsRender)?.key)
        let cache = try #require(scheduler.cache)
        try Data(count: 10).write(to: try cache.partialURL(for: key))
        try cache.finish(key)
        #expect(cache.finishedKeys() == [key])
        #expect(cache.finishedBytes() == 10)

        scheduler.update(project: project, timelineID: t, segments: composed.segments)
        try await waitUntil("the render to be found") { scheduler.rendered == [key] }
        #expect(scheduler.pending.isEmpty)
        #expect(scheduler.progress(forClip: top.clipID) == nil)
        #expect(started.value == 0)
    }

    /// A clip's block asks for its cell as it is drawn. It hears nothing of
    /// the plan by that, or the first one after a project opens redraws
    /// every block (F188); the cell itself is told, whenever it is made.
    @Test func askingForAClipsProgressDoesNotWatchThePlan() async throws {
        let sandbox = try await RenderSandbox()
        defer { sandbox.cleanUp() }
        let (project, top, bottom) = try sandbox.stackedProject()
        let t = project.rootTimelineID
        let scheduler = RenderScheduler()
        scheduler.setPlaying(true)
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t, forPreview: true)

        let heard = HeardChange()
        let early = withObservationTracking { scheduler.progressCell(forClip: top.clipID) } onChange: { heard.value = true }
        scheduler.update(project: project, timelineID: t, segments: composed.segments)
        #expect(!heard.value)
        #expect(early.value == 0)
        let late = scheduler.progressCell(forClip: bottom.clipID)
        #expect(late.value == scheduler.progress(forClip: bottom.clipID))
        #expect(late.value == 0)
    }

    private final class HeardChange: @unchecked Sendable { var value = false }

    /// With no more free than its reserve, nothing is rendered and the
    /// stretch shows as failed; the next build after there is room again
    /// renders it (F182).
    @Test func aDiskAlmostFullIsLeftItsReserve() async throws {
        let sandbox = try await RenderSandbox()
        defer { sandbox.cleanUp() }
        let (project, _, _) = try sandbox.stackedProject()
        let t = project.rootTimelineID
        let scheduler = RenderScheduler()
        scheduler.idleSeconds = 0.05
        scheduler.freeSpace = { _ in CacheSpace.reserve }
        scheduler.packageURL = sandbox.packageURL
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t, forPreview: true)
        scheduler.update(project: project, timelineID: t, segments: composed.segments)
        try await waitUntil("the shortage to be noticed") { scheduler.isShortOfSpace }
        let first = composed.segments.first { $0.needsRender }
        let segment = try #require(first)
        #expect(scheduler.state(of: segment) == .failed)
        #expect(scheduler.finishedCount == 0)

        scheduler.freeSpace = { _ in CacheSpace.reserve * 2 }
        scheduler.update(project: project, timelineID: t, segments: composed.segments)
        try await waitUntil("a render to finish", every: .milliseconds(25)) { scheduler.finishedCount != 0 }
        #expect(!scheduler.isShortOfSpace)
    }

    @Test func doesNotRenderWhileADragHoldsTheMouseHoweverLongItRests() async throws {
        let sandbox = try await RenderSandbox()
        defer { sandbox.cleanUp() }
        let (project, _, _) = try sandbox.stackedProject()
        let t = project.rootTimelineID
        let scheduler = RenderScheduler()
        scheduler.idleSeconds = 0.2
        scheduler.packageURL = sandbox.packageURL
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t, forPreview: true)

        scheduler.setInteracting(true)
        scheduler.update(project: project, timelineID: t, segments: composed.segments)
        // Three times the quiet it takes to start, with the pointer still.
        try await Task.sleep(for: .milliseconds(600)) // real time: checks that nothing starts over three times the scheduler's wall-clock quiet
        #expect(scheduler.finishedCount == 0)
        #expect(!scheduler.pending.isEmpty)

        // The quiet counts from the release.
        scheduler.setInteracting(false)
        try await waitUntil("a render to finish", every: .milliseconds(25)) { scheduler.finishedCount != 0 }
        #expect(scheduler.finishedCount == 1)
    }

    @Test func aRenderInProgressStopsWhenADragBegins() async throws {
        let sandbox = try await RenderSandbox()
        defer { sandbox.cleanUp() }
        let (project, _, _) = try sandbox.stackedProject()
        let t = project.rootTimelineID
        let scheduler = RenderScheduler()
        scheduler.idleSeconds = 0.05
        scheduler.packageURL = sandbox.packageURL
        // A render that runs until it is stopped: a real one can finish
        // before the drag begins when the machine is busy.
        scheduler.render = { _, _, _, _ in try await Task.sleep(for: .seconds(60)) } // real time: a stand-in render that runs until it is stopped
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t, forPreview: true)

        scheduler.update(project: project, timelineID: t, segments: composed.segments)
        try await waitUntil("a render to start") { scheduler.active != nil }

        scheduler.setInteracting(true)
        // Cancelled, not finished: the segment is still to do.
        try await waitUntil("the render to stop", every: .milliseconds(10)) { scheduler.active == nil }
        #expect(scheduler.active == nil)
        #expect(scheduler.finishedCount == 0)
        #expect(!scheduler.pending.isEmpty)
    }

    /// What a closing editor does (code-review-notes.md, F132): letting go
    /// of the package stops the render under way and starts no other.
    /// The worker held the scheduler while it ran, so without this every
    /// stretch pending was rendered after the window had gone.
    @Test func lettingGoOfThePackageStopsRendering() async throws {
        let sandbox = try await RenderSandbox()
        defer { sandbox.cleanUp() }
        let (project, _, _) = try sandbox.stackedProject()
        let t = project.rootTimelineID
        let scheduler = RenderScheduler()
        scheduler.idleSeconds = 0.05
        scheduler.packageURL = sandbox.packageURL
        let started = Counter()
        scheduler.render = { _, _, _, _ in
            started.add()
            try await Task.sleep(for: .seconds(60)) // real time: a stand-in render that runs until it is stopped
        }
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t, forPreview: true)
        scheduler.update(project: project, timelineID: t, segments: composed.segments)
        try await waitUntil("a render to start") { scheduler.active != nil }

        scheduler.packageURL = nil
        try await waitUntil("the render to stop", every: .milliseconds(10)) { scheduler.active == nil }
        try await Task.sleep(for: .milliseconds(300)) // real time: checks that nothing starts again over six times the scheduler's wall-clock quiet
        #expect(started.value == 1)
        #expect(scheduler.finishedCount == 0)
        #expect(scheduler.pending.isEmpty)
    }

    /// Renders are kept while the project, or the step one undo goes back
    /// to, uses them; the rest of the folder goes, once every timeline's
    /// renders are known.
    @Test func rendersTwoStepsBackAreDeletedAndTheLastStepsKept() async throws {
        let sandbox = try await RenderSandbox()
        defer { sandbox.cleanUp() }
        let (project, top, _) = try sandbox.stackedProject()
        let t = project.rootTimelineID
        let history = ProjectHistory(project: project)
        let scheduler = RenderScheduler()
        scheduler.idleSeconds = 60
        scheduler.history = history
        scheduler.packageURL = sandbox.packageURL
        let cache = try #require(scheduler.cache)
        func store(_ key: String) throws {
            try Data(count: 10).write(to: try cache.partialURL(for: key))
            try cache.finish(key)
        }
        func plan(_ key: String) -> [RenderSegment] {
            [RenderSegment(range: CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1)), key: key, needsRender: true, clipIDs: [])]
        }
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t, forPreview: true)
        let opened = try #require(composed.segments.first(where: \.needsRender)?.key)
        try store(opened)
        try store("nothing uses this")

        // Opening: once every timeline is planned, what none uses goes.
        scheduler.update(project: project, timelineID: t, segments: composed.segments)
        try await waitUntil("an unused render to be deleted") { cache.file(for: "nothing uses this") == nil }
        #expect(cache.file(for: opened) != nil)

        var edited = project
        var now = Date()
        func step(_ percent: Double) {
            edited.setOpacity(percent, ofClip: top.clipID, in: t)
            now += 5
            history.projectDidChange(edited, now: now)
        }
        step(50)
        try store("first edit")
        scheduler.update(project: edited, timelineID: t, segments: plan("first edit"))
        step(25)
        try store("second edit")
        scheduler.update(project: edited, timelineID: t, segments: plan("second edit"))
        try await waitUntil("the render two steps back to be deleted") { cache.file(for: opened) == nil }
        #expect(cache.file(for: "first edit") != nil)
        #expect(cache.file(for: "second edit") != nil)

        // A drag's plans aren't steps: the one before stays.
        history.beginGesture(quietly: true)
        try store("dragging")
        scheduler.update(project: edited, timelineID: t, segments: plan("dragging"))
        try store("stray")
        scheduler.update(project: edited, timelineID: t, segments: plan("dragging"))
        try await waitUntil("a stray render to be deleted") { cache.file(for: "stray") == nil }
        #expect(cache.file(for: "first edit") != nil)
        #expect(cache.file(for: "second edit") != nil)
        #expect(cache.file(for: "dragging") != nil)
    }

    /// Each timeline keeps its last two steps' renders, and the survey
    /// fills in only timelines no viewer has planned.
    @Test func aTimelineKeepsItsLastTwoStepsAndASurveyDoesntReplaceAPlan() {
        let use = RenderUse.of(package: URL(filePath: "/nonexistent/\(UUID().uuidString).amv"))
        let t = UUID()
        use.plan(["a"], timelineID: t, landed: true, step: 1)
        use.plan(["b"], timelineID: t, landed: true, step: 2)
        use.plan(["c"], timelineID: t, landed: true, step: 3)
        #expect(use.kept == ["b", "c"])
        // A survey arriving after a viewer's plan doesn't replace it.
        use.surveyed(["old"], timelineID: t)
        let other = UUID()
        use.surveyed(["other"], timelineID: other)
        #expect(use.kept == ["b", "c", "other"])
    }

    @Test func pendingRendersStartAtThePlayhead() {
        let scheduler = RenderScheduler()
        func segment(_ start: Int64, _ key: String) -> RenderSegment {
            RenderSegment(
                range: CMTimeRange(start: CMTime(value: start, timescale: 1), duration: CMTime(value: 1, timescale: 1)),
                key: key, needsRender: true, clipIDs: []
            )
        }
        scheduler.update(project: .empty, timelineID: UUID(), segments: [segment(0, "a"), segment(1, "b"), segment(2, "c"), segment(3, "d")])
        scheduler.playhead = CMTime(value: 2, timescale: 1)

        #expect(scheduler.pending.map(\.key) == ["c", "d", "a", "b"])
    }
}

extension EditingProject {
    /// Gives a clip a Transform effect holding only an Opacity of `percent`.
    mutating func setOpacity(_ percent: Double, ofClip clipID: UUID, in timelineID: UUID) {
        var effect = Effect(kind: .transform, controls: [EffectControl(kind: .opacity)])
        effect.controls[0].number = AnimatedValue(ComponentValue(values: [percent]))
        editClip(clipID, in: timelineID) { $0.effects = [effect] }
    }
}
