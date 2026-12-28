import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// ProRes copies of whole clips (docs/rendering.md, "ProRes clip copies";
/// D14): a copy keeps the original's frame times, the stretches wanted are
/// the whole scenes clips use, every build (the viewer's, renders' and
/// export's) draws from the copies holding what it plays, an export makes
/// what is missing at once, and there is no setting.
@MainActor
@Suite(.serialized) struct ViewerCopiesTests {
    private func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }

    // F96: a record's range was rebuilt from seconds on one timescale, and
    // with ends whose timescales share no multiple that fits (13/24 s, and
    // an end in nanoseconds from a retimed clip), it came back inside the
    // stretch wanted, which then never counted as held and was copied
    // again and again.
    @Test func aRecordHoldsExactlyTheStretchItWasMadeFor() throws {
        let wanted = CMTimeRange(
            start: CMTime(value: 13_000, timescale: 24_000), end: CMTime(value: 25_145_288_549, timescale: 1_000_000_000)
        )
        func record(exact: Bool) throws -> ViewerCopies.Record {
            var fields = """
            "file": "a.mov", "original": "/a.mov", "stamp": {"byteCount": 1},
            "start": \(wanted.start.seconds), "end": \(wanted.end.seconds), "timescale": 1000000000,
            "offsetValue": 0, "offsetTimescale": 600
            """
            if exact {
                fields += ", \"startValue\": 13000, \"startTimescale\": 24000, \"endValue\": 25145288549, \"endTimescale\": 1000000000"
            }
            return try JSONDecoder().decode(ViewerCopies.Record.self, from: Data("{\(fields)}".utf8))
        }
        let made = try record(exact: true)
        #expect(made.isSound)
        #expect(made.range.containsTimeRange(wanted))
        // An index written before still reads, by its seconds, which is
        // where the stretch came back short.
        let older = try record(exact: false)
        #expect(older.isSound)
        #expect(!older.range.containsTimeRange(wanted))
    }

    @Test func aCopyIsProResAtTheOriginalsFrameTimes() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-copies-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = folder.appending(path: "original.mov")
        try await writeCompressedMovie(to: original, segments: [(luma: 40, frames: 24), (luma: 200, frames: 24)])
        let copy = folder.appending(path: "copy.mov")
        let offset = try await ViewerCopies.copy(original, range: CMTimeRange(start: seconds(0.5), end: seconds(1.5)), to: copy) { _ in }
        #expect(abs(offset.seconds - 0.5) < 1e-6)
        let times = try await ViewerCopies.frameTimes(of: copy)
        let originals = try await ViewerCopies.frameTimes(of: original).filter { $0 >= seconds(0.5) && $0 < seconds(1.5) }
        #expect(times.count == 24)
        #expect(zip(times, originals).allSatisfy { abs(CMTimeAdd($0, offset).seconds - $1.seconds) < 1e-6 })
        let track = try #require(try await AVURLAsset(url: copy).loadTracks(withMediaType: .video).first)
        let format = try #require(try await track.load(.formatDescriptions).first)
        #expect(CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_AppleProRes422)
    }

    /// 2 s of a 10 s file placed copy the whole file while its scenes
    /// aren't known, and the whole scene once they are; ProRes is read as
    /// it is, and every other codec is copied.
    @Test func theStretchWantedIsTheWholeSceneUsed() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let clip = try await fixture.addClip(luma: 100, frames: 240, compressed: true)
        fixture.project.editClip(clip.clipID, in: fixture.timelineID) { $0.trimStart = self.seconds(4); $0.trimEnd = self.seconds(6) }
        let whole = ViewerCopies.stretches(in: fixture.project)
        #expect(whole.count == 1)
        #expect(abs((whole.first?.range.start.seconds ?? -1) - 0) < 1e-6)
        #expect(abs((whole.first?.range.end.seconds ?? -1) - 10) < 1e-6)

        // Scenes cut at 3 s, 5 s and 8 s: the trim from 4 s to 6 s
        // overlaps two of them, each copied whole and on its own.
        let index = try #require(fixture.project.clips.indices.first)
        for cut in [3.0, 5.0, 8.0] { fixture.project.clips[index].sceneEdits.addCut(at: seconds(cut)) }
        let scenes = ViewerCopies.stretches(in: fixture.project).map { ($0.range.start.seconds, $0.range.end.seconds) }
        #expect(scenes.count == 2)
        #expect(scenes.contains { abs($0.0 - 3) < 1e-6 && abs($0.1 - 5) < 1e-6 })
        #expect(scenes.contains { abs($0.0 - 5) < 1e-6 && abs($0.1 - 8) < 1e-6 })

        #expect(!ViewerCopies.needsCopy(codec: "ProRes 422"))
        #expect(!ViewerCopies.needsCopy(codec: "ProRes 4444"))
        #expect(ViewerCopies.needsCopy(codec: "H.264"))
        #expect(ViewerCopies.needsCopy(codec: "HEVC"))
        #expect(ViewerCopies.needsCopy(codec: "mp4v"))
    }

    /// A video placed in a timeline, `minutes` long, at a path with no file.
    private func placeLongVideo(minutes: Double, in fixture: inout DrawingFixture, skipsScenes: Bool = false) throws -> UUID {
        var media = MediaClip(
            name: "Long", kind: .video, url: fixture.directory.appending(path: "long-\(UUID().uuidString).mp4"),
            duration: seconds(minutes * 60), frameRate: 24, colorSpace: .rec709, codecName: "H.264"
        )
        media.skipsSceneDetection = skipsScenes
        let placed = fixture.project.importClip(media, intoTimeline: fixture.timelineID)
        #expect(placed != nil)
        return media.id
    }

    /// A whole video with no detected scenes is copied only once agreed to
    /// when it is longer than three minutes; one with scenes cut by hand
    /// is copied scene by scene, as a short one is whole, without asking.
    @Test func aLongVideoWithoutScenesWaitsToBeAgreedTo() throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let long = try placeLongVideo(minutes: 10, in: &fixture, skipsScenes: true)
        let short = try placeLongVideo(minutes: 2, in: &fixture)
        let wanted = ViewerCopies.stretches(in: fixture.project)
        #expect(wanted.filter(\.needsAgreement).map(\.assetID) == [long])
        #expect(wanted.contains { $0.assetID == short && !$0.needsAgreement })

        // Cut by hand into scenes under three minutes: copied as they are.
        let index = try #require(fixture.project.clips.firstIndex { $0.id == long })
        for cut in [120.0, 240.0, 360.0, 480.0] { fixture.project.clips[index].sceneEdits.addCut(at: seconds(cut)) }
        let cut = ViewerCopies.stretches(in: fixture.project).filter { $0.assetID == long }
        #expect(cut.count == 5)
        #expect(cut.allSatisfy { !$0.needsAgreement })
    }

    /// The manager holds such a video back and names it, and copies it
    /// once the whole copy is agreed to; a second window's manager, which
    /// doesn't copy, has nothing to ask.
    @Test func aHeldVideoIsNamedUntilItsWholeCopyIsAllowed() throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let long = try placeLongVideo(minutes: 10, in: &fixture, skipsScenes: true)
        let copies = ViewerCopies()
        copies.packageURL = fixture.directory
        // Playing, so nothing is started while the test looks.
        copies.setPlaying(true)
        copies.update(project: fixture.project)
        #expect(copies.awaitingAgreement == [long])
        // Held back, it isn't waited on by renders.
        #expect(copies.isSettled)

        let second = ViewerCopies()
        second.packageURL = fixture.directory
        second.update(project: fixture.project)
        #expect(second.awaitingAgreement.isEmpty)

        copies.allowWholeCopies(of: [long])
        #expect(copies.awaitingAgreement.isEmpty)
        #expect(!copies.isSettled)
        copies.packageURL = nil
        second.packageURL = nil
    }

    /// Footage on a timescale the writer's default can't hold (23.976 fps
    /// in 24,000ths, as a Matroska file's reference movie is in its own)
    /// is copied on its own timescale, so the copy reads back at the
    /// times written and is kept.
    @Test func aCopyKeepsTheOriginalsTimescale() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-copy-timescale-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = directory.appending(path: "original.mov")
        let frame = CMTime(value: 1001, timescale: 24000)
        try await ReviewFixtures.writeCompressedMovie(to: original, picture: .held(hold: 1), timing: .constant(frame), count: 24, keyFrameInterval: 12)
        let range = CMTimeRange(start: CMTimeMultiply(frame, multiplier: 5), duration: CMTimeMultiply(frame, multiplier: 10))
        let copy = directory.appending(path: "copy.mov")
        let offset = try await ViewerCopies.copy(original, range: range, to: copy) { _ in }
        #expect(offset == range.start)
        #expect(try await ViewerCopies.frameTimes(of: copy).count == 10)
    }

    /// The parts played of a long video without scenes are copied without
    /// asking while they are short, each with a margin and out to whole
    /// tens of seconds, so a nudged trim wants the same copy.
    @Test func theShortPartsPlayedOfALongVideoAreCopiedWithoutAsking() throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let long = try placeLongVideo(minutes: 10, in: &fixture, skipsScenes: true)
        let clip = try #require(fixture.project.timelines[0].layers.flatMap(\.clips).first)
        func parts(playing start: Double, to end: Double) -> [ViewerCopies.Wanted] {
            let (from, to) = (seconds(start), seconds(end))
            fixture.project.editClip(clip.id, in: fixture.timelineID) { clip in
                clip.trimStart = from
                clip.trimEnd = to
            }
            return ViewerCopies.stretches(in: fixture.project).filter(\.needsAgreement)
                .flatMap { ViewerCopies.playedParts(of: $0, in: fixture.project) }
        }
        let first = parts(playing: 127, to: 133)
        #expect(first.map(\.range) == [CMTimeRange(start: seconds(120), end: seconds(140))])
        #expect(first.allSatisfy { $0.assetID == long && !$0.needsAgreement })
        #expect(parts(playing: 126, to: 134) == first)
        // At the file's ends, no further than the file goes.
        #expect(parts(playing: 2, to: 4).map(\.range) == [CMTimeRange(start: .zero, end: seconds(10))])
        #expect(parts(playing: 594, to: 600).first?.range.end == seconds(600))

        _ = parts(playing: 127, to: 133)
        let copies = ViewerCopies()
        copies.packageURL = fixture.directory
        // Playing, so nothing is started while the test looks.
        copies.setPlaying(true)
        copies.update(project: fixture.project)
        #expect(copies.awaitingAgreement.isEmpty)
        #expect(copies.unmade == first)

        // More than three minutes of it is asked about.
        _ = parts(playing: 100, to: 400)
        copies.update(project: fixture.project)
        #expect(copies.awaitingAgreement == [long])
        #expect(copies.unmade.isEmpty)
        copies.packageURL = nil
    }

    /// An export doesn't read a long video nobody answered about from its
    /// compressed file: it copies the parts played, and then nothing waits
    /// for an answer. One the exported timeline doesn't play still waits.
    @Test func anExportCopiesThePartsPlayedOfAHeldVideo() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let long = try placeLongVideo(minutes: 10, in: &fixture, skipsScenes: true)
        let other = fixture.project.addTimeline(name: "Other", frameSize: CGSize(width: 128, height: 72), frameRate: 24, colorSpace: .rec709)
        let copies = ViewerCopies()
        copies.packageURL = fixture.directory
        copies.setPlaying(true)
        // No file is there to copy, so each try fails at once.
        _ = try await copies.makeAll(for: fixture.project, playing: other)
        #expect(copies.awaitingAgreement == [long])
        _ = try await copies.makeAll(for: fixture.project, playing: fixture.timelineID)
        #expect(copies.awaitingAgreement.isEmpty)
        copies.update(project: fixture.project)
        #expect(copies.unmade.map(\.assetID) == [long])
        copies.packageURL = nil
    }

    /// A build knows the compressed files it read itself, by name for the
    /// export's report: none once their copies are made, and never ProRes.
    @Test func anExportSaysWhichCompressedFilesItRead() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        _ = try await fixture.addClip(luma: 60, frames: 24)
        _ = try await fixture.addClip(luma: 200, frames: 24, compressed: true)
        let asset = try #require(fixture.project.clips.last)
        let plain = try await fixture.build()
        #expect(CompositionExporter.compressedFootage(readBy: plain, in: fixture.project) == [asset.name])

        let copies = ViewerCopies()
        copies.packageURL = fixture.directory
        let index = try await copies.makeAll(for: fixture.project)
        let copied = try await CompositionExporter.buildComposedTimeline(
            for: fixture.project, timelineID: fixture.timelineID, viewerCopies: index
        )
        #expect(CompositionExporter.compressedFootage(readBy: copied, in: fixture.project) == [])
        #expect(ExportWindow.compressedNote(for: []) == nil)
        #expect(ExportWindow.compressedNote(for: ["Take 1"])?.contains("Take 1") == true)
        copies.packageURL = nil
    }

    /// A Subject Mask on a clip of a held video has its stretch copied,
    /// without asking: the part played and a margin, which its mattes are
    /// made from (docs/subject-mask.md).
    @Test func aSubjectMaskOnAHeldVideoHasItsStretchCopied() throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let long = try placeLongVideo(minutes: 10, in: &fixture, skipsScenes: true)
        let clip = try #require(fixture.project.timelines[0].layers.flatMap(\.clips).first)
        let (start, end) = (seconds(120), seconds(130))
        fixture.project.editClip(clip.id, in: fixture.timelineID) { clip in
            clip.trimStart = start
            clip.trimEnd = end
            clip.effects = [Effect(kind: .subjectMask)]
        }
        let wanted = SubjectMaskMaker.copiesWanted(in: fixture.project, sceneTracks: [:])
        #expect(wanted.count == 1)
        #expect(abs((wanted.first?.range.start.seconds ?? 0) - 115) < 1e-6)
        #expect(abs((wanted.first?.range.end.seconds ?? 0) - 135) < 1e-6)
        #expect(wanted.first?.needsAgreement == false)

        let renderer = RenderScheduler()
        let copies = renderer.viewerCopies
        copies.packageURL = fixture.directory
        // Playing, so nothing is started while the test looks.
        copies.setPlaying(true)
        copies.update(project: fixture.project)
        // Its stretch is within the part played, and waits for no answer;
        // renders wait for it.
        #expect(copies.awaitingAgreement.isEmpty)
        #expect(copies.unmade.contains { $0.assetID == long && $0.range.containsTimeRange(wanted[0].range) })
        #expect(!copies.isSettled)
        copies.packageURL = nil
    }

    /// Only videos whose scenes won't arrive on their own are asked about:
    /// detection off, or failed; and the question names their length.
    @Test func thePromptAsksOnlyAboutVideosWhoseScenesWontArrive() throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let off = try placeLongVideo(minutes: 12, in: &fixture, skipsScenes: true)
        let failed = try placeLongVideo(minutes: 65, in: &fixture)
        let pending = try placeLongVideo(minutes: 5, in: &fixture)
        let videos = LongVideoCopyPrompt.videos(awaiting: [off, failed, pending], in: fixture.project) { $0 == failed }
        #expect(videos.map(\.id) == [off, failed])
        #expect(videos.map(\.detectionIsOff) == [true, false])
        #expect(LongVideoCopyPrompt.minutes(seconds(12 * 60)) == "12 minutes")
        #expect(LongVideoCopyPrompt.minutes(seconds(65 * 60)) == "1 hour 5 minutes")
        let title = LongVideoCopyPrompt.title(for: Array(videos.prefix(1)))
        #expect(title.contains("12 minutes"))
        // About 1.1 GB a minute.
        let gigabytes = Double(LongVideoCopyPrompt.estimatedBytes(seconds: 600)) / 1e9
        #expect(gigabytes > 10 && gigabytes < 12)
    }

    /// The viewer's build and export's both draw from the copy, which
    /// shows the same picture as the original.
    @Test func everyBuildDrawsFromACopyHoldingWhatItPlays() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        try await fixture.addClip(luma: 150, frames: 48, compressed: true)
        let original = try #require(fixture.project.clips.first?.url)
        let copy = fixture.directory.appending(path: "copy.mov")
        let offset = try await ViewerCopies.copy(original, range: CMTimeRange(start: .zero, end: seconds(2)), to: copy) { _ in }
        var index = ViewerCopyIndex()
        index.copies[original.standardizedFileURL] = [.init(range: CMTimeRange(start: .zero, end: seconds(2)), url: copy, offset: offset)]

        let viewer = try await CompositionExporter.buildComposedTimeline(
            for: fixture.project, timelineID: fixture.timelineID, forPreview: true, viewerCopies: index
        )
        let source = viewer.composition.tracks(withMediaType: .video).first?.segments.first { !$0.isEmpty }?.sourceURL
        #expect(source?.standardizedFileURL == copy.standardizedFileURL)
        let level = try await grayLevel(of: viewer, at: seconds(1))
        let plain = try await grayLevel(of: try await fixture.build(forPreview: true), at: seconds(1))
        #expect(abs(level - plain) <= 3)
        // Export's build draws from it too.
        let export = try await CompositionExporter.buildComposedTimeline(
            for: fixture.project, timelineID: fixture.timelineID, viewerCopies: index
        )
        let exported = export.composition.tracks(withMediaType: .video).first?.segments.first { !$0.isEmpty }?.sourceURL
        #expect(exported?.standardizedFileURL == copy.standardizedFileURL)
    }

    /// A render's key names the copies it is drawn from, so one drawn
    /// from the original before its copy was made is drawn again.
    @Test func renderKeysNameTheCopiesRead() async throws {
        let sandbox = try await RenderSandbox()
        defer { sandbox.cleanUp() }
        let (project, _, _) = try sandbox.stackedProject()
        var index = ViewerCopyIndex()
        for asset in project.clips {
            let original = try #require(asset.url)
            let copy = original.deletingLastPathComponent().appending(path: "copy-\(UUID().uuidString).mov")
            let range = CMTimeRange(start: .zero, duration: asset.duration)
            let offset = try await ViewerCopies.copy(original, range: range, to: copy) { _ in }
            index.copies[original.standardizedFileURL] = [.init(range: range, url: copy, offset: offset)]
        }
        let t = project.rootTimelineID
        let plain = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t)
        let copied = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t, viewerCopies: index)
        let plainKeys = plain.segments.filter(\.needsRender).map(\.key)
        let copiedKeys = copied.segments.filter(\.needsRender).map(\.key)
        #expect(!plainKeys.isEmpty)
        #expect(plainKeys.count == copiedKeys.count)
        #expect(Set(plainKeys).isDisjoint(with: Set(copiedKeys)))
        // The viewer's build, which the keys are planned from, agrees.
        let viewer = try await CompositionExporter.buildComposedTimeline(
            for: project, timelineID: t, forPreview: true, viewerCopies: index
        )
        let viewerKeys = viewer.segments.filter(\.needsRender).map(\.key)
        #expect(viewerKeys == copiedKeys)
    }

    /// A clip reaching from one scene into the next is read from each
    /// scene's copy in turn, each moment showing the original's frame.
    @Test func aClipAcrossTwoScenesReadsEachScenesCopy() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let url = fixture.directory.appending(path: "cut.mov")
        try await writeCompressedMovie(to: url, segments: [(luma: 40, frames: 24), (luma: 210, frames: 24)])
        let media = MediaClip(
            name: "cut.mov", kind: .video, url: url, duration: seconds(2), frameRate: 24, colorSpace: .rec709, codecName: "H.264"
        )
        let imported = fixture.project.importClip(media, intoTimeline: fixture.timelineID)
        #expect(imported != nil)
        var index = ViewerCopyIndex()
        var copies: [URL] = []
        for (number, range) in [CMTimeRange(start: .zero, end: seconds(1)), CMTimeRange(start: seconds(1), end: seconds(2))].enumerated() {
            let copy = fixture.directory.appending(path: "scene-\(number).mov")
            let offset = try await ViewerCopies.copy(url, range: range, to: copy) { _ in }
            index.copies[url.standardizedFileURL, default: []].append(.init(range: range, url: copy, offset: offset))
            copies.append(copy.standardizedFileURL)
        }
        let parts = index.parts(of: url, over: CMTimeRange(start: seconds(0.5), end: seconds(2)))
        #expect(parts.count == 2)
        #expect(parts.allSatisfy { $0.copy != nil })
        // A stretch no copy holds is read from the original.
        #expect(ViewerCopyIndex().parts(of: url, over: CMTimeRange(start: .zero, end: seconds(1))).first?.copy == nil)

        let built = try await CompositionExporter.buildComposedTimeline(
            for: fixture.project, timelineID: fixture.timelineID, viewerCopies: index
        )
        let sources = Set(
            (built.composition.tracks(withMediaType: .video).first?.segments ?? []).compactMap { $0.sourceURL?.standardizedFileURL }
        )
        #expect(sources == Set(copies))
        let plain = try await fixture.build(forPreview: true)
        let viewer = try await CompositionExporter.buildComposedTimeline(
            for: fixture.project, timelineID: fixture.timelineID, forPreview: true, viewerCopies: index
        )
        for moment in [0.25, 0.95, 1.05, 1.8] {
            let fromCopies = try await grayLevel(of: viewer, at: seconds(moment))
            let fromOriginal = try await grayLevel(of: plain, at: seconds(moment))
            #expect(abs(fromCopies - fromOriginal) <= 3, "at \(moment) s")
        }
    }

    /// A copy starting partway into the file: the build reads it shifted
    /// by its offset, so each moment shows the same frame as from the
    /// original, dark before the cut at 1 s and light after.
    @Test func aCopyStartingLaterShowsTheSameFrames() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let url = fixture.directory.appending(path: "cut.mov")
        try await writeCompressedMovie(to: url, segments: [(luma: 40, frames: 24), (luma: 210, frames: 24)])
        let media = MediaClip(
            name: "cut.mov", kind: .video, url: url, duration: seconds(2), frameRate: 24, colorSpace: .rec709, codecName: "H.264"
        )
        let imported = fixture.project.importClip(media, intoTimeline: fixture.timelineID)
        let placed = try #require(imported)
        fixture.project.editClip(placed.clipID, in: fixture.timelineID) { $0.trimStart = self.seconds(0.5); $0.trimEnd = self.seconds(2) }
        let copy = fixture.directory.appending(path: "copy.mov")
        let range = CMTimeRange(start: seconds(0.5), end: seconds(2))
        let offset = try await ViewerCopies.copy(url, range: range, to: copy) { _ in }
        var index = ViewerCopyIndex()
        index.copies[url.standardizedFileURL] = [.init(range: range, url: copy, offset: offset)]
        let viewer = try await CompositionExporter.buildComposedTimeline(
            for: fixture.project, timelineID: fixture.timelineID, forPreview: true, viewerCopies: index
        )
        let plain = try await fixture.build(forPreview: true)
        for moment in [0.25, 0.45, 0.55, 1.2] {
            let fromCopy = try await grayLevel(of: viewer, at: seconds(moment))
            let fromOriginal = try await grayLevel(of: plain, at: seconds(moment))
            #expect(abs(fromCopy - fromOriginal) <= 3, "at \(moment) s")
        }
    }

    /// Copies are made with no setting; a second window's manager only
    /// reads them; playing holds copying back, but an export's `makeAll`
    /// makes them at once; and one no clip uses is deleted.
    @Test func copiesAreMadeAtOnceAndAnExportWaitsForThem() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let placed = try await fixture.addClip(luma: 90, frames: 48, compressed: true)
        let copies = ViewerCopies()
        copies.packageURL = fixture.directory
        // Playing: nothing is copied in the background...
        copies.setPlaying(true)
        copies.update(project: fixture.project)
        #expect(!copies.isSettled)
        // ...but an export makes what is missing, and draws from it.
        var reports: [Double] = []
        let index = try await copies.makeAll(for: fixture.project) { reports.append($0) }
        #expect(!index.isEmpty)
        #expect(copies.isSettled)
        #expect(reports.last == 1)
        #expect(copies.bytesOnDisk > 0)
        #expect(ViewerCopies.bytes(in: fixture.directory) > 0)
        copies.setPlaying(false)

        // A second window's manager on the project only reads them.
        let second = ViewerCopies()
        second.packageURL = fixture.directory
        second.update(project: fixture.project)
        #expect(second.index == copies.index)
        #expect(second.isSettled)

        // A copy no clip uses any more is deleted.
        fixture.project.deleteClip(placed.clipID, in: fixture.timelineID, layer: placed.layerID)
        copies.update(project: fixture.project)
        #expect(copies.index.isEmpty)
        #expect(copies.bytesOnDisk == 0)
        withExtendedLifetime(second) {}
    }

    /// Playing holds the copy under way where it is, and pausing lets it go
    /// on from there: stopped, it started again from its first frame after
    /// each play, and a copy longer than the pauses between plays was
    /// never made (F202).
    @Test func playingHoldsTheCopyUnderWay() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        _ = try await fixture.addClip(luma: 90, frames: 2400, compressed: true)
        let copies = ViewerCopies()
        copies.packageURL = fixture.directory
        copies.update(project: fixture.project)
        try await waitUntil("the copy is under way") { (copies.progressNote?.progress ?? 0) > 0 }
        copies.setPlaying(true)
        let held = try #require(copies.progressNote?.progress)
        try await Task.sleep(for: .milliseconds(500)) // real time: long enough for a copy that went on to finish
        let note = try #require(copies.progressNote, "the copy was stopped")
        #expect(note.progress >= held && note.progress < 1)
        #expect(copies.index.isEmpty)
        copies.setPlaying(false)
        var lowest = 1.0
        try await waitUntil("the copy is made") {
            lowest = min(lowest, copies.progressNote?.progress ?? 1)
            return copies.isSettled
        }
        // Gone on from where it was held, not from the start.
        #expect(lowest >= held)
        #expect(copies.index.copies.count == 1)
    }

    /// The files are looked at in the background after an edit (F240): a
    /// copy deleted outside the app, or of footage changed there, still
    /// goes, and its stretch is wanted again.
    @Test func aCopyChangedOutsideTheAppIsNoticedAfterAnEdit() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        _ = try await fixture.addClip(luma: 90, frames: 24, compressed: true)
        let copies = ViewerCopies()
        copies.packageURL = fixture.directory
        defer { copies.packageURL = nil }
        let original = try #require(fixture.project.clips.first?.url)

        let made = try await copies.makeAll(for: fixture.project)
        let copy = try #require(made.copies.values.first?.first?.url)
        // Nothing is copied again meanwhile.
        copies.setPlaying(true)
        try FileManager.default.removeItem(at: copy)
        fixture.project.name = "Edited"
        copies.update(project: fixture.project)
        try await waitUntil("the missing copy to be noticed") { copies.index.isEmpty }
        #expect(copies.unmade.count == 1)
        #expect(copies.bytesOnDisk == 0)

        let again = try await copies.makeAll(for: fixture.project)
        #expect(!again.isEmpty)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: original.path)
        copies.update(project: fixture.project)
        try await waitUntil("the changed footage to be noticed") { copies.index.isEmpty }
        #expect(copies.unmade.count == 1)
        #expect(ViewerCopies.bytes(in: fixture.directory) < 1000)
    }

    /// Footage replaced at its place, once accepted, is never drawn from
    /// the copy of the file before: the build the edit asks for reads the
    /// index as the edit leaves it.
    @Test func acceptingReplacedFootageDropsItsCopyAtOnce() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        _ = try await fixture.addClip(luma: 90, frames: 24, compressed: true)
        let original = try #require(fixture.project.clips.first?.url)
        fixture.project.clips[0].acceptedStamp = FileStamp(url: original)
        let copies = ViewerCopies()
        copies.packageURL = fixture.directory
        defer { copies.packageURL = nil }
        copies.update(project: fixture.project)
        let made = try await copies.makeAll(for: fixture.project)
        #expect(!made.isEmpty)
        copies.setPlaying(true)

        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: original.path)
        fixture.project.clips[0].acceptedStamp = FileStamp(url: original)
        copies.update(project: fixture.project)
        #expect(copies.index.isEmpty)
        #expect(copies.unmade.count == 1)
    }

    /// The clip the viewer is covered for is copied before those ahead of
    /// it in the project: left to its turn, a long edit opened late in it
    /// was covered until everything before was copied (F197).
    @Test func theClipShownIsCopiedFirst() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        for luma in [60, 90, 120] as [UInt8] { _ = try await fixture.addClip(luma: luma, frames: 24, compressed: true) }
        let wanted = ViewerCopies.stretches(in: fixture.project)
        try #require(wanted.count == 3)
        let last = try #require(wanted.last)
        let copies = ViewerCopies()
        // Held back until what is shown is known.
        copies.setPlaying(true)
        copies.packageURL = fixture.directory
        copies.update(project: fixture.project)
        copies.showing(last.original, at: last.range.start)
        var first: ViewerCopyIndex?
        copies.onIndexChanged = { if first == nil { first = copies.index } }
        copies.setPlaying(false)
        try await waitUntil("a copy is made") { first != nil }
        #expect(first.map { Array($0.copies.keys) } == [last.original])
        // The rest follow.
        try await waitUntil("all are made") { copies.isSettled }
        #expect(copies.index.copies.count == 3)
    }

    /// A copy stops while the disk still has its reserve free, is said to
    /// want room, and isn't started again by every edit, only once there
    /// is room for the whole of it (F182: copies filled the disk, and the
    /// project's saves failed).
    @Test func aCopyTheDiskHasNoRoomForWaitsUntilItHas() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        _ = try await fixture.addClip(luma: 90, frames: 120, compressed: true)
        // Room as the copy starts, none from the next look on.
        let free = FreeSpaceStub([CacheSpace.reserve + 1, CacheSpace.reserve])
        let copies = ViewerCopies()
        copies.freeSpace = { _ in free.next() }
        copies.packageURL = fixture.directory
        copies.update(project: fixture.project)
        try await waitUntil("the copy to stop") { copies.progressNote == nil }
        #expect(copies.isShortOfSpace)
        #expect(copies.index.isEmpty)
        #expect(ViewerCopies.bytes(in: fixture.directory) == 0)
        // Its clips are read from the original, and nothing waits for it.
        #expect(copies.isSettled)

        // An edit with the disk as full starts nothing.
        fixture.project.name = "Edited"
        copies.update(project: fixture.project)
        #expect(copies.progressNote == nil)
        #expect(copies.isShortOfSpace)

        free.set(CacheSpace.reserve * 2)
        copies.update(project: fixture.project)
        #expect(!copies.isShortOfSpace)
        try await waitUntil("the copy to be made") { copies.progressNote == nil }
        #expect(!copies.index.isEmpty)
        copies.packageURL = nil
    }

    /// The index is a file in the package anyone can edit. A record naming
    /// "../../.." as its copy deleted the folder the project is in once
    /// the copy counted as unused; one with times no CMTime holds trapped.
    @Test func anEditedIndexDeletesNothingOutsideItsFolder() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-copies-\(UUID().uuidString)", directoryHint: .isDirectory)
        let package = root.appending(path: "Cut.amv", directoryHint: .isDirectory)
        let folder = ViewerCopies.folder(in: package)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let beside = root.appending(path: "Beside the project.txt")
        try Data("Keep me".utf8).write(to: beside)
        let record = { (file: String, start: Double) in
            #"{"file":"\#(file)","original":"/nonexistent","stamp":{"byteCount":0},"start":\#(start),"end":1,"timescale":600,"offsetValue":0,"offsetTimescale":600}"#
        }
        let index = "[" + [record("../../..", 0), record("..", 0), record("/tmp", 0), record("big.mov", 1e300)].joined(separator: ",") + "]"
        try Data(index.utf8).write(to: folder.appending(path: "index.json"))

        let copies = ViewerCopies()
        copies.packageURL = package
        copies.update(project: .empty)
        #expect(FileManager.default.fileExists(atPath: beside.path))
        #expect(FileManager.default.fileExists(atPath: package.path))
        #expect(copies.index.isEmpty)
    }

    /// A project saved while viewer copies were a setting, turned on,
    /// still opens: the key is taken and ignored.
    @Test func aProjectSavedWithTheOldSettingOpens() async throws {
        let fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let package = fixture.directory.appending(path: "Copies.amv", directoryHint: .isDirectory)
        try await ProjectStore.save(fixture.project, to: package)
        let file = package.appending(path: "project.json")
        var json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        json["makesViewerCopies"] = true
        try JSONSerialization.data(withJSONObject: json).write(to: file)
        let loaded = try await ProjectStore.load(from: package).project
        #expect(loaded.rootTimelineID == fixture.project.rootTimelineID)
    }
}

/// Free bytes as a test says: each of a list in turn, the last one then
/// for good.
final class FreeSpaceStub: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Int64]
    init(_ values: [Int64]) { self.values = values }
    func next() -> Int64 { lock.withLock { values.count > 1 ? values.removeFirst() : values[0] } }
    func set(_ value: Int64) { lock.withLock { values = [value] } }
}
