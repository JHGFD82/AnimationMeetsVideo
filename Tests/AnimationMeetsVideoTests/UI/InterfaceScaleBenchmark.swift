import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// Times the keyframe graph, the browser's filmstrips and waveforms as what
/// they show grows to a 24-minute episode's: milliseconds on the main
/// thread for each step, through the layout and drawing that follow it, and
/// of processor time on every thread, since waveforms on the timeline are
/// drawn off the main one. The timeline at that size is in
/// `UIResponsivenessBenchmark` (its `episode` scenarios). Prints a table; nothing is asserted. It opens key windows,
/// so it takes the focus.
///
///     swift build -c release -Xswiftc -enable-testing --build-tests
///     INTERFACE_SCALE=all swift test -c release -Xswiftc -enable-testing \
///         --skip-build --filter InterfaceScaleBenchmark
///
/// `INTERFACE_SCALE` is `all`, `graph`, `browser` or `waveform`, or the start of a
/// row's name (`graph-34560`). `INTERFACE_SCALE_SECONDS` keeps each row
/// going that long, to attach `sample`.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["INTERFACE_SCALE"] != nil), .eventsOneAtATime)
struct InterfaceScaleBenchmark {
    private static let wanted = ProcessInfo.processInfo.environment["INTERFACE_SCALE"] ?? "all"
    private static let seconds = Double(ProcessInfo.processInfo.environment["INTERFACE_SCALE_SECONDS"] ?? "") ?? 0

    private static func runs(_ name: String) -> Bool { wanted == "all" || name.hasPrefix(wanted) }

    @Test func run() async throws {
        print("InterfaceScaleBenchmark (ms per step, main thread)")
        print("row                                      steps  median    p90     max   cpu/step")
        // A short move; a shot tracked frame by frame; an episode's worth
        // of keys from its sound.
        for count in [100, 2_000, 34_560] where Self.wanted == "all" || "graph-\(count)".hasPrefix(Self.wanted) || Self.wanted.hasPrefix("graph-\(count)") {
            try await graph(count)
        }
        for interval in [ThumbnailInterval.all, .oneSecond] {
            for cuts in [0, 600] {
                let name = "browser-\(interval == .all ? "grid" : "seconds")-\(cuts)"
                if name.hasPrefix(Self.wanted) || Self.wanted.hasPrefix(name) || Self.wanted == "all" {
                    try await browser(name, interval: interval, uses: cuts)
                }
            }
        }
        func wants(_ name: String) -> Bool { name.hasPrefix(Self.wanted) || Self.wanted.hasPrefix(name) || Self.wanted == "all" }
        for clips in [1, 600] {
            for channels in [false, true] {
                let name = "waveform-lane-\(clips)\(channels ? "-channels" : "")"
                if wants(name) { try await linkedAudio(name, clips: clips, channels: channels) }
            }
        }
        // An AMV's songs, one picture each; and an episode's sound by the second.
        if wants("waveform-songs") { try await songs("waveform-songs", interval: .all, count: 200, seconds: 240) }
        if wants("waveform-seconds") { try await songs("waveform-seconds", interval: .oneSecond, count: 1, seconds: 1440) }
        if wants("waveform-episodes") { try await songs("waveform-episodes", interval: .all, count: 200, seconds: 1440) }
    }

    // MARK: Waveforms

    /// A 24-minute stereo sound under `clips` video clips, in the lane of a
    /// layer's linked audio, scrolled along and zoomed. The sound is put in
    /// the cache as read: reading it is `EpisodeBenchmark`'s.
    private func linkedAudio(_ name: String, clips count: Int, channels: Bool) async throws {
        let seconds = 1440.0
        let media = Self.soundMedia(kind: .video, seconds: seconds)
        var project = EditingProject.empty
        project.addMedia(media)
        let frames = Int64(seconds) * 24, length = frames / Int64(count)
        let layer = TimelineLayer(clips: (0..<Int64(count)).map { index in
            TimelineClip(
                source: .media(media.id), startOffset: CMTime(value: index * length, timescale: 24),
                trimStart: CMTime(value: index * length, timescale: 24), trimEnd: CMTime(value: (index + 1) * length, timescale: 24)
            )
        })
        let model = LaneModel()
        let harness = EventHarness(
            LaneHost(model: model, layer: layer, project: project, seconds: seconds, channels: channels),
            size: CGSize(width: LaneHost.width, height: 130)
        )
        try await harness.settle(500)
        // Near the whole sound, then a few seconds across, as a cut is made.
        for (part, scale) in [("far", 1.0), ("near", 100.0)] {
            model.scale = scale
            try await harness.settle(300)
            await steps("\(name)-\(part)-zoom", in: harness) { step in
                model.scale = scale * (step.isMultiple(of: 2) ? 1 : 1.05)
            }
            model.scale = scale * 2
            await steps("\(name)-\(part)-scroll", in: harness) { step in
                model.scroll = CGFloat(step % 60) * 12
            }
            model.scroll = 0
        }
    }

