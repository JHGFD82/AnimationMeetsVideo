import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Limits that each hold alone, met together (code-review-notes.md,
/// F125): one frame of a growing frame size through a growing stack of
/// many-pass looks on several layers, drawn as an export draws it. Prints
/// the time and the process's peak memory for each, and climbs only
/// while the last step stayed under `memoryStop` and `timeStop`, so it
/// ends well before the Mac would suffer. Run it alone:
///
///     LIMITS_PROBE=1 swift test -c release -Xswiftc -enable-testing \
///         --filter LimitsProbe
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["LIMITS_PROBE"] != nil))
struct LimitsProbe {
    private static let memoryStop = 10_000
    private static let timeStop = 20.0

    private func project(side: Double, layers: Int, depth: Int) throws -> EditingProject {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.timelines[0].frameSize = CGSize(width: side, height: side)
        let looks = ["glow", "longShadow", "lightRays", "surfaceBlur"]
        for _ in 0..<layers {
            let shape = project.addShapeLayer(.ellipse, to: t, duration: CMTime(value: 1, timescale: 1))
            let placed = try #require(shape)
            for index in 0..<depth {
                let added = project.addEffect(EffectKind(package: looks[index % looks.count]), toClip: placed.clipID, in: t)
                try #require(added != nil, "Couldn't add \(looks[index % looks.count])")
            }
        }
        return project
    }

