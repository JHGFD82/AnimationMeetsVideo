import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// What opening a project costs as its file nears what nothing refuses
/// (code-review-notes.md, F125): more and more of one thing is saved in a
/// package, and the time to load it, the time to build its Main for the
/// viewer and the process's peak memory are printed. Each case climbs
/// only while its last step stayed under `timeStop` and `memoryStop`.
/// Run one case a process, alone, so the peak is that case's:
///
///     LOAD_LIMITS=<case> swift test -c release -Xswiftc -enable-testing \
///         --filter LoadLimitsProbe
///
/// Cases: adjustments (adjustment layers over one shape), mixed (one in
/// each of nested timelines), reaches (ones that stop a layer short), staggered
/// (each reaching further than the one above), clips, timelines (none nested), chain (each in the next),
/// doubling (each in the next twice), beats, missing (files that aren't
/// there, each with a clip), envelope (an asset's `audio.bin`) and header
/// (a script's message), loops (a pattern of 13 clips a second long, going
/// round that many times).
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["LOAD_LIMITS"] != nil))
struct LoadLimitsProbe {
    private static let timeStop = 10.0
    private static let memoryStop = 6_000

    static func seconds(_ duration: Duration) -> Double { duration / .seconds(1) }

    private static func copy(of clip: TimelineClip) -> TimelineClip {
        var copy = clip
        copy.id = UUID()
        return copy
    }

    /// Main and `count` others, each holding a clip of one shape and, with
    /// `uses`, the timeline after it that many times, all at once.
    static func nested(_ count: Int, uses: Int) throws -> EditingProject {
        var project = EditingProject.empty
        let length = CMTime(value: 1, timescale: 1)
        let added = project.addShapeLayer(.ellipse, to: project.rootTimelineID, duration: length)
        let placed = try #require(added)
        let shape = try #require(project.timelines[0].layer(id: placed.layerID)?.clips.first)
        var timelines = (0...count).map { index in
            var timeline = project.timelines[0]
            if index > 0 { timeline.id = UUID() }
            timeline.name = "Timeline \(index)"
            timeline.layers = [TimelineLayer(customName: nil, kind: .video, clips: [copy(of: shape)])]
            return timeline
        }
        if uses > 0 {
            for index in 0..<count {
                for _ in 0..<uses {
                    let clip = TimelineClip(source: .timeline(timelines[index + 1].id), startOffset: .zero, trimStart: .zero, trimEnd: length)
                    timelines[index].layers.append(TimelineLayer(customName: nil, kind: .video, clips: [clip]))
                }
            }
        }
        project.timelines = timelines
        return project
    }

    /// A shape under `count` adjustment layers, each adjusting all below it.
    static func adjusted(_ count: Int) throws -> EditingProject {
        var project = try nested(0, uses: 0)
        for _ in 0..<count {
            let added = project.addAdjustmentLayer(to: project.rootTimelineID, duration: CMTime(value: 1, timescale: 1))
            let placed = try #require(added)
            _ = project.addEffect(EffectKind(package: "glow"), toClip: placed.clipID, in: project.rootTimelineID)
        }
        return project
    }

    /// `count` timelines nested, each with an adjustment layer over it all.
    static func mixed(_ count: Int) throws -> EditingProject {
        var project = try nested(count, uses: 1)
        for id in project.timelines.map(\.id).dropLast() {
            let added = project.addAdjustmentLayer(to: id, duration: CMTime(value: 1, timescale: 1))
            let placed = try #require(added)
            _ = project.addEffect(EffectKind(package: "glow"), toClip: placed.clipID, in: id)
        }
        return project
    }

    /// As `adjusted`, over two shapes, each reaching only the upper one.
    static func reaching(_ count: Int) throws -> EditingProject {
        var project = try adjusted(count)
        let shapes = project.timelines[0].layers.removeLast()
        var upper = shapes, lower = shapes
        upper.id = UUID()
        upper.clips = shapes.clips.map(copy)
        lower.clips = shapes.clips.map(copy)
        for layer in project.timelines[0].layers.indices { project.timelines[0].layers[layer].clips[0].reach = upper.id }
        project.timelines[0].layers += [upper, lower]
        return project
    }

    /// `count` adjustment layers over one more shapes, each reaching a
    /// shape further down than the one above it.
    static func staggered(_ count: Int) throws -> EditingProject {
        var project = try adjusted(count)
        let shape = project.timelines[0].layers.removeLast()
        let shapes = (0...count).map { _ in
            var layer = shape
            layer.id = UUID()
            layer.clips = shape.clips.map(copy)
            return layer
        }
        for index in 0..<count { project.timelines[0].layers[index].clips[0].reach = shapes[index].id }
        project.timelines[0].layers += shapes
        return project
    }

    static func clips(_ count: Int) throws -> EditingProject {
        var project = try nested(0, uses: 0)
        let shape = project.timelines[0].layers[0].clips[0]
        project.timelines[0].layers[0].clips = (0..<count).map { index in
            var clip = copy(of: shape)
            clip.startOffset = CMTime(value: Int64(index), timescale: 1)
            return clip
        }
        return project
    }