    /// `count` songs in the browser, each `seconds` long, whose waveforms
    /// are drawn on the main thread.
    private func songs(_ name: String, interval: ThumbnailInterval, count: Int, seconds: Double) async throws {
        var project = EditingProject.empty
        for _ in 0..<count { project.addMedia(Self.soundMedia(kind: .audio, seconds: seconds)) }
        project.stampEdit(since: nil)
        let defaults = try #require(UserDefaults(suiteName: "amv-interface-scale"))
        defaults.set(interval.rawValue, forKey: Preferences.thumbnailInterval)
        defaults.set(ThumbnailSize.small.rawValue, forKey: Preferences.thumbnailSize)
        let harness = EventHarness(
            BrowserHost(model: BrowserModel(project), analysis: AssetAnalysis()).defaultAppStorage(defaults), size: CGSize(width: 420, height: 800)
        )
        try await harness.settle(500)
        let (scroller, reach) = try Self.list(in: harness)
        print("InterfaceScaleBenchmark: \(name) is \(Int(reach)) points of scrolling")
        await steps("\(name)-scroll", in: harness) { step in Self.scroll(scroller, to: (CGFloat(step) * 120).truncatingRemainder(dividingBy: reach)) }
    }

    /// Media whose file isn't there, with its waveform in the cache.
    private static func soundMedia(kind: MediaKind, seconds: Double) -> MediaClip {
        let url = URL(filePath: "/nonexistent/amv-waveform-\(UUID().uuidString).mov")
        let windows = Int(seconds * Waveform.peaksPerSecond)
        let channels = [0.013, 0.017].map { pace in (0..<windows).map { Float(abs(sin(Double($0) * pace))) } }
        WaveformCache.shared.store(Waveform(channels: channels), for: url, readIn: WaveformCache.shared.generation)
        return MediaClip(
            name: "Sound", kind: kind, url: url, duration: CMTime(value: Int64(seconds) * 24, timescale: 24),
            frameRate: 24, colorSpace: .rec709, codecName: "Test", hasAudio: true
        )
    }

    @MainActor @Observable
    final class LaneModel {
        /// Times the whole sound's fit to the window.
        var scale = 1.0
        var scroll: CGFloat = 0
    }

    private struct LaneHost: View {
        static let width: CGFloat = 1400
        let model: LaneModel
        let layer: TimelineLayer
        let project: EditingProject
        let seconds: Double
        let channels: Bool
        var body: some View {
            let pixelsPerSecond = Self.width / CGFloat(seconds) * CGFloat(model.scale)
            LinkedAudioLane(
                layer: layer, project: project, pixelsPerSecond: pixelsPerSecond, width: CGFloat(seconds) * pixelsPerSecond,
                height: 120, showsChannels: channels, visibleX: model.scroll...(model.scroll + Self.width),
                onSelectClip: { _ in }, onDetachAudio: { _ in }
            )
            .offset(x: -model.scroll)
            .frame(width: Self.width, height: 130, alignment: .topLeading)
            .clipped()
        }
    }

    // MARK: The graph