    @Test func eachLookAndPairAtOneSize() async throws {
        let side = Double(ProcessInfo.processInfo.environment["LIMITS_SIDE"] ?? "") ?? 2048
        let looks = ["glow", "longShadow", "lightRays", "surfaceBlur"]
        var stacks = looks.map { [$0] }
        for first in looks { for second in looks { stacks.append([first, second]) } }
        stacks.append(["glow", "longShadow", "lightRays"])
        stacks.append(looks)
        for stack in stacks {
            var project = EditingProject.empty
            let t = project.rootTimelineID
            project.timelines[0].frameSize = CGSize(width: side, height: side)
            let shape = project.addShapeLayer(.ellipse, to: t, duration: CMTime(value: 1, timescale: 1))
            let placed = try #require(shape)
            for look in stack { _ = project.addEffect(EffectKind(package: look), toClip: placed.clipID, in: t) }
            let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t)
            let generator = AVAssetImageGenerator(asset: composed.composition)
            generator.videoComposition = composed.videoComposition
            let start = ContinuousClock.now
            _ = try await generator.image(at: CMTime(value: 1, timescale: 2))
            let peak = ProcessMemory.peakMegabytes
            print("LimitsProbe at \(Int(side)): \(stack.joined(separator: " > ")): \(ContinuousClock.now - start), peak \(peak) MB")
            if peak > Self.memoryStop { return print("LimitsProbe: stopped here") }
        }
    }

    /// One case in a process of its own, as the peak never comes down:
    /// `LIMITS_CASE=<width>x<height>,<layers>,<look+look>`, with
    /// `,widest` after it for their widest blurs.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LIMITS_CASE"] != nil))
    func oneCase() async throws {
        let parts = try #require(ProcessInfo.processInfo.environment["LIMITS_CASE"]).split(separator: ",").map(String.init)
        let size = parts[0].split(separator: "x").compactMap { Double($0) }
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.timelines[0].frameSize = CGSize(width: size[0], height: size[1])
        for _ in 0..<(try #require(Int(parts[1]))) {
            let shape = project.addShapeLayer(.ellipse, to: t, duration: CMTime(value: 1, timescale: 1))
            let placed = try #require(shape)
            for look in parts[2].split(separator: "+") where look != "none" {
                let kind = EffectKind(package: String(look))
                _ = project.addEffect(kind, toClip: placed.clipID, in: t)
                guard parts.count > 3, parts[3] == "widest" else { continue }
                // Its blur as wide as it goes, which reads farthest past
                // the frame (`FrameContext.longestReach`).
                let wide = (kind.definition.package?.controls ?? []).filter { $0.kind.rawValue.hasSuffix("Radius") || $0.kind.rawValue.hasSuffix("Softness") || $0.kind.rawValue.hasSuffix("blurLength") }
                project.editClip(placed.clipID, in: t) { clip in
                    for definition in wide {
                        guard let most = definition.range?.upperBound, let at = clip.effects.indices.last else { continue }
                        var control = EffectControl(kind: definition.kind)
                        control.number = AnimatedValue(ComponentValue(values: [most]))
                        clip.effects[at].controls.removeAll { $0.kind == definition.kind }
                        clip.effects[at].controls.append(control)
                    }
                }
            }
        }
        let before = ProcessMemory.peakMegabytes
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t)
        let generator = AVAssetImageGenerator(asset: composed.composition)
        generator.videoComposition = composed.videoComposition
        _ = try await generator.image(at: CMTime(value: 1, timescale: 2))
        print("LimitsProbe case \(parts.joined(separator: " ")): \(ProcessMemory.peakMegabytes) MB, \(before) before")
    }

    /// What each repeated look costs a frame once warm, read in order as
    /// playback and an export read, at 1080p and 4K.
    @Test func repeatedLooksOnceWarm() async throws {
        for size in [CGSize(width: 1920, height: 1080), CGSize(width: 3840, height: 2160)] {
            for stack in [["longShadow"], ["lightRays"], ["surfaceBlur"], ["surfaceBlur", "lightRays"], ["longShadow", "lightRays"]] {
                var project = EditingProject.empty
                let t = project.rootTimelineID
                project.timelines[0].frameSize = size
                let shape = project.addShapeLayer(.ellipse, to: t, duration: CMTime(value: 2, timescale: 1))
                let placed = try #require(shape)
                for look in stack { _ = project.addEffect(EffectKind(package: look), toClip: placed.clipID, in: t) }
                // Moving, so no picture kept for a still clip is used.
                project.editClip(placed.clipID, in: t) { clip in
                    var move = Effect(kind: .transform, controls: [EffectControl(kind: .position)])
                    move.controls[0].number.setAnimated(true, at: .zero)
                    move.controls[0].number.set(ComponentValue(values: [300, 100]), at: CMTime(value: 2, timescale: 1))
                    clip.effects.append(move)
                }
                let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t)
                let generator = AVAssetImageGenerator(asset: composed.composition)
                generator.videoComposition = composed.videoComposition
                generator.requestedTimeToleranceBefore = .zero
                generator.requestedTimeToleranceAfter = .zero
                for frame in 0..<4 { _ = try await generator.image(at: CMTime(value: Int64(frame), timescale: 24)) }
                let start = ContinuousClock.now
                for frame in 4..<28 { _ = try await generator.image(at: CMTime(value: Int64(frame), timescale: 24)) }
                print("LimitsProbe warm \(Int(size.width))x\(Int(size.height)): \(stack.joined(separator: " > ")): \((ContinuousClock.now - start) / 24) a frame")
            }
        }
    }

    @Test func aFrameAtSeveralLimitsAtOnce() async throws {
        print("LimitsProbe: side, layers, looks a layer: seconds for a frame, peak MB")
        sides: for side in [1024.0, 2048, 4096, 8192, 16_384] {
            for (layers, depth) in [(1, 1), (2, 4), (4, 8), (8, 16)] {
                let project = try project(side: side, layers: layers, depth: depth)
                let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
                let generator = AVAssetImageGenerator(asset: composed.composition)
                generator.videoComposition = composed.videoComposition
                generator.requestedTimeToleranceBefore = .zero
                generator.requestedTimeToleranceAfter = .zero
                let start = ContinuousClock.now
                var outcome = "drawn"
                do {
                    let image = try await generator.image(at: CMTime(value: 1, timescale: 2)).image
                    outcome = "drawn \(image.width)x\(image.height)"
                } catch {
                    outcome = "refused: \(ErrorAdvice.chain(of: error))"
                }
                let took = ContinuousClock.now - start
                let seconds = Double(took.components.seconds) + Double(took.components.attoseconds) / 1e18
                let peak = ProcessMemory.peakMegabytes
                print("LimitsProbe: \(Int(side)) \(layers) \(depth): \(String(format: "%.2f", seconds)) s, \(peak) MB, \(outcome)")
                if peak > Self.memoryStop || seconds > Self.timeStop {
                    print("LimitsProbe: stopped climbing here")
                    break sides
                }
            }
        }
    }
}