    /// A pattern a second long with 13 shapes, its Offset moving, that goes
    /// round `count` times under one clip.
    static func loops(_ count: Int) throws -> EditingProject {
        var project = EditingProject.empty
        let second = CMTime(value: 1, timescale: 1)
        let pattern = project.addPattern(name: "Loop", like: project.timelines[0])
        project.editPattern(pattern) { $0.length = second }
        for _ in 0..<13 { _ = project.addShapeLayer(.ellipse, to: pattern, duration: second) }
        project.editPattern(pattern) { setup in
            setup.cell.changeControl(.offsetPosition) { control in
                control.number.setAnimated(true, at: .zero)
                control.number.set(ComponentValue(values: [480, 0]), at: second)
            }
        }
        project.timelines[0].layers = [TimelineLayer(clips: [TimelineClip(
            source: .timeline(pattern), startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: Int64(count), timescale: 1)
        )])]
        project.settlePatternClips()
        return project
    }

    static func songs(_ count: Int, beats: Int) -> EditingProject {
        var project = EditingProject.empty
        let length = CMTime(value: Int64(max(beats, 1)), timescale: 2)
        project.clips = (0..<count).map { index in
            var clip = MediaClip(
                name: "Song \(index)", kind: .audio, url: URL(fileURLWithPath: "/nowhere/song-\(index).wav"), duration: length,
                frameRate: 0, colorSpace: .rec709, codecName: "Test", hasAudio: true
            )
            if beats > 0 {
                clip.beatMap = BeatMap(sections: [BeatSection(
                    kind: .consistent, start: .zero, end: length, isConfirmed: true,
                    beats: (0..<beats).map { MappedBeat(time: CMTime(value: Int64($0), timescale: 2), position: $0 % 4 + 1) }
                )])
            }
            return clip
        }
        project.putOnMusicLayer(project.clips.map(\.id))
        return project
    }

    @Test func climb() async throws {
        let which = try #require(ProcessInfo.processInfo.environment["LOAD_LIMITS"])
        let steps: [Int] = switch which {
        case "clips": [1_000, 4_000, 16_000, 64_000]
        case "loops": [360, 1_440, 5_760, 23_040]
        case "chain": [4, 8, 16, 17, 200]
        case "adjustments": [8, 16, 24, 32, 33, 100, 400, 3_000]
        case "mixed": [4, 8, 12, 16]
        case "reaches": [4, 8, 16, 32]
        case "staggered": Array(2...12)
        case "timelines": [50, 100, 200, 400, 800, 1_600, 3_200]
        case "doubling": Array(4...24)
        case "beats": [10_000, 40_000, 160_000, 640_000]
        case "missing": [250, 1_000, 4_000, 16_000]
        case "envelope": [1 << 20, 1 << 24, 1 << 27, 1 << 30]
        case "header": [1, 4, 16, 64]
        default: []
        }
        try #require(!steps.isEmpty, "no case \(which)")
        for step in steps {
            let root = FileManager.default.temporaryDirectory.appending(path: "amv-limits-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            var opened = 0.0, built = "", size = 0
            if which == "envelope" {
                let data = AudioEnvelope(startWindow: 0, levels: [UInt8](repeating: 9, count: step)).encoded()
                size = data.count
                let start = ContinuousClock.now
                #expect(try AudioEnvelope(decoding: data).levels.count == step)
                opened = Self.seconds(.now - start)
            } else if which == "header" {
                // The smallest values there are, so the most of them.
                let text = "{\"type\":\"reply\",\"v\":[" + String(repeating: "0,", count: step << 19 - 32) + "0]}"
                var data = Data()
                withUnsafeBytes(of: UInt32(text.utf8.count).littleEndian) { data.append(contentsOf: $0) }
                data.append(contentsOf: text.utf8)
                size = data.count
                var decoder = HelperFrame.Decoder()
                let start = ContinuousClock.now
                #expect(try decoder.take(data).count == 1)
                opened = Self.seconds(.now - start)
            } else {
                let project = switch which {
                case "clips": try Self.clips(step)
                case "loops": try Self.loops(step)
                case "timelines": try Self.nested(step, uses: 0)
                case "chain": try Self.nested(step, uses: 1)
                case "doubling": try Self.nested(step, uses: 2)
                case "mixed": try Self.mixed(step)
                case "reaches": try Self.reaching(step)
                case "staggered": try Self.staggered(step)
                case "adjustments": try Self.adjusted(step)
                case "beats": Self.songs(1, beats: step)
                default: Self.songs(step, beats: 0)
                }
                let package = root.appending(path: "Limits.amv", directoryHint: .isDirectory)
                _ = try await ProjectStore.save(project, to: package)
                size = FileStamp(url: package.appending(path: ProjectStore.projectFileName)).map { Int($0.byteCount) } ?? 0
                var start = ContinuousClock.now
                let loaded = try await ProjectStore.load(from: package).project
                opened = Self.seconds(.now - start)
                print("LoadLimitsProbe: \(which) \(step) loaded in \(String(format: "%.2f", opened)) s, peak \(ProcessMemory.peakMegabytes) MB")
                start = .now
                do {
                    let composed = try await CompositionExporter.buildComposedTimeline(for: loaded, timelineID: loaded.rootTimelineID, forPreview: true)
                    if ["adjustments", "chain", "mixed", "reaches", "staggered"].contains(which) {
                        let estimate = composed.videoComposition.map { FrameMemory.most(of: $0) / 1_048_576 } ?? 0
                        print("LoadLimitsProbe: \(which) \(step) planned, estimated at \(Int(estimate)) MB a frame")
                        let generator = AVAssetImageGenerator(asset: composed.composition)
                        generator.videoComposition = composed.videoComposition
                        _ = try await generator.image(at: CMTime(value: 1, timescale: 2))
                    }
                } catch { built = " (\(error.localizedDescription))" }
                let took = Self.seconds(.now - start)
                built = String(format: ", built in %.2f s", took) + built
                opened = max(opened, took)
            }
            let peak = ProcessMemory.peakMegabytes
            print("LoadLimitsProbe: \(which) \(step): file \(size >> 10) KB, \(String(format: "%.2f", opened)) s at most\(built), peak \(peak) MB")
            if opened > Self.timeStop || peak > Self.memoryStop { return print("LoadLimitsProbe: \(which) stopped here") }
        }
    }
}