    private func graph(_ count: Int) async throws {
        let name = "graph-\(count)"
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let length = CMTime(value: Int64(count), timescale: 24)
        let added = project.addShapeLayer(.rectangle, to: t, duration: length)
        let shape = try #require(added)
        let transform = project.addEffect(.transform, toClip: shape.clipID, in: t)
        let effectID = try #require(transform)
        let clip = try #require(project.clipAndLayer(shape.clipID, in: t)?.clip)
        let control = try #require(clip.effects.first { $0.id == effectID }?.controls.first { $0.kind == .position })
        project.editEffect(effectID, ofClip: shape.clipID, in: t) { effect in
            guard let index = effect.controls.firstIndex(where: { $0.id == control.id }) else { return }
            effect.controls[index].number = AnimatedValue(ComponentValue(values: [0, 0]), keyframes: (0..<count).map { frame in
                let x = Double(frame)
                return Keyframe(
                    time: CMTime(value: Int64(frame), timescale: 24),
                    value: ComponentValue(values: [300 * sin(x / 37) + 20 * sin(x * 1.7), 200 * cos(x / 53) + 15 * sin(x * 2.3)])
                )
            })
        }
        project.stampEdit(since: nil)
        let key = ParameterKey(timelineID: t, parameter: .control(.position, clipID: shape.clipID, effectID: effectID, controlID: control.id))
        let hud = KeyframeGraphHUDs()
        hud.update(project: project)
        let input = GraphInput()
        var harness: EventHarness?
        time("\(name)-open", steps: 1, in: { harness }) { _ in
            harness = EventHarness(KeyframeGraphView(hud: hud, key: key, input: input), size: CGSize(width: 900, height: 420))
        }
        try await harness?.settle(500)
        // All the keyframes in view, scrolled up and down.
        await steps("\(name)-scroll-values", in: harness) { step in
            input.scroll = GraphInput.Scroll(dx: 0, dy: step.isMultiple(of: 2) ? 8 : -8)
        }
        await steps("\(name)-playhead", in: harness) { step in
            hud.playhead = CMTime(value: Int64(step % count), timescale: 24)
        }
        // One keyframe moved, as a step of a drag elsewhere on it would.
        var edited = project
        await steps("\(name)-edit", in: harness) { step in
            let before = edited
            edited.editEffect(effectID, ofClip: shape.clipID, in: t) { effect in
                guard let index = effect.controls.firstIndex(where: { $0.id == control.id }) else { return }
                effect.controls[index].number.set(ComponentValue(values: [Double(step % 50), 0]), at: CMTime(value: Int64(count / 2), timescale: 24))
            }
            edited.stampEdit(since: before)
            hud.update(project: edited)
        }
        _ = harness
    }

    // MARK: The browser

