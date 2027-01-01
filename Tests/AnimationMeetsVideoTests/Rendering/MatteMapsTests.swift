import AVFoundation
import CoreImage
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Each composition keeps the matte wipe maps it was built with, so a later
/// build reading another version of a map's file (the viewer's, after
/// Replace Media while an export runs or waits) doesn't change it.
@Suite struct MatteMapsTests {
    private let probe = RenderProbe()

    /// A dark and a light movie in a new folder, removed by `finish`.
    private func movies() async throws -> (folder: URL, dark: URL, light: URL) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-mattes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let dark = folder.appending(path: "dark.mov"), light = folder.appending(path: "light.mov")
        try await writeMovie(to: dark, segments: [(luma: 40, frames: 24)])
        try await writeMovie(to: light, segments: [(luma: 220, frames: 24)])
        return (folder, dark, light)
    }

    private func project(mapping map: URL) throws -> (project: EditingProject, mapID: UUID) {
        var project = EditingProject.empty
        let media = MediaClip(name: "map", kind: .video, url: map, duration: CMTime(value: 24, timescale: 24),
                              frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
        let placed = project.importClip(media, intoTimeline: project.rootTimelineID)
        let ids = try #require(placed)
        var options = TransitionKind.matteWipe.defaultOptions
        options.matte = .clip(media.id)
        project.editClip(ids.clipID, in: project.rootTimelineID) {
            $0.transitionIn = ClipTransition(kind: .matteWipe, duration: CMTime(value: 1, timescale: 2), options: options)
        }
        return (project, media.id)
    }

    /// `project` with the map's clip pointing at `url`, as Replace Media
    /// leaves it.
    private func replacing(_ mapID: UUID, in project: EditingProject, with url: URL) throws -> EditingProject {
        var project = project
        let index = try #require(project.clips.firstIndex { $0.id == mapID })
        project.clips[index].url = url
        return project
    }

    /// The green level at the centre of the map `mattes` holds for `id`.
    private func centreGreen(_ mattes: MatteMapSet, _ id: UUID) throws -> Int {
        #expect(mattes.images[id] != nil)
        let map = TransitionRenderer.matteMap(.clip(id), in: probe.bounds, mattes: mattes)
        return try probe.pixel(map, x: 0.5, y: 0.5)[1]
    }

    /// Speed lines filled with a video show it playing from where it is set
    /// to start, at its own speed, its last frame held; not over the middle.
    @Test func speedLinesAreFilledWithTheVideoAsItPlays() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-lines-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "fill.mov")
        try await writeMovie(to: url, segments: [(luma: 40, frames: 12), (luma: 220, frames: 12)])
        var (project, id) = try project(mapping: url)
        let root = project.rootTimelineID
        let placed = try #require(project.timeline(id: root)?.layers.flatMap(\.clips).first)
        var options = TransitionKind.speedLines.defaultOptions
        options.fill = .footage
        options.matte = .clip(id)
        options.amount = 1
        options.set(.footageStart, to: 0.25, on: .speedLines)
        let lines = ClipTransition(kind: .speedLines, duration: CMTime(value: 1, timescale: 1), options: options)
        project.editClip(placed.id, in: root) { $0.transitionIn = lines }
        #expect(project.uses(of: .media(id), within: nil).contains { $0.matteOf == .leading })

        let mattes = await MatteMaps.shared.load(for: project)
        #expect(project.unreadMatte(in: root, mattes: mattes) == nil)
        let footage = try #require(mattes.footage[FillFootage(asset: id, start: 0.25)])
        #expect(footage.rate == 24)
        // From a quarter second in to the end of the one second there is.
        #expect((18...20).contains(footage.frames.count))
        let white = CIImage(color: .red).cropped(to: probe.bounds)
        func brightest(at seconds: Double, by mattes: MatteMapSet) throws -> (corner: Int, middle: [Int]) {
            let frame = TransitionFrame(kind: .speedLines, options: options, progress: 0.5, entering: true, seconds: seconds)
            let drawn = TransitionRenderer.draw(frame, from: white, to: white, in: probe.bounds, mattes: mattes)
            // Between lines the picture shows, which has no green.
            let edge = try stride(from: 0.02, to: 0.98, by: 0.03).map { try probe.pixel(drawn, x: $0, y: 0.03)[1] }
            return (edge.max() ?? 0, try probe.pixel(drawn, x: 0.5, y: 0.5))
        }
        let early = try brightest(at: 0.1, by: mattes), late = try brightest(at: 0.5, by: mattes), after = try brightest(at: 5, by: mattes)
        #expect((10..<80).contains(early.corner), "\(early)")
        #expect(late.corner > 180, "\(late)")
        #expect(after.corner == late.corner)
        // Black, the color it has, for a video that can't be read.
        #expect(try brightest(at: 0.5, by: MatteMapSet()).corner < 5)
    }

    @Test func aNewerVersionOfAMapLeavesTheOneLoadedBeforeAsItWas() async throws {
        let files = try await movies()
        defer { try? FileManager.default.removeItem(at: files.folder) }
        let (old, mapID) = try project(mapping: files.dark)
        let new = try replacing(mapID, in: old, with: files.light)

        let maps = MatteMaps()
        let before = await maps.load(for: old)
        let after = await maps.load(for: new)

        #expect(before.stamps[mapID] != nil)
        #expect(before.stamps[mapID] != after.stamps[mapID])
        #expect(try centreGreen(before, mapID) < 80)
        #expect(try centreGreen(after, mapID) > 180)
    }

    @Test func aCompositionKeepsTheMapsItWasBuiltWith() async throws {
        let files = try await movies()
        defer { try? FileManager.default.removeItem(at: files.folder) }
        let (old, mapID) = try project(mapping: files.dark)
        let new = try replacing(mapID, in: old, with: files.light)

        let exported = try await CompositionExporter.buildComposedTimeline(for: old, timelineID: old.rootTimelineID)
        let viewed = try await CompositionExporter.buildComposedTimeline(
            for: new, timelineID: new.rootTimelineID, forPreview: true
        )

        let first = try #require(exported.videoComposition?.instructions.first as? LayeredInstruction)
        #expect(try centreGreen(first.mattes, mapID) < 80)
        let later = try #require(viewed.videoComposition?.instructions.first as? LayeredInstruction)
        #expect(try centreGreen(later.mattes, mapID) > 180)
    }

    /// Noise in place of the video chosen is for the viewer only
    /// (code-review-notes.md, F220), in a nested timeline too.
    @Test(arguments: [false, true])
    func aMissingMapStopsAnExportByName(nested: Bool) async throws {
        let files = try await movies()
        defer { try? FileManager.default.removeItem(at: files.folder) }
        var project = try exporting(mapping: files.dark, stays: files.light)
        var timeline = project.rootTimelineID
        if nested {
            let outer = project.addTimeline(name: "Outer", frameSize: CGSize(width: 320, height: 180), frameRate: 24, colorSpace: .rec709)
            _ = project.embedTimeline(timeline, intoTimeline: outer)
            timeline = outer
        }
        try ExportPreflight.check(project, timelineID: timeline)
        _ = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: timeline)

        try FileManager.default.removeItem(at: files.dark)
        #expect(project.missingMedia(in: timeline) == ["map"])
        #expect(throws: CompositionError.self) { try ExportPreflight.check(project, timelineID: timeline) }
        let failure = await #expect(throws: CompositionError.self) {
            _ = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: timeline)
        }
        #expect(failure?.errorDescription?.contains("map") == true)
        _ = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: timeline, forPreview: true)
    }

    @Test func anUnreadableMapStopsAnExportByName() async throws {
        let files = try await movies()
        defer { try? FileManager.default.removeItem(at: files.folder) }
        let project = try exporting(mapping: files.dark, stays: files.light)
        try Data("not a movie".utf8).write(to: files.dark)

        #expect(project.missingMedia(in: project.rootTimelineID).isEmpty)
        let failure = await #expect(throws: CompositionError.self) {
            _ = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        }
        #expect(failure?.errorDescription?.contains("map") == true)
        _ = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID, forPreview: true)
    }

    /// A clip that is off draws no wipe, and neither does another kind of
    /// transition that keeps the map it was given.
    @Test func aMissingMapNothingDrawsWithIsLeftOut() async throws {
        let files = try await movies()
        defer { try? FileManager.default.removeItem(at: files.folder) }
        let project = try exporting(mapping: files.dark, stays: files.light)
        let root = project.rootTimelineID
        let clip = try #require(project.timeline(id: root)?.layers.flatMap(\.clips).first { !$0.transitions.isEmpty })
        try FileManager.default.removeItem(at: files.dark)

        var off = project
        off.editClip(clip.id, in: root) { $0.enabled = false }
        #expect(off.missingMedia(in: root).isEmpty)
        var dissolve = project
        dissolve.editClip(clip.id, in: root) { $0.transitionIn?.kind = .crossDissolve }
        #expect(dissolve.missingMedia(in: root).isEmpty)
    }

    /// A timeline playing `stays`, wiped in by the map at `map`, which no
    /// clip plays.
    private func exporting(mapping map: URL, stays: URL) throws -> EditingProject {
        var project = EditingProject.empty
        func media(_ name: String, _ url: URL) -> MediaClip {
            MediaClip(name: name, kind: .video, url: url, duration: CMTime(value: 24, timescale: 24),
                      frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
        }
        let matte = media("map", map)
        project.addMedia(matte)
        let placed = project.importClip(media("stays", stays), intoTimeline: project.rootTimelineID)
        var options = TransitionKind.matteWipe.defaultOptions
        options.matte = .clip(matte.id)
        project.editClip(try #require(placed).clipID, in: project.rootTimelineID) {
            $0.transitionIn = ClipTransition(kind: .matteWipe, duration: CMTime(value: 1, timescale: 2), options: options)
        }
        return project
    }
}