    /// A 24-minute video whose file holds no pictures, so rows are laid out
    /// and drawn without the cost of reading any, used by `uses` clips.
    private func browser(_ name: String, interval: ThumbnailInterval, uses: Int) async throws {
        let frames = 34_560
        let file = FileManager.default.temporaryDirectory.appending(path: "amv-scale-\(UUID().uuidString).mov")
        try Data("not a movie".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let video = MediaClip(
            name: "Episode.mov", kind: .video, url: file,
            duration: CMTime(value: Int64(frames), timescale: 24), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        var project = EditingProject.empty
        project.addMedia(video)
        if uses > 0 {
            let stretch = Int64(frames / uses)
            _ = project.addPieces((0..<Int64(uses)).map { index in
                MediaPiece(assetID: video.id, start: CMTime(value: index * stretch, timescale: 24), end: CMTime(value: index * stretch + stretch / 2, timescale: 24))
            }, intoTimeline: project.rootTimelineID)
        }
        project.stampEdit(since: nil)
        let defaults = try #require(UserDefaults(suiteName: "amv-interface-scale"))
        defaults.set(interval.rawValue, forKey: Preferences.thumbnailInterval)
        defaults.set(ThumbnailSize.small.rawValue, forKey: Preferences.thumbnailSize)
        let analysis = AssetAnalysis()
        if interval == .all {
            // A cut every second or so: 1,440 scenes, as a fast edit has.
            var scores = [UInt8](repeating: 2, count: frames)
            for frame in stride(from: 24, to: frames, by: 24) { scores[frame] = 200 }
            analysis.reset(
                tracks: [video.id: ChangeScoreTrack(timescale: 24, times: (0..<frames).map(Int64.init), scores: scores)],
                // Scores are kept only with the file they were read from.
                sources: AnalysisSources(scores: [video.id: try #require(FileStamp(url: file))])
            )
        }
        let model = BrowserModel(project)
        var harness: EventHarness?
        time("\(name)-open", steps: 1, in: { harness }) { _ in
            harness = EventHarness(BrowserHost(model: model, analysis: analysis).defaultAppStorage(defaults), size: CGSize(width: 420, height: 800))
        }
        try await harness?.settle(500)
        let (scroller, reach) = try Self.list(in: #require(harness))
        print("InterfaceScaleBenchmark: \(name) is \(Int(reach)) points of scrolling")
        await steps("\(name)-scroll", in: harness) { step in
            Self.scroll(scroller, to: (CGFloat(step) * 120).truncatingRemainder(dividingBy: reach))
        }
        // An edit that changes what the timelines use: a clip trimmed.
        if uses > 0 {
            await steps("\(name)-trim", in: harness) { step in
                let before = model.project
                var edited = before
                let t = edited.rootTimelineID
                if let clip = edited.timeline(id: t)?.layers.first(where: { !$0.clips.isEmpty })?.clips.first {
                    edited.editClip(clip.id, in: t) { $0.trimEnd = CMTime(value: 10 + Int64(step % 5), timescale: 24) }
                }
                edited.stampEdit(since: before)
                model.project = edited
            }
        }
        _ = harness
    }

    /// The browser's list, and how far it scrolls.
    private static func list(in harness: EventHarness) throws -> (NSScrollView, CGFloat) {
        func scrollViews(_ view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews) }
        let root = try #require(harness.window.contentView)
        let scroller = try #require(scrollViews(root).max { $0.frame.height < $1.frame.height })
        return (scroller, max(1, (scroller.documentView?.frame.height ?? 0) - scroller.contentSize.height))
    }

    private static func scroll(_ scroller: NSScrollView, to y: CGFloat) {
        scroller.contentView.scroll(to: CGPoint(x: 0, y: y))
        scroller.reflectScrolledClipView(scroller.contentView)
    }

    @MainActor @Observable
    final class BrowserModel {
        var project: EditingProject
        @ObservationIgnored let access = ProjectAccess()
        init(_ project: EditingProject) { self.project = project }
    }

    private struct BrowserHost: View {
        let model: BrowserModel
        let analysis: AssetAnalysis
        @State private var replacement = MediaReplacementController()
        var body: some View {
            let _ = model.access.value = model.project
            ClipsTab(
                access: model.access, activeTimelineID: model.project.rootTimelineID, selection: .constant(nil), analysis: analysis,
                replacement: replacement, packageURL: nil, revealing: .constant(nil), onImport: {}
            )
        }
    }

    // MARK: Measuring

    private func pass(_ harness: EventHarness?) {
        autoreleasepool {
            RunLoop.main.run(until: Date())
            harness?.window.contentView?.layoutSubtreeIfNeeded()
            harness?.window.contentView?.displayIfNeeded()
        }
    }

    /// With `INTERFACE_SCALE_PACE`, how many milliseconds apart steps start
    /// at least. Without it they follow at once, faster than a screen
    /// shows them, and a canvas may wait for its last drawings to finish.
    private static let pace = ProcessInfo.processInfo.environment["INTERFACE_SCALE_PACE"].flatMap(Double.init).map { Duration.milliseconds($0) }

    private func steps(_ name: String, in harness: EventHarness?, _ action: (Int) -> Void) async {
        guard Self.runs(name) || ["graph", "browser", "waveform"].contains(Self.wanted) else { return }
        var times: [Double] = []
        let deadline = Date().addingTimeInterval(Self.seconds)
        let began = Date()
        let processor = clock()
        repeat {
            for _ in 0..<60 {
                let start = ContinuousClock.now
                autoreleasepool { action(times.count + 1) }
                await Task.yield()
                pass(harness)
                times.append((ContinuousClock.now - start) / .milliseconds(1))
                if let pace = Self.pace {
                    let left = pace - (ContinuousClock.now - start)
                    if left > .zero { try? await Task.sleep(for: left) } // real time: a benchmark: steps as far apart as a screen's frames
                }
                if Date().timeIntervalSince(began) > max(20, Self.seconds) { break }
            }
        } while Date() < deadline
        // Let what is still drawing on other threads be counted.
        try? await Task.sleep(for: .milliseconds(50)) // real time: a benchmark: drawing left on other threads
        let spent = Double(clock() - processor) / Double(CLOCKS_PER_SEC) * 1000 / Double(max(times.count, 1))
        report(name, Array(times.dropFirst(3)), processor: spent)
    }

    private func time(_ name: String, steps: Int, in harness: () -> EventHarness?, _ action: (Int) -> Void) {
        let start = ContinuousClock.now
        action(0)
        pass(harness())
        report(name, [(ContinuousClock.now - start) / .milliseconds(1)])
    }

    private func report(_ name: String, _ times: [Double], processor: Double? = nil) {
        let sorted = times.sorted()
        guard !sorted.isEmpty else { return }
        print(String(
            format: "%@ %5d %8.1f %8.1f %8.1f %@", name.padding(toLength: 40, withPad: " ", startingAt: 0), sorted.count,
            sorted[sorted.count / 2], sorted[min(sorted.count - 1, sorted.count * 9 / 10)], sorted[sorted.count - 1],
            processor.map { String(format: "%9.1f", $0) } ?? ""
        ))
    }
}
}
