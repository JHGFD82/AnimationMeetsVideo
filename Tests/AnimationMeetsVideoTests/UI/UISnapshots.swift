import AVFoundation
import CoreMedia
import Foundation
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// Pictures of the editor's views, for checking a UI change by eye. Runs
/// only with `SNAPSHOT_DIR` set (see `SnapshotSupport`), so CI and a
/// plain `swift test` skip it. Add a test here when changing a view that
/// has none.
@MainActor
@Suite(.serialized, .enabled(if: SnapshotSupport.isEnabled))
struct UISnapshots {
    /// The motion designer on two shots over a click song: the first held
    /// by a locked marker on a downbeat and slowed by a dragged marker, the second
    /// retimed by an unlocked marker that is selected; the retimed filmstrip,
    /// the graph's speeds, the locked marker's pin down to its beat, and the bracket
    /// where the first shot's scene starts.
    @Test func motionDesigner() async throws {
        var song = try SnapshotSupport.clickSong(named: "motion-designer-song", seconds: 16)
        let beats = (0..<31).map { MappedBeat(time: CMTime(seconds: 0.25 + Double($0) * 0.5, preferredTimescale: 600), position: $0 % 4 + 1) }
        song.hasAudio = true
        song.beatMap = BeatMap(sections: [BeatSection(kind: .consistent, start: .zero, end: CMTime(value: 16, timescale: 1), isConfirmed: true, beats: beats)])
        let movie = FileManager.default.temporaryDirectory.appending(path: "amv-snapshot-motion-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: movie) }
        try await writeMovie(to: movie, segments: [(90, 24), (200, 24), (120, 24), (230, 24), (100, 24), (180, 24), (140, 24), (240, 24)])
        let footage = MediaClip(
            name: "Skate", kind: .video, url: movie, duration: CMTime(value: 8, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )

        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        project.addMedia(footage)
        project.addMedia(song)
        func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }
        let first = TimelineClip(source: .media(footage.id), startOffset: seconds(1), trimStart: .zero, trimEnd: seconds(3))
        let second = TimelineClip(source: .media(footage.id), startOffset: seconds(6), trimStart: seconds(4), trimEnd: seconds(7))
        var music = TimelineClip(source: .media(song.id), startOffset: .zero, trimStart: .zero, trimEnd: seconds(16))
        music.streams = .audio
        project.timelines[0].layers = [
            // The third isn't opened: it shows faded after them.
            TimelineLayer(customName: nil, kind: .video, clips: [
                first, second, TimelineClip(source: .media(footage.id), startOffset: seconds(9), trimStart: .zero, trimEnd: seconds(4)),
            ]),
            TimelineLayer(customName: nil, kind: .music, clips: [music]),
        ]

        // The first shot's scene starts where its trim does, so its start
        // shows the scene's edge.
        var run = try MotionRun.opening([first.id, second.id], in: timelineID, of: project) { clip in
            clip.id == first.id ? CMTimeRange(start: .zero, end: seconds(3.5)) : nil
        }.get()
        let hitAdded = run.addMarker(toPiece: first.id, atSource: seconds(0.25))
        let hit = try #require(hitAdded)
        run.movePoint(hit, to: seconds(1.25))
        run.setLocked(true, ofPoint: hit)
        let slowAdded = run.addMarker(toPiece: first.id, atSource: seconds(1.25))
        let slow = try #require(slowAdded)
        run.movePoint(slow, to: seconds(3.25))
        let markerAdded = run.addMarker(toPiece: second.id, atSource: seconds(5))
        let marker = try #require(markerAdded)
        run.movePoint(marker, to: seconds(8))
        let session = MotionDesignSession(run: run, project: project, playback: PlaybackModel())
        defer { session.end() }
        session.select(point: marker)
        session.seek(to: 2.25)
        let view = MotionDesignView(session: session)
        let size = CGSize(width: 1240, height: 600)
        // The same, with the first shot's slow marker eased into a quick
        // stretch after it and selected: its two handles on its tangent,
        // the one in reaching further than the one out, and the sidebar's
        // reach sliders and speeds.
        let easedRun: MotionRun = {
            var copy = run
            let quick = copy.addMarker(toPiece: first.id, atSource: seconds(1.5))!
            copy.movePoint(quick, to: seconds(3.4))
            copy.setEase(.easyEase, ofPoint: slow)
            copy.setHandle(.before, ofPoint: slow, to: KeyframeEase(influence: 0.6, speed: 0.3), alone: true)
            copy.setHandle(.after, ofPoint: slow, to: KeyframeEase(influence: 0.4, speed: 0.5), alone: true)
            return copy
        }()
        let easedSession = MotionDesignSession(run: easedRun, project: project, playback: PlaybackModel())
        defer { easedSession.end() }
        easedSession.select(point: slow)
        easedSession.seek(to: 2.25)

        // The first pass asks for the thumbnails and the waveform.
        try SnapshotSupport.render(view, "motion-designer", size: size)
        _ = WaveformCache.shared.waveform(for: try #require(song.url))
        try await Task.sleep(for: .milliseconds(1500)) // real time: lets the thumbnails and waveform asked for arrive before the picture, which is for looking, not a check
        // Two songs: a second Music layer above with a song from 3 s to 6 s,
        // which leads there, its lane full and the first's dimmed beneath.
        var twoSongs = project
        var chorus = TimelineClip(source: .media(song.id), startOffset: seconds(3), trimStart: seconds(8), trimEnd: seconds(11))
        chorus.streams = .audio
        let musicIndex = try #require(twoSongs.timelines[0].layers.firstIndex { $0.kind == .music })
        twoSongs.timelines[0].layers.insert(TimelineLayer(customName: "Chorus", kind: .music, clips: [chorus]), at: musicIndex)
        let twoSession = MotionDesignSession(run: run, project: twoSongs, playback: PlaybackModel())
        defer { twoSession.end() }
        twoSession.select(point: hit)
        twoSession.seek(to: 2.25)

        // The monitor is the editor's player, which has nothing to show
        // here: no editor builds it.
        try SnapshotSupport.render(view, "motion-designer", size: size)
        try SnapshotSupport.render(MotionDesignView(session: easedSession), "motion-designer-ease", size: size)
        try SnapshotSupport.render(MotionDesignView(session: twoSession), "motion-designer-two-songs", size: size)
        // The first shot's first frame selected, its one handle pulled out
        // into the clip, and the sidebar's edge controls.
        let edgeSession = MotionDesignSession(run: run, project: project, playback: PlaybackModel())
        defer { edgeSession.end() }
        edgeSession.select(point: edgeSession.run.pieces[0].map.points[0].id)
        edgeSession.perform("Shape Ease Out") { $0.setHandle(.after, ofPoint: edgeSession.selectedPointID!, to: KeyframeEase(influence: 0.5, speed: 0.2)) }
        edgeSession.seek(to: 2.25)
        try SnapshotSupport.render(MotionDesignView(session: edgeSession), "motion-designer-edge", size: size)
        // Locked and unlocked interior markers and a locked edge marker.
        var lockRun = try MotionRun.opening([first.id, second.id], in: timelineID, of: project) { clip in
            clip.id == first.id ? CMTimeRange(start: .zero, end: seconds(3)) : nil
        }.get()
        lockRun.setLocked(true, ofPoint: lockRun.pieces[0].map.points[0].id)
        let lockMarker = lockRun.addMarker(toPiece: first.id, atSource: seconds(1))!
        lockRun.setLocked(true, ofPoint: lockMarker)
        _ = lockRun.addMarker(toPiece: first.id, atSource: seconds(2))
        let lockSession = MotionDesignSession(run: lockRun, project: project, playback: PlaybackModel())
        defer { lockSession.end() }
        lockSession.select(point: lockRun.pieces[0].map.points[0].id)
        try SnapshotSupport.render(MotionDesignView(session: lockSession), "motion-designer-locks", size: size)
        // The first shot, held by a locked marker: the notice saying why.
        session.select(point: nil)
        session.selectedPieceID = first.id
        session.explainHeldPiece()
        try SnapshotSupport.render(MotionDesignView(session: session), "motion-designer-held", size: size)
    }

    /// The beat match panel at each step: choosing, drawing sections,
    /// marking, a filled section with a beat selected, and started over on
    /// a song that had beats.
    @Test func beatMatchSteps() async throws {
        let song = try SnapshotSupport.clickSong(named: "beat-match-song")
        let session = BeatMatchSession(asset: song, url: try #require(song.url))
        defer { session.end() }
        try await waitUntil("the song's sound to load", every: .milliseconds(50)) { session.audio != nil }
        let size = CGSize(width: 1300, height: 520)
        func render(_ name: String) throws {
            try SnapshotSupport.render(BeatMatchView(session: session), name, size: size)
        }

        try render("beat-match-1-choose")
        session.chooseSections()
        session.drawSection(from: 0, to: 18, snap: 0)
        session.drawSection(from: 18, to: 22, snap: 0)
        session.drawSection(from: 22, to: 40, snap: 0)
        try render("beat-match-2-draw")
        session.finishDrawing()
        try render("beat-match-3-mark")
        // Placed by ear a little late, so the fill snaps it.
        session.addBeat(at: 8.256, position: 1)
        try await waitUntil("a provisional tempo", every: .milliseconds(50)) { session.provisionalTempo != nil }
        try render("beat-match-3-anchor")
        session.addBeat(at: 16.25, position: 1)
        session.fillSelected()
        try await waitUntil("the fill", every: .milliseconds(50)) { !session.isFilling }
        session.selectBeat(step: 1)
        try render("beat-match-4-filled")
        // The anchor the fill snapped: how far, and Undo Snap.
        session.selectedBeat = session.map.sections[0].beats.first { $0.heardTime != nil }?.time
        try SnapshotSupport.render(BeatMatchView(session: session), "beat-match-4-snapped", size: CGSize(width: 1300, height: 900))

        // Started over on a song that had beats: Remove Beats.
        var matched = song
        matched.beatMap = session.map
        let again = BeatMatchSession(asset: matched, url: try #require(song.url))
        defer { again.end() }
        let library = BeatLibrary(folder: FileManager.default.temporaryDirectory.appending(path: "amv-beats-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: library.folder) }
        let audio = try #require(song.url)
        try library.save(session.map, title: song.name, audio: audio, digest: BeatLibrary.digest(of: audio), duration: song.duration.seconds)
        let known = BeatMatchSession(asset: song, url: audio, library: library)
        defer { known.end() }
        try await waitUntil("the saved song and its sound", every: .milliseconds(50)) { known.savedSong != nil && known.audio != nil }
        try SnapshotSupport.render(BeatMatchView(session: known), "beat-match-1-saved", size: size)
        known.chooseNoBeat()
        try SnapshotSupport.render(BeatMatchView(session: known), "beat-match-6-no-beat", size: size)
        again.startOver()
        try SnapshotSupport.render(BeatMatchView(session: again), "beat-match-5-remove", size: size)
    }

    /// Beat Match in its card along the bottom of the editor, which is
    /// dimmed behind it with the viewer still in sight.
    @Test func beatMatchCard() async throws {
        let song = try SnapshotSupport.clickSong(named: "beat-match-card-song")
        var project = EditingProject.empty
        project.clips = [song]
        project.putOnMusicLayer([song.id])
        let session = BeatMatchSession(asset: song, url: try #require(song.url))
        defer { session.end() }
        try await waitUntil("the song's sound to load", every: .milliseconds(50)) { session.audio != nil }
        let card = DraftCard(
            title: "Beat Match: \(song.name)", name: "Beat Match", defaultHeight: 420, minimumHeight: 340,
            heightKey: "beatMatchCardSnapshotHeight",
            undo: DraftUndo(manager: session.undoManager, canUndo: { false }, canRedo: { false }, undo: {}, redo: {}),
            content: BeatMatchView(session: session),
            exits: AnyView(BeatMatchFooter(session: session, onConfirm: {}, onCancel: {})), onClose: {}
        )
        defer { card.end() }
        let editor = EditorView(
            project: .constant(project), history: ProjectHistory(project: project), analysis: AssetAnalysis(),
            replacement: MediaReplacementController(), packageURL: nil
        )
        .overlay { DraftCardStage(card: card) }
        try SnapshotSupport.render(editor, "beat-match-card", size: CGSize(width: 1500, height: 900))
    }

    /// A nested timeline used twice, with the project's music: the song
    /// running on from before its start, dimmed past its end, and the menu
    /// picking which use it lines up with.
    @Test func projectMusic() async throws {
        var song = try SnapshotSupport.clickSong(named: "project-music-song", seconds: 16)
        song.hasAudio = true
        func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }
        var project = EditingProject.empty
        project.addMedia(song)
        let part = project.addTimeline(name: "Verse", frameSize: CGSize(width: 1920, height: 1080), frameRate: 24, colorSpace: .rec709)
        let shape = TimelineClip(source: .graphic, startOffset: .zero, trimStart: .zero, trimEnd: seconds(5))
        project.timelines[1].layers = [TimelineLayer(customName: nil, clips: [shape])]
        var music = TimelineClip(source: .media(song.id), startOffset: .zero, trimStart: .zero, trimEnd: seconds(16))
        music.streams = .audio
        let uses = [3.0, 10.0].map { TimelineClip(source: .timeline(part), startOffset: seconds($0), trimStart: .zero, trimEnd: seconds(5)) }
        project.timelines[0].layers = [
            TimelineLayer(customName: nil, clips: uses),
            TimelineLayer(customName: nil, kind: .music, clips: [music]),
        ]
        let surface = TimelineEditorSurface(
            project: .constant(project), timelineID: part, selection: .constant(nil),
            playback: PlaybackModel(), analysis: AssetAnalysis()
        )
        .environment(ProjectState(project))
        .environment(RenderScheduler()).environment(MediaImports()).environment(BeatMatchController()).environment(MotionDesignController())
        .environment(BrowserSkim()).environment(SceneSplitter()).environment(UsesFinder())
        try SnapshotSupport.render(surface, "project-music", size: CGSize(width: 1500, height: 900))
    }

    /// The scene splitter on the last three shots of a four-shot movie,
    /// the second of them split by hand: two scenes picked, the marker in
    /// the second and the pointer skimming the next; then with the
    /// sensitivity slider being dragged, which shows the extra cut it
    /// would find before it is let go.
    @Test func sceneSplitter() async throws {
        let movie = FileManager.default.temporaryDirectory.appending(path: "amv-snapshot-splitter-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: movie) }
        try await writeMovie(to: movie, segments: [(90, 24), (200, 24), (120, 24), (230, 24)])
        var footage = MediaClip(
            name: "Skate.mov", kind: .video, url: movie, duration: CMTime(value: 4, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        footage.sceneEdits.manualCuts = [CMTime(value: 60, timescale: 24)]
        var scores = [UInt8](repeating: 2, count: 96)
        scores[0] = 0
        for frame in [24, 48, 72] { scores[frame] = 200 }
        // A small change, a cut only at a high sensitivity.
        scores[84] = 14
        let track = ChangeScoreTrack(timescale: 24, times: (0..<96).map(Int64.init), scores: scores)
        var project = EditingProject.empty
        project.addMedia(footage)

        let splitter = SceneSplitter()
        splitter.sceneTracks = { [footage.id: track] }
        splitter.update(project: project)
        splitter.openForPreview(SceneSplitter.Focus(assetID: footage.id, start: CMTime(value: 1, timescale: 1), end: CMTime(value: 4, timescale: 1)))
        defer { splitter.skim.end() }
        // Scenes 3 and 4 picked, the marker in 4, the pointer skimming 5.
        splitter.click(atSeconds: 1.2)
        splitter.click(atSeconds: 1.75, modifiers: .shift)
        splitter.hover(atSeconds: 2.4)
        let size = CGSize(width: 680, height: 600)
        // The strip's pictures load in the background.
        try await SnapshotSupport.render(SceneSplitterView(splitter: splitter), "scene-splitter", size: size, settle: .seconds(2))
        // In its popover, out of a browser along the left, over a viewer.
        let stage = CGSize(width: 1000, height: 700)
        let browser = CGRect(x: 0, y: 40, width: 260, height: 560)
        try await SnapshotSupport.render(
            ZStack(alignment: .topLeading) {
                Design.viewerSurround
                Design.Surface.raised.color.frame(width: browser.width, height: browser.height).offset(y: browser.minY)
                WindowPopover(title: "Scene Splitter", anchor: browser, edge: .trailing, size: CGSize(width: 680, height: 600), stage: stage, onClose: {}) {
                    SceneSplitterView(splitter: splitter)
                }
            }
            .preferredColorScheme(.dark),
            "scene-splitter-popover", size: stage, settle: .seconds(1)
        )
        // Moved and made as small as it goes: no arrow, and its controls fit.
        try await SnapshotSupport.render(
            ZStack(alignment: .topLeading) {
                Design.viewerSurround
                WindowPopover(
                    title: "Scene Splitter", anchor: browser, edge: .trailing, size: CGSize(width: 680, height: 600), stage: stage, onClose: {},
                    place: CGRect(x: 420, y: 200, width: 520, height: 452), onPlace: { _, _ in }
                ) {
                    SceneSplitterView(splitter: splitter)
                }
            }
            .preferredColorScheme(.dark),
            "scene-splitter-least", size: stage, settle: .seconds(1)
        )
        splitter.drag(sensitivity: 0.95)
        try SnapshotSupport.render(SceneSplitterView(splitter: splitter), "scene-splitter-sensitivity", size: size)
        // Made larger, the picture takes the room and the strip stays at
        // the bottom.
        try SnapshotSupport.render(SceneSplitterView(splitter: splitter), "scene-splitter-large", size: CGSize(width: 960, height: 800))
    }

    /// The whole editor with a song on a Music layer.
    @Test func editor() throws {
        let song = try SnapshotSupport.clickSong(named: "editor-song")
        var project = EditingProject.empty
        project.clips = [song]
        project.putOnMusicLayer([song.id])
        let editor = EditorView(
            project: .constant(project), history: ProjectHistory(project: project), analysis: AssetAnalysis(),
            replacement: MediaReplacementController(), packageURL: nil
        )
        try SnapshotSupport.render(editor, "editor", size: CGSize(width: 1500, height: 900))
    }

    /// The timeline at its closest zoom, scrolled, with the playhead on
    /// the frame a clip starts on: the playhead, the ruler's tick for 1:02,
    /// the frame grid and the clip's start are one line. With scroll bars
    /// set to always show, the video area's is in view at the right, its
    /// two layers being more than fit, and the line is still one.
    @Test func timelinePlayheadZoomedIn() async throws {
        var project = EditingProject.empty
        let start = CMTimeMultiply(project.timelines[0].frameDuration, multiplier: 26)
        let clip = TimelineClip(source: .adjustment, startOffset: start, trimStart: .zero, trimEnd: CMTime(value: 4, timescale: 1))
        project.timelines[0].layers = [TimelineLayer(customName: nil, kind: .video, clips: [clip]), TimelineLayer(customName: nil, kind: .video, clips: [])]
        let memory = TimelineViewMemory()
        memory.update(project.rootTimelineID) {
            $0.time = start
            $0.zoomedPixelsPerSecond = 100_000
            $0.scrollX = 1700
        }
        let surface = TimelineEditorSurface(
            project: .constant(project), timelineID: project.rootTimelineID, selection: .constant(nil),
            playback: PlaybackModel(), analysis: AssetAnalysis()
        )
        .environment(\.timelineViewMemory, memory)
        .environment(ProjectState(project))
        .environment(RenderScheduler()).environment(MediaImports()).environment(BeatMatchController()).environment(MotionDesignController())
        .environment(BrowserSkim()).environment(SceneSplitter()).environment(UsesFinder())
        try await SnapshotSupport.render(
            surface, "timeline-playhead-zoomed-in", size: CGSize(width: 1500, height: 900), settle: .seconds(1)
        )
    }

    /// The editor of a new project with no media: the Assets tab offers
    /// Import Media… and the viewer says how to begin.
    @Test func emptyEditor() throws {
        let project = EditingProject.empty
        let editor = EditorView(
            project: .constant(project), history: ProjectHistory(project: project), analysis: AssetAnalysis(),
            replacement: MediaReplacementController(), packageURL: nil
        )
        try SnapshotSupport.render(editor, "empty-editor", size: CGSize(width: 1500, height: 900))
    }

    /// Over the Clips list: one file missing and two changed on disk, each
    /// with the button that deals with them.
    @Test func mediaProblemsBar() throws {
        let controller = MediaReplacementController()
        controller.markMissing([UUID()])
        controller.markChanged([UUID(), UUID()])
        let context = MediaReplacementController.Context(project: .constant(.empty), analysis: AssetAnalysis(), packageURL: nil)
        try SnapshotSupport.render(
            MediaProblemsBar(controller: controller, context: context)
                .frame(width: 300)
                .background(Design.Surface.base.color)
                .preferredColorScheme(.dark),
            "media-problems-bar", size: CGSize(width: 300, height: 70)
        )
    }

    /// The sync dialog for a sound file whose original left no reference,
    /// so it asks, with the warning that a replacement can't be undone.
    @Test func replaceMediaSheet() async throws {
        let original = try AudioMixSupport.tone(seconds: 2)
        let candidate = try AudioMixSupport.tone(frequency: 330, seconds: 2)
        defer {
            try? FileManager.default.removeItem(at: original)
            try? FileManager.default.removeItem(at: candidate)
        }
        var asset = try await MediaImporter.importClip(at: original, packageURL: nil)
        asset.name = "Opening Theme"
        let used = [CMTimeRange(start: .zero, duration: CMTime(seconds: 1, preferredTimescale: 600))]
        let analysis = try await MediaReplacer.analyze(
            candidate: candidate, replacing: asset, reference: nil,
            originalScores: .failure(.notCaptured), usedRanges: used, packageURL: nil
        )
        let session = ReplacementSession(asset: asset, candidate: candidate, isReview: false)
        session.offset = analysis.proposedOffset
        session.phase = .ready(analysis)
        try SnapshotSupport.render(
            ReplaceMediaSheet(session: session, controller: MediaReplacementController())
                .background(Design.Surface.floating.color)
                .preferredColorScheme(.dark),
            "replace-media-sheet", size: CGSize(width: 560, height: 640)
        )
    }

    /// The start sheet with three recent projects, two of one name in
    /// different folders.
    @Test func projectStart() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let recents = [
            home.appendingPathComponent("Movies/Music Video.amv"),
            home.appendingPathComponent("Movies/Tests/Music Video.amv"),
            URL(fileURLWithPath: "/Volumes/Projects/Trailer.amv"),
        ]
        try SnapshotSupport.render(
            ProjectStartView(recents: recents, onNew: {}, onOpen: {}),
            "project-start", size: CGSize(width: 560, height: 470)
        )
    }

    /// The loading screen over a window: before the project file is read,
    /// partway through its media, with a name too long for its line, and
    /// waiting for the first picture.
    @Test func projectLoading() async throws {
        for (suffix, name, step, read, count) in [
            ("start", "Music Video", ProjectOpening.Step.reading, 0, 0),
            ("media", "Music Video", .reading, 37, 120),
            ("long-name", "Spring Season Opening, Third Cut With The Director\u{2019}s Notes", .reading, 1, 1),
            ("drawing", "Music Video", .drawing, 120, 120),
        ] {
            try await SnapshotSupport.render(
                ProjectLoadingView(name: name, step: step, filesRead: read, fileCount: count)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Design.Surface.base.color)
                    .preferredColorScheme(.dark),
                "project-loading-\(suffix)", size: CGSize(width: 1100, height: 700), settle: .seconds(1)
            )
        }
    }

    /// The Effects Library's transitions, the Audio ones last.
    @Test func transitionsPanel() async throws {
        // The kinds are drawn off the main actor.
        try await SnapshotSupport.render(
            TransitionsPanel().preferredColorScheme(.dark),
            "transitions-panel", size: CGSize(width: 280, height: 1300), settle: .seconds(5)
        )
    }

    /// Timeline Settings for a timeline that dithers, with a teal preview
    /// background.
    @Test func timelineSettings() async throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        project.updateTimeline(timelineID) { $0.previewBackground = [0.1, 0.5, 0.55] }
        project.updateTimeline(timelineID) { $0.dithers = true }
        try await SnapshotSupport.render(
            TimelineSettingsSheet(mode: .edit(timelineID), project: .constant(project), isPresented: .constant(true))
                .preferredColorScheme(.dark),
            "timeline-settings", size: CGSize(width: 520, height: 640), settle: .milliseconds(200)
        )
    }

    /// The Timelines tab: Main embeds Chorus, which embeds Logo; Outtakes
    /// is embedded nowhere. Main is the one open.
    @Test func timelinesList() throws {
        var project = EditingProject.empty
        let size = CGSize(width: 1920, height: 1080)
        let chorus = project.addTimeline(name: "Chorus", frameSize: size, frameRate: 24, colorSpace: .rec709)
        let logo = project.addTimeline(name: "Logo", frameSize: size, frameRate: 24, colorSpace: .rec709)
        _ = project.addTimeline(name: "Outtakes", frameSize: size, frameRate: 24, colorSpace: .rec709)
        let still = MediaClip(
            name: "Clip", kind: .video, url: nil, duration: CMTime(seconds: 5, preferredTimescale: 600),
            frameRate: 24, colorSpace: .rec709, codecName: "Stub"
        )
        _ = project.importClip(still, intoTimeline: logo)
        _ = project.importClip(still, intoTimeline: chorus)
        _ = project.embedTimeline(logo, intoTimeline: chorus)
        _ = project.embedTimeline(chorus, intoTimeline: project.rootTimelineID)
        let defaults = try #require(UserDefaults(suiteName: "amv-snapshot-timelines-tree"))
        defaults.set(TimelinesLayout.tree.rawValue, forKey: Preferences.timelinesLayout)
        try SnapshotSupport.render(
            TimelinesList(project: project, activeTimelineID: project.rootTimelineID, onOpen: { _ in }, onEmbed: { _, _ in }, onDuplicate: { _ in })
                .defaultAppStorage(defaults)
                .frame(width: 260, height: 260)
                .background(Design.Surface.base.color)
                .preferredColorScheme(.dark),
            "timelines-list", size: CGSize(width: 260, height: 260)
        )
    }

    /// Find All on a clip used three times: twice on Main, on two layers,
    /// and once as the input of a matte on a timeline of its own.
    @Test func usesFinder() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let shot = MediaClip(
            name: "Beach.mov", kind: .video, url: nil, duration: CMTime(seconds: 5, preferredTimescale: 600),
            frameRate: 24, colorSpace: .rec709, codecName: "Stub"
        )
        _ = project.importClip(shot, intoTimeline: main)
        _ = project.addPieces(
            [MediaPiece(assetID: shot.id, start: .zero, end: CMTime(seconds: 2, preferredTimescale: 600))],
            intoTimeline: main, at: CMTime(seconds: 7, preferredTimescale: 600)
        )
        let titles = project.addTimeline(name: "Titles", frameSize: CGSize(width: 1920, height: 1080), frameRate: 24, colorSpace: .rec709)
        let card = MediaClip(
            name: "Card", kind: .video, url: nil, duration: CMTime(seconds: 3, preferredTimescale: 600),
            frameRate: 24, colorSpace: .rec709, codecName: "Stub"
        )
        let imported = project.importClip(card, intoTimeline: titles)
        let placed = try #require(imported)
        var matte = Effect(kind: .matte)
        matte.input = EffectInput(source: .asset(shot.id))
        project.editClip(placed.clipID, in: titles) { $0.effects = [matte] }
        let finder = UsesFinder()
        finder.update(project: project)
        finder.showWithoutPanel([UsesFinder.Query(item: .media(shot.id), range: nil, name: shot.name)])
        try SnapshotSupport.render(UsesFinderView(finder: finder), "uses-finder", size: CGSize(width: 620, height: 260))
    }

    /// Layer headers with masks: one that only masks, one cut by it, one
    /// Also Shown that blends, and one whose mask has no clip at the
    /// playhead (docs/layer-masks.md).
    @Test func layerMaskHeaders() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.updateTimeline(t) { $0.layers = [] }
        for _ in 0..<4 { project.addShapeLayer(.solid, to: t) }
        let ids = project.timelines[0].layers.map(\.id)
        project.setMaskSource(.above, ofLayer: ids[1], in: t)
        project.setMaskSource(.layer(ids[2]), ofLayer: ids[3], in: t)
        project.setShowsAsMask(true, ofLayer: ids[2], in: t)
        project.editClip(project.timelines[0].layers[2].clips[0].id, in: t) { clip in
            clip.effects.append(Effect(kind: .blending))
            clip.startOffset = CMTime(value: 1, timescale: 1)
        }
        let timeline = project.timelines[0]
        let rows = VStack(spacing: 0) {
            ForEach(Array(timeline.layers.enumerated()), id: \.element.id) { index, layer in
                LayerHeaderRow(
                    number: index + 1, layer: layer, displayName: project.displayName(of: layer, in: timeline),
                    height: 40, canMoveUp: true, canMoveDown: true,
                    isExpanded: nil, onToggleExpanded: {},
                    isAudioExpanded: nil, onToggleAudio: {}, onDetachAudio: {},
                    isChannelsExpanded: nil, onToggleChannels: {},
                    onRename: { _ in }, onMove: { _ in },
                    onDragChanged: { _ in }, onDragEnded: { _ in }, onDragCancelled: {},
                    isSelected: false, onSelect: {}, onDelete: {},
                    masks: LayerMaskSummary(of: layer, in: timeline, project: project), playhead: PlayheadState()
                )
            }
        }
        try SnapshotSupport.render(rows.background(Design.Surface.base.color), "layer-mask-headers", size: CGSize(width: 200, height: 170))
    }

    /// Music layers' headers with the vocals' switch: heard, and taken out.
    @Test func musicLayerHeaders() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.updateTimeline(t) { $0.layers = [TimelineLayer(customName: "Opening song", kind: .music, clips: []), TimelineLayer(customName: "Finale", kind: .music, clips: [])] }
        project.setVocalsRemoved(true, ofLayer: project.timelines[0].layers[1].id, in: t)
        let timeline = project.timelines[0]
        let rows = VStack(spacing: 0) {
            ForEach(Array(timeline.layers.enumerated()), id: \.element.id) { index, layer in
                LayerHeaderRow(
                    number: index + 1, layer: layer, displayName: project.displayName(of: layer, in: timeline),
                    height: 40, canMoveUp: true, canMoveDown: true,
                    isExpanded: false, onToggleExpanded: {},
                    isAudioExpanded: nil, onToggleAudio: {}, onDetachAudio: {},
                    isChannelsExpanded: false, onToggleChannels: {},
                    onRename: { _ in }, onMove: { _ in },
                    onDragChanged: { _ in }, onDragEnded: { _ in }, onDragCancelled: {},
                    isSelected: false, onSelect: {}, onDelete: {}
                )
            }
        }
        try SnapshotSupport.render(rows.background(Design.Surface.base.color), "music-layer-headers", size: CGSize(width: 200, height: 90))
    }

    /// Songs marked where they are sung, at three layer heights: one
    /// trimmed into, one selected, to be corrected, and one with nothing sung.
    @Test func sungMarks() async throws {
        let sung = URL(filePath: "/nonexistent/sung.wav"), unsung = URL(filePath: "/nonexistent/unsung.wav")
        let envelope = (0..<Int(60 * Waveform.peaksPerSecond)).map { Float(abs(sin(Double($0) / Waveform.peaksPerSecond / 2.3))) }
        let songs = [("Opening song", sung, [2.0...9, 11...12.5, 20...28]), ("Theme", unsung, [])].map { name, url, ranges in
            WaveformCache.shared.store(Waveform(peaks: envelope), for: url, readIn: WaveformCache.shared.generation)
            SungRangesCache.shared.store(SungRanges(ranges), for: url)
            return MediaClip(
                name: name, kind: .audio, url: url, duration: CMTime(value: 60, timescale: 1),
                frameRate: 0, colorSpace: .rec709, codecName: "WAV"
            )
        }
        func row(_ height: CGFloat) -> some View {
            ZStack(alignment: .topLeading) {
                ForEach([(0, 0.0, 0.0, false), (0, 4.6, 8.0, true), (1, 9.2, 0.0, false)], id: \.1) { song, start, trim, selected in
                    let clip = TimelineClip(
                        source: .media(songs[song].id), startOffset: CMTime(seconds: start, preferredTimescale: 600),
                        trimStart: CMTime(seconds: trim, preferredTimescale: 600), trimEnd: CMTime(seconds: trim + 4.5, preferredTimescale: 600)
                    )
                    let model: ClipBlockModel = {
                        var model = ClipBlockModel.sample(
                            clip, info: .media(songs[song]), color: Design.ClipTone.music.color, selected: selected, height: height, showsVolumeLine: true
                        )
                        model.showsWaveform = true
                        model.marksSinging = true
                        return model
                    }()
                    ClipBlockView(model: model, handlers: LiveClipHandlers(ClipBlockHandlers.inert()))
                }
            }
            .frame(width: 700, height: height, alignment: .topLeading)
        }
        let rows = VStack(spacing: 8) { row(24); row(40); row(100) }.padding(8)
        try await SnapshotSupport.render(
            rows.background(Design.Surface.sunken.color).preferredColorScheme(.dark), "sung-marks", size: CGSize(width: 716, height: 200),
            settle: .seconds(1)
        )
    }

    /// The Export window: ready, with pasted changes still blocking it,
    /// after a WAV Mix export with what mastering did, after two timelines'
    /// exports ended, each row naming its timeline, with a short queue,
    /// and with a queue longer than the window, which scrolls between the
    /// title and the actions.
    /// The track area zoomed in to 20 points a frame at 24 fps, over three
    /// beats at 123 bpm: the first on a frame, the other two between
    /// frames, each line on the frame a cut on it goes to, washed over to
    /// the beat, and its triangle upright there. A clip's edge sits on the second beat's frame: the one before it,
    /// though the next is nearer.
    @Test func timelineFrameGrid() throws {
        let rulerHeight: CGFloat = 30, height: CGFloat = 200, width: CGFloat = 640
        let viewport = TimelineViewport(
            durationSeconds: 10, frameRate: 24, width: width, requestedPixelsPerSecond: 24 * 20, requestedScrollX: 0
        )
        let beat = 60.0 / 123
        let markers = (0..<3).map { index in
            BeatMarker(time: CMTime(seconds: 0.125 + Double(index) * beat, preferredTimescale: 48000), position: index + 1)
        }
        let edgeX = viewport.x(atSeconds: 14.0 / 24)
        try SnapshotSupport.render(
            ZStack(alignment: .topLeading) {
                Design.Surface.sunken.color
                TimelineRuler(duration: CMTime(seconds: 10, preferredTimescale: 600), frameRate: 24, viewport: viewport)
                    .frame(width: width, height: rulerHeight)
                Design.musicLink.opacity(0.55)
                    .frame(width: edgeX, height: 44)
                    .offset(y: rulerHeight + 60)
                FrameGridOverlay(frameRate: 24, markers: markers, framing: BeatFraming(), viewport: viewport, rulerHeight: rulerHeight, height: height)
                BeatMarkerOverlay(markers: markers, framing: BeatFraming(), frameRate: 24, viewport: viewport, rulerHeight: rulerHeight, height: height)
            }
            .frame(width: width, height: height, alignment: .topLeading)
            .preferredColorScheme(.dark),
            "timeline-frame-grid", size: CGSize(width: width, height: height)
        )
    }

    @Test func exportWindow() throws {
        let blocked = ExportWindow()
        blocked.timelineName = "Main"
        blocked.pasteChangeCount = 2
        try SnapshotSupport.render(ExportView(export: blocked), "export-window-blocked", size: CGSize(width: 460, height: 380))
        // ProRes 4444, where Keep Transparency can be chosen.
        let alpha = ExportWindow()
        alpha.timelineName = "Main"
        alpha.format = .proRes4444
        try SnapshotSupport.render(ExportView(export: alpha), "export-window-4444", size: CGSize(width: 460, height: 380))
        let finished = ExportWindow()
        finished.timelineName = "Main"
        finished.format = .wavMix
        finished.showOutcomeWithoutRunning(.finished(
            url: URL(filePath: "/tmp/Trailer.wav"),
            report: "The mix measured −19.2 LUFS and was raised 5.2 dB to −14 LUFS."
        ))
        try SnapshotSupport.render(ExportView(export: finished), "export-window-finished", size: CGSize(width: 460, height: 420))

        // Three exports back to back: each row names its timeline.
        let outcomes = ExportWindow()
        outcomes.timelineName = "Main"
        outcomes.showOutcomesWithoutRunning([
            ExportWindow.Ended(timelineName: "Main", outcome: .finished(url: URL(filePath: "/tmp/Trailer.mov"), report: nil)),
            ExportWindow.Ended(timelineName: "Teaser", outcome: .failed("The disk is full.")),
            ExportWindow.Ended(timelineName: "Main", outcome: .stopped(url: URL(filePath: "/tmp/Trailer.wav"))),
        ])
        try SnapshotSupport.render(ExportView(export: outcomes), "export-window-outcomes", size: CGSize(width: 460, height: 520))

        // Main exporting, with two more timelines queued behind it.
        let project = EditingProject.empty
        func job(_ name: String, _ format: ExportFormat, _ file: String) -> ExportWindow.Job {
            ExportWindow.Job(
                project: project, timelineID: project.rootTimelineID, timelineName: name, format: format,
                loudness: .asMixed, audioTracks: .mix, destination: URL(filePath: "/tmp/\(file)")
            )
        }
        let queued = ExportWindow()
        queued.timelineName = "Teaser"
        queued.showQueueWithoutRunning(
            current: job("Main", .proRes422, "Trailer.mov"),
            progress: 0.42,
            queue: [job("Teaser", .proRes4444, "Trailer Teaser.mov"), job("Main", .wavMix, "Trailer.wav")]
        )
        try SnapshotSupport.render(ExportView(export: queued), "export-window-queue", size: CGSize(width: 460, height: 520))

        // A queue longer than the window: the content scrolls, the actions stay.
        let long = ExportWindow()
        long.timelineName = "Main"
        long.showQueueWithoutRunning(
            current: job("Main", .proRes422, "Trailer.mov"), progress: 0.42,
            queue: (1...12).map { job("Main", .wavMix, "Trailer \($0).wav") }
        )
        try SnapshotSupport.render(ExportView(export: long), "export-window-long-queue", size: CGSize(width: 460, height: 560))
    }

    /// The Assets tab: a video under its name as five scenes (the fourth
    /// set by hand), the second and third underlined where Main uses them,
    /// then a song as one clip, a thumbnail each, side by side as many to
    /// a row as fit.
    @Test func clipsTab() async throws {
        let movie = FileManager.default.temporaryDirectory.appending(path: "amv-snapshot-clips-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: movie) }
        try await writeMovie(to: movie, segments: [(90, 24), (200, 24), (120, 24), (230, 24)])
        var footage = MediaClip(
            name: "Skate.mov", kind: .video, url: movie, duration: CMTime(value: 4, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        footage.sceneEdits.manualCuts = [CMTime(value: 60, timescale: 24)]
        var scores = [UInt8](repeating: 2, count: 96)
        scores[0] = 0
        for frame in [24, 48, 72] { scores[frame] = 200 }
        let track = ChangeScoreTrack(timescale: 24, times: (0..<96).map(Int64.init), scores: scores)
        let song = try SnapshotSupport.clickSong(named: "clips-tab-song")
        // Shot on a phone held upright: stored 128×72, turned to stand
        // 72×128, so its thumbnail is narrow.
        let upright = FileManager.default.temporaryDirectory.appending(path: "amv-snapshot-upright-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: upright) }
        try await writeMovie(to: upright, segments: [(150, 24)], transform: CGAffineTransform(rotationAngle: .pi / 2))
        let phone = MediaClip(
            name: "Phone.mov", kind: .video, url: upright, duration: CMTime(value: 1, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        var project = EditingProject.empty
        project.addMedia(footage)
        project.addMedia(phone)
        project.addMedia(song)
        _ = project.addPieces(
            [MediaPiece(assetID: footage.id, start: CMTime(value: 30, timescale: 24), end: CMTime(value: 54, timescale: 24))],
            intoTimeline: project.rootTimelineID
        )
        let access = ProjectAccess()
        access.value = project
        let analysis = AssetAnalysis()
        // Scores are kept only with the file they were read from.
        let stamp = try #require(FileStamp(url: movie))
        analysis.reset(tracks: [footage.id: track], sources: AnalysisSources(scores: [footage.id: stamp]))

        let defaults = try #require(UserDefaults(suiteName: "amv-snapshot-clips-tab"))
        defaults.set(ThumbnailInterval.all.rawValue, forKey: Preferences.thumbnailInterval)
        defaults.set(ThumbnailSize.small.rawValue, forKey: Preferences.thumbnailSize)
        let size = CGSize(width: 300, height: 520)
        try await SnapshotSupport.render(
            ClipsTab(
                access: access, activeTimelineID: project.rootTimelineID, selection: .constant(nil), analysis: analysis,
                replacement: MediaReplacementController(), packageURL: nil, revealing: .constant(nil), onImport: {}
            )
            .defaultAppStorage(defaults)
            .frame(width: size.width, height: size.height)
            .background(Design.Surface.base.color)
            .preferredColorScheme(.dark),
            "clips-tab", size: size, settle: .seconds(2)
        )
    }

    /// Files under their series and seasons, the first season closed, with
    /// the series' opening and ending apart from them, the endings closed.
    @Test func clipsTabSeries() async throws {
        var project = EditingProject.empty
        let opening = UUID(), ending = UUID()
        for (season, episode) in [(1, 1), (1, 2), (2, 1)] {
            var song = try SnapshotSupport.clickSong(named: "clips-tab-series-\(season)\(episode)", seconds: 4)
            song.info = MediaInfo(series: "Harbor Lights", season: season, episode: episode)
            song.markCredits(.opening, sequence: opening, range: CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1)))
            song.markCredits(.ending, sequence: ending, range: CMTimeRange(start: CMTime(value: 3, timescale: 1), duration: CMTime(value: 1, timescale: 1)))
            project.addMedia(song)
        }
        project.addMedia(try SnapshotSupport.clickSong(named: "clips-tab-series-loose", seconds: 4))
        let access = ProjectAccess()
        access.value = project
        let memory = TimelineViewMemory()
        memory.updateBrowser {
            let key = MediaInfo.seriesKey("Harbor Lights")
            $0.collapsedGroups = [
                ClipsTabModel.seasonKey(series: key, number: 1), ClipsTabModel.creditsKey(.ending, series: ClipsTabModel.seriesGroupKey(key)),
            ]
        }
        let defaults = try #require(UserDefaults(suiteName: "amv-snapshot-clips-tab-series"))
        defaults.set(ThumbnailInterval.all.rawValue, forKey: Preferences.thumbnailInterval)
        defaults.set(ThumbnailSize.small.rawValue, forKey: Preferences.thumbnailSize)
        let size = CGSize(width: 300, height: 420)
        try await SnapshotSupport.render(
            ClipsTab(
                access: access, activeTimelineID: project.rootTimelineID, selection: .constant(nil), analysis: AssetAnalysis(),
                replacement: MediaReplacementController(), packageURL: nil, revealing: .constant(nil), onImport: {}
            )
            .environment(\.timelineViewMemory, memory)
            .defaultAppStorage(defaults)
            .frame(width: size.width, height: size.height)
            .background(Design.Surface.base.color)
            .preferredColorScheme(.dark),
            "clips-tab-series", size: size, settle: .seconds(2)
        )
    }

    /// The clip bin's drawer: two seasons, a file with neither and a song,
    /// at the height it opens with and taller; and empty.
    @Test func clipBin() async throws {
        let movie = FileManager.default.temporaryDirectory.appending(path: "amv-snapshot-clip-bin-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: movie) }
        try await writeMovie(to: movie, segments: [(90, 24), (200, 24), (120, 24), (230, 24)])
        var project = EditingProject.empty
        func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }
        for (name, season, episode) in [("Pilot", 1, 1), ("The Storm", 1, 5), ("Landfall", 2, 1), ("Beach B-roll", nil, nil)] as [(String, Int?, Int?)] {
            var clip = MediaClip(
                name: name, kind: .video, url: movie, duration: seconds(4), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
            )
            clip.info = MediaInfo(series: season == nil ? nil : "Harbor Lights", season: season, episode: episode)
            project.addMedia(clip)
            project.stow([MediaPiece(assetID: clip.id, start: seconds(1), end: seconds(2)), MediaPiece(assetID: clip.id, start: seconds(3), end: seconds(4))])
        }
        var song = try SnapshotSupport.clickSong(named: "clip-bin-song", seconds: 4)
        song.hasAudio = true
        project.addMedia(song)
        project.stow([MediaPiece(assetID: song.id, start: .zero, end: seconds(4))])

        for (name, shown, height) in [("clip-bin", project, 132), ("clip-bin-tall", project, 260), ("clip-bin-empty", .empty, 132)] as [(String, EditingProject, CGFloat)] {
            let size = CGSize(width: 1300, height: height)
            try await SnapshotSupport.render(
                ClipBinDrawer(project: .constant(shown), height: .constant(height), maxHeight: 320, onAddToTimeline: { _ in })
                    .frame(width: size.width, height: size.height)
                    .preferredColorScheme(.dark),
                name, size: size, settle: .seconds(2)
            )
        }
    }

    /// The Assets tab with keywords: a video's scenes, the second with
    /// "jump" on part of it, "park" on the whole video, and a song with
    /// "music", as filmstrips a second a thumbnail, under the filter bar.
    @Test func clipsTabKeywords() async throws {
        let movie = FileManager.default.temporaryDirectory.appending(path: "amv-snapshot-keywords-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: movie) }
        try await writeMovie(to: movie, segments: [(90, 24), (200, 24), (120, 24), (230, 24)])
        var footage = MediaClip(
            name: "Skate.mov", kind: .video, url: movie, duration: CMTime(value: 4, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        var scores = [UInt8](repeating: 2, count: 96)
        scores[0] = 0
        for frame in [48] { scores[frame] = 200 }
        let track = ChangeScoreTrack(timescale: 24, times: (0..<96).map(Int64.init), scores: scores)
        footage.addKeyword("park")
        footage.addKeyword("jump", to: CMTimeRange(start: CMTime(value: 60, timescale: 24), end: CMTime(value: 84, timescale: 24)))
        footage.addKeyword("slow motion", to: CMTimeRange(start: CMTime(value: 2, timescale: 1), end: CMTime(value: 4, timescale: 1)))
        var song = try SnapshotSupport.clickSong(named: "clips-tab-keywords-song", seconds: 6)
        song.addKeyword("music")
        var project = EditingProject.empty
        project.addMedia(footage)
        project.addMedia(song)
        let access = ProjectAccess()
        access.value = project
        let analysis = AssetAnalysis()
        let stamp = try #require(FileStamp(url: movie))
        analysis.reset(tracks: [footage.id: track], sources: AnalysisSources(scores: [footage.id: stamp]))

        let defaults = try #require(UserDefaults(suiteName: "amv-snapshot-clips-tab-keywords"))
        defaults.set(ThumbnailInterval.oneSecond.rawValue, forKey: Preferences.thumbnailInterval)
        defaults.set(ThumbnailSize.small.rawValue, forKey: Preferences.thumbnailSize)
        let size = CGSize(width: 300, height: 420)
        try await SnapshotSupport.render(
            ClipsTab(
                access: access, activeTimelineID: project.rootTimelineID, selection: .constant(nil), analysis: analysis,
                replacement: MediaReplacementController(), packageURL: nil, revealing: .constant(nil), onImport: {}
            )
            .defaultAppStorage(defaults)
            .frame(width: size.width, height: size.height)
            .background(Design.Surface.base.color)
            .preferredColorScheme(.dark),
            "clips-tab-keywords", size: size, settle: .seconds(2)
        )
    }

    /// A season with its credits marked: OP over E01, its scenes from E01,
    /// E01 and E02 without it, E03 with a second opening over it, and ED
    /// (in E01 and E02) under E02.
    @Test func clipsTabCredits() async throws {
        let movie = FileManager.default.temporaryDirectory.appending(path: "amv-snapshot-credits-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: movie) }
        try await writeMovie(to: movie, segments: [(60, 24), (200, 24), (120, 24), (230, 24), (90, 24)])
        var scores = [UInt8](repeating: 2, count: 120)
        scores[0] = 0
        for frame in [24, 48, 72, 96] { scores[frame] = 200 }
        let track = ChangeScoreTrack(timescale: 24, times: (0..<120).map(Int64.init), scores: scores)
        let stamp = try #require(FileStamp(url: movie))
        var project = EditingProject.empty
        let opening = UUID(), ending = UUID()
        func seconds(_ from: Int64, _ to: Int64) -> CMTimeRange {
            CMTimeRange(start: CMTime(value: from, timescale: 1), end: CMTime(value: to, timescale: 1))
        }
        for episode in 1...3 {
            var clip = MediaClip(
                name: "", kind: .video, url: movie, duration: CMTime(value: 5, timescale: 1),
                frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
            )
            clip.info = MediaInfo(series: "Night Shift", season: 1, episode: episode)
            clip.markCredits(.opening, sequence: episode < 3 ? opening : UUID(), range: seconds(0, 2))
            if episode < 3 { clip.markCredits(.ending, sequence: ending, range: seconds(4, 5)) }
            project.addMedia(clip)
        }
        let access = ProjectAccess()
        access.value = project
        let analysis = AssetAnalysis()
        analysis.reset(
            tracks: Dictionary(uniqueKeysWithValues: project.clips.map { ($0.id, track) }),
            sources: AnalysisSources(scores: Dictionary(uniqueKeysWithValues: project.clips.map { ($0.id, stamp) }))
        )
        let defaults = try #require(UserDefaults(suiteName: "amv-snapshot-clips-tab-credits"))
        defaults.set(ThumbnailInterval.all.rawValue, forKey: Preferences.thumbnailInterval)
        defaults.set(ThumbnailSize.small.rawValue, forKey: Preferences.thumbnailSize)
        let size = CGSize(width: 340, height: 800)
        try await SnapshotSupport.render(
            ClipsTab(
                access: access, activeTimelineID: project.rootTimelineID, selection: .constant(nil), analysis: analysis,
                replacement: MediaReplacementController(), packageURL: nil, revealing: .constant(nil), onImport: {}
            )
            .defaultAppStorage(defaults)
            .frame(width: size.width, height: size.height)
            .background(Design.Surface.base.color)
            .preferredColorScheme(.dark),
            "clips-tab-credits", size: size, settle: .seconds(2)
        )
    }

    /// Two seasons of two, as an anime has them: an opening both seasons
    /// have, at the series' level beside the seasons; the first season's
    /// own opening; and each season's own ending, unnumbered.
    @Test func clipsTabSeriesCredits() async throws {
        let movie = FileManager.default.temporaryDirectory.appending(path: "amv-snapshot-series-credits-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: movie) }
        try await writeMovie(to: movie, segments: [(60, 24), (200, 24), (120, 24), (230, 24), (90, 24)])
        var scores = [UInt8](repeating: 2, count: 120)
        scores[0] = 0
        for frame in [24, 48, 72, 96] { scores[frame] = 200 }
        let track = ChangeScoreTrack(timescale: 24, times: (0..<120).map(Int64.init), scores: scores)
        let stamp = try #require(FileStamp(url: movie))
        var project = EditingProject.empty
        let seriesOpening = UUID(), firstOpening = UUID(), endings = [UUID(), UUID()]
        func seconds(_ from: Int64, _ to: Int64) -> CMTimeRange {
            CMTimeRange(start: CMTime(value: from, timescale: 1), end: CMTime(value: to, timescale: 1))
        }
        for season in 1...2 {
            for episode in 1...2 {
                var clip = MediaClip(
                    name: "", kind: .video, url: movie, duration: CMTime(value: 5, timescale: 1),
                    frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
                )
                clip.info = MediaInfo(series: "Night Shift", season: season, episode: episode)
                clip.markCredits(.opening, sequence: seriesOpening, range: seconds(0, 1))
                if season == 1 { clip.markCredits(.opening, sequence: firstOpening, range: seconds(1, 2)) }
                clip.markCredits(.ending, sequence: endings[season - 1], range: seconds(4, 5))
                project.addMedia(clip)
            }
        }
        let access = ProjectAccess()
        access.value = project
        let analysis = AssetAnalysis()
        analysis.reset(
            tracks: Dictionary(uniqueKeysWithValues: project.clips.map { ($0.id, track) }),
            sources: AnalysisSources(scores: Dictionary(uniqueKeysWithValues: project.clips.map { ($0.id, stamp) }))
        )
        let defaults = try #require(UserDefaults(suiteName: "amv-snapshot-clips-tab-series-credits"))
        defaults.set(ThumbnailInterval.all.rawValue, forKey: Preferences.thumbnailInterval)
        defaults.set(ThumbnailSize.small.rawValue, forKey: Preferences.thumbnailSize)
        let size = CGSize(width: 340, height: 1100)
        try await SnapshotSupport.render(
            ClipsTab(
                access: access, activeTimelineID: project.rootTimelineID, selection: .constant(nil), analysis: analysis,
                replacement: MediaReplacementController(), packageURL: nil, revealing: .constant(nil), onImport: {}
            )
            .defaultAppStorage(defaults)
            .frame(width: size.width, height: size.height)
            .background(Design.Surface.base.color)
            .preferredColorScheme(.dark),
            "clips-tab-series-credits", size: size, settle: .seconds(2)
        )
    }

    /// Where an opening marked in E01 was found: E02 the same, E03 in part,
    /// E04 its song over other pictures, and the many files without it,
    /// listed, over those marked as another, only counted.
    @Test func creditsFinder() async throws {
        let movie = FileManager.default.temporaryDirectory.appending(path: "amv-snapshot-finder-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: movie) }
        try await writeMovie(to: movie, segments: [(60, 24), (200, 24), (120, 24)])
        let range = CMTimeRange(start: .zero, end: CMTime(value: 2, timescale: 1))
        let clips = (1...17).map { episode in
            var clip = MediaClip(
                name: "", kind: .video, url: movie, duration: CMTime(value: 3, timescale: 1),
                frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
            )
            clip.info = MediaInfo(series: "Night Shift", season: 1, episode: episode)
            return clip
        }
        let outcomes: [CreditsSearch.Result.Outcome] = [
            .found(CreditsMatch(range: range, agreement: .same)), .found(CreditsMatch(range: range, agreement: .partly(differsAt: 12))),
            .found(CreditsMatch(range: range, agreement: .otherPictures)),
        ] + Array(repeating: .notFound, count: 5) + [.notReady] + Array(repeating: .notFound, count: 3)
            + Array(repeating: .alreadyMarked, count: 4)
        // As long as one that can be looked for; its pictures are the movie's.
        let search = CreditsSearch(
            kind: .opening, sequence: UUID(), source: clips[0].id, range: CMTimeRange(start: .zero, end: CMTime(value: 90, timescale: 1)),
            trace: CreditsTrace(), candidates: []
        )
        let results = zip(clips.dropFirst(), outcomes).map { CreditsSearch.Result(id: $0.id, outcome: $1) }
        let target = CreditsFinderTarget(search: search, findings: CreditsSearch.Findings(range: search.range, results: results))
        let size = CGSize(width: 580, height: 520)
        try await SnapshotSupport.render(
            CreditsFinderSheet(target: target, clips: Dictionary(uniqueKeysWithValues: clips.map { ($0.id, $0) }), opened: ["Not found in"], onMark: { _ in })
                .frame(width: size.width, height: size.height, alignment: .top)
                .background(Design.Surface.base.color)
                .preferredColorScheme(.dark),
            "credits-finder", size: size, settle: .seconds(1)
        )
    }

    /// The Assets tab sorted by date added, which still gathers the
    /// series at the top, its files set in: under "Night Shift" and its "S01",
    /// a song as S01 E01 with a short description and a video split in
    /// scenes as S01 E02 (its info by the heading's name) with one too long
    /// to fit; under "Not in a Series", a song numbered #3 only and one
    /// with nothing set; each name with its info button. Under it the
    /// info editor for the video.
    @Test func clipsTabFileInfo() async throws {
        let movie = FileManager.default.temporaryDirectory.appending(path: "amv-snapshot-info-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: movie) }
        try await writeMovie(to: movie, segments: [(90, 24), (200, 24)])
        var footage = MediaClip(
            name: "The Long Night.mov", kind: .video, url: movie, duration: CMTime(value: 2, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        footage.info = MediaInfo(
            series: "Night Shift", season: 1, episode: 2,
            summary: "The power goes out across the whole hospital and nobody can find the generator"
        )
        var scores = [UInt8](repeating: 2, count: 48)
        scores[0] = 0
        scores[24] = 200
        let track = ChangeScoreTrack(timescale: 24, times: (0..<48).map(Int64.init), scores: scores)
        var pilot = try SnapshotSupport.clickSong(named: "clips-tab-info-pilot", seconds: 3)
        pilot.name = "Pilot"
        pilot.info = MediaInfo(series: "Night Shift", season: 1, episode: 1, summary: "First night")
        var film = try SnapshotSupport.clickSong(named: "clips-tab-info-film", seconds: 3)
        film.name = "Part Three"
        film.info = MediaInfo(order: 3)
        var extra = try SnapshotSupport.clickSong(named: "clips-tab-info-extra", seconds: 3)
        extra.name = "Behind the Scenes"
        var project = EditingProject.empty
        for clip in [extra, footage, film, pilot] { project.addMedia(clip) }
        let access = ProjectAccess()
        access.value = project
        let analysis = AssetAnalysis()
        let stamp = try #require(FileStamp(url: movie))
        analysis.reset(tracks: [footage.id: track], sources: AnalysisSources(scores: [footage.id: stamp]))

        let defaults = try #require(UserDefaults(suiteName: "amv-snapshot-clips-tab-info"))
        defaults.set(ThumbnailInterval.oneSecond.rawValue, forKey: Preferences.thumbnailInterval)
        defaults.set(ThumbnailSize.small.rawValue, forKey: Preferences.thumbnailSize)
        defaults.set(BrowserSort.added.rawValue, forKey: Preferences.browserSort)
        let size = CGSize(width: 300, height: 900)
        try await SnapshotSupport.render(
            VStack(alignment: .leading, spacing: 16) {
                ClipsTab(
                    access: access, activeTimelineID: project.rootTimelineID, selection: .constant(nil), analysis: analysis,
                    replacement: MediaReplacementController(), packageURL: nil, revealing: .constant(nil), onImport: {}
                )
                .frame(height: 440)
                MediaInfoEditor(clips: [footage], seriesNames: ["Night Shift"], onCommit: { _, _ in })
            }
            .defaultAppStorage(defaults)
            .frame(width: size.width, height: size.height, alignment: .top)
            .background(Design.Surface.base.color)
            .preferredColorScheme(.dark),
            "clips-tab-file-info", size: size, settle: .seconds(2)
        )
    }

    /// A file's name selected, in its blue box, over one not selected;
    /// under them the info editor open on three files whose season is
    /// shared and whose names, episodes, series and descriptions differ,
    /// each of those a grey "-".
    @Test func infoEditorForSeveralFiles() async throws {
        func clip(_ name: String, _ info: MediaInfo) -> MediaClip {
            var clip = MediaClip(
                name: name, kind: .audio, url: URL(filePath: "/nonexistent/\(name).caf"), duration: CMTime(value: 3, timescale: 1),
                frameRate: 0, colorSpace: .rec709, codecName: "PCM"
            )
            clip.info = info
            return clip
        }
        let clips = [
            clip("Ranma ½ (2024)", MediaInfo(series: "Ranma ½", season: 1, episode: 1, summary: "A cold splash")),
            clip("Ranma ½ (2024)", MediaInfo(season: 1, episode: 2)),
            clip("Extra", MediaInfo(season: 1, episode: 3)),
        ]
        func row(_ clip: MediaClip, selected: Bool) -> some View {
            ClipTitleRow(
                entry: BrowserEntry(id: .asset(clip.id), clip: clip, start: .zero, duration: clip.duration),
                isSelected: selected, nameIsSelected: selected, isRenaming: false, isEditingInfo: false,
                analysis: AssetAnalysis(), replacement: MediaReplacementController(), actions: ClipRowActions()
            )
        }
        let size = CGSize(width: 320, height: 620)
        try await SnapshotSupport.render(
            VStack(alignment: .leading, spacing: 12) {
                row(clips[0], selected: true)
                row(clips[2], selected: false)
                MediaInfoEditor(clips: clips, seriesNames: ["Ranma ½"], onCommit: { _, _ in })
            }
            .padding(16)
            .frame(width: size.width, height: size.height, alignment: .top)
            .background(Design.Surface.base.color)
            .preferredColorScheme(.dark),
            "info-editor-several-files", size: size, settle: .seconds(1)
        )
    }

    /// The info editor for three files: two in one series and one in
    /// none, so the series reads "Mixed"; seasons all 1; numbering on; two
    /// of the names have a season and episode to read.
    @Test func bulkInfoEditor() throws {
        func clip(_ name: String, _ info: MediaInfo) -> MediaClip {
            var clip = MediaClip(name: name, kind: .video, url: nil, duration: CMTime(value: 5, timescale: 1),
                                 frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
            clip.info = info
            return clip
        }
        let clips = [
            clip("Night.Shift.S01E01.mov", MediaInfo(series: "Night Shift", season: 1)),
            clip("Night.Shift.S01E02.mov", MediaInfo(series: "Night Shift", season: 1)),
            clip("Extras.mov", MediaInfo(season: 1)),
        ]
        let size = CGSize(width: 460, height: 360)
        try SnapshotSupport.render(
            BulkInfoEditor(clips: clips, seriesNames: ["Day Shift", "Night Shift"], onApply: { _ in }, onReadNames: {})
                .frame(width: size.width, height: size.height, alignment: .top)
                .background(Design.Surface.base.color)
                .preferredColorScheme(.dark),
            "bulk-info-editor", size: size
        )
    }

    /// The filter bar with two keywords picked, over the keyword list
    /// (with a keyword on no clip, and the clips with none), over the
    /// keyword editor for two clips, one keyword on both, one on one.
    @Test func keywordFilterAndEditor() throws {
        var filter = KeywordFilter()
        filter.toggle("jump")
        filter.toggle("park")
        filter.text = "ska"
        let names = ["drone", "jump", "music", "park", "slow motion"]
        let counts = [Keywords.key("jump"): 1, Keywords.key("music"): 1, Keywords.key("park"): 3, Keywords.key("slow motion"): 2, "": 4]
        let size = CGSize(width: 300, height: 640)
        try SnapshotSupport.render(
            VStack(alignment: .leading, spacing: 0) {
                KeywordFilterBar(
                    filter: .constant(filter), names: names, shownCount: 1, totalCount: 9,
                    showsKeywords: .constant(true), isEditing: .constant(false), editor: { EmptyView() }
                )
                KeywordShelf(
                    names: names, counts: counts, filter: .constant(filter), canApply: true,
                    onCreate: { _ in }, onApply: { _ in }, onRename: { _, _ in }, onRemoveFromClips: { _ in }, onDelete: { _ in }
                )
                KeywordEditor(
                    subject: "2 clips",
                    keywords: [("drone", .none), ("jump", .some), ("music", .none), ("park", .all), ("slow motion", .none)],
                    onAdd: { _ in }, onRemove: { _ in }
                )
                .padding(.top, 16)
            }
            .frame(width: size.width, height: size.height, alignment: .top)
            .background(Design.Surface.base.color)
            .preferredColorScheme(.dark),
            "keyword-filter-and-editor", size: size
        )
    }

    /// A filmstrip's handles: a clip selected whole, over two rows, above a
    /// range of one, above a range that starts in one scene and ends in the
    /// next, with a handle at each end and none at the cut.
    @Test func filmstripHandles() async throws {
        let layout = FilmstripLayout(duration: 5, interval: .oneSecond, cellSize: CGSize(width: 96, height: 54), width: 300)
        let whole = SecondsSpan(start: 0, end: 5), range = SecondsSpan(start: 0.6, end: 2.2)
        func strip(_ row: Int, range: SecondsSpan?, runsOn: RangeRunsOn = []) -> some View {
            FilmstripStrip(
                layout: layout, row: row, isSelected: range == nil, range: range, handles: range ?? whole, runsOn: runsOn,
                durationText: row == 0 ? "00:00:05:00" : nil,
                picture: { cell in Color(white: 0.2 + cell.start / 12) }, top: { EmptyView() }
            )
        }
        let size = CGSize(width: 320, height: 330)
        try await SnapshotSupport.render(
            VStack(alignment: .leading, spacing: 2) {
                strip(0, range: nil)
                strip(1, range: nil)
                strip(0, range: range).padding(.top, 10)
                strip(1, range: SecondsSpan(start: 3.5, end: 5), runsOn: .after).padding(.top, 10)
                strip(0, range: SecondsSpan(start: 0, end: 1.4), runsOn: .before).padding(.top, 10)
            }
            .frame(width: size.width, height: size.height)
            .background(Design.Surface.base.color)
            .preferredColorScheme(.dark),
            "filmstrip-handles", size: size, settle: .seconds(1)
        )
    }

    /// The Timelines tab as filmstrips: Main embeds a dark-then-bright
    /// Chorus for its first two seconds, so Chorus is underlined there.
    /// Each strip's frames are made from its own timeline.
    @Test func timelineFilmstrips() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let size = fixture.project.timelines[0].frameSize
        let chorus = fixture.project.addTimeline(name: "Chorus", frameSize: size, frameRate: 24, colorSpace: .rec709)
        let url = fixture.directory.appending(path: "chorus.mov")
        try await writeMovie(to: url, segments: [(luma: 50, frames: 48), (luma: 210, frames: 48)])
        let media = MediaClip(
            name: "chorus", kind: .video, url: url, duration: CMTime(value: 96, timescale: 24),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        _ = fixture.project.importClip(media, intoTimeline: chorus)
        _ = fixture.project.embedTimeline(chorus, intoTimeline: fixture.timelineID, range: CMTimeRange(start: .zero, duration: CMTime(value: 2, timescale: 1)))

        let defaults = try #require(UserDefaults(suiteName: "amv-snapshot-timelines-filmstrips"))
        defaults.set(TimelinesLayout.filmstrips.rawValue, forKey: Preferences.timelinesLayout)
        defaults.set(ThumbnailInterval.oneSecond.rawValue, forKey: Preferences.thumbnailInterval)
        defaults.set(ThumbnailSize.small.rawValue, forKey: Preferences.thumbnailSize)
        try await SnapshotSupport.render(
            TimelinesList(project: fixture.project, activeTimelineID: fixture.timelineID, onOpen: { _ in }, onEmbed: { _, _ in }, onDuplicate: { _ in })
                .defaultAppStorage(defaults)
                .frame(width: 320, height: 240)
                .background(Design.Surface.base.color)
                .preferredColorScheme(.dark),
            "timeline-filmstrips", size: CGSize(width: 320, height: 240), settle: .seconds(3)
        )
    }

    /// A layer's linked audio at three zooms: blocks of their own, and
    /// those too narrow for a label, one in seven of them muted, with the
    /// channels together and apart.
    @Test func linkedAudioLane() async throws {
        let url = URL(filePath: "/nonexistent/linked-audio.mov")
        let channels = [2.3, 3.1].map { pace in (0..<Int(60 * Waveform.peaksPerSecond)).map { Float(abs(sin(Double($0) / Waveform.peaksPerSecond / pace))) } }
        WaveformCache.shared.store(Waveform(channels: channels), for: url, readIn: WaveformCache.shared.generation)
        let media = MediaClip(
            name: "Take", kind: .video, url: url, duration: CMTime(value: 60, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "Test", hasAudio: true
        )
        var project = EditingProject.empty
        project.addMedia(media)
        let clips = (0..<60).map { index in
            var clip = TimelineClip(
                id: UUID(), source: .media(media.id), startOffset: CMTime(value: Int64(index), timescale: 1),
                trimStart: CMTime(value: Int64(index), timescale: 1), trimEnd: CMTime(value: Int64(index) + 1, timescale: 1)
            )
            clip.soundMuted = index % 7 == 3
            return clip
        }
        let layer = TimelineLayer(kind: .video, clips: clips)
        func lane(_ pixelsPerSecond: CGFloat, channels: Bool) -> some View {
            LinkedAudioLane(
                layer: layer, project: project, pixelsPerSecond: pixelsPerSecond, width: 480, height: 100,
                showsChannels: channels, visibleX: 0...480, onSelectClip: { _ in }, onDetachAudio: { _ in }
            )
        }
        let size = CGSize(width: 480, height: 412)
        try await SnapshotSupport.render(
            VStack(spacing: 4) {
                lane(80, channels: false)
                lane(8, channels: false)
                lane(8, channels: true)
                lane(2.5, channels: false)
            }
            .frame(width: size.width, height: size.height)
            .background(Design.Surface.base.color)
            .preferredColorScheme(.dark),
            "linked-audio-lane", size: size, settle: .seconds(1)
        )
    }

    /// A transition's shaded wedge, whose edge is its curve: a way in
    /// (linear) beside a way out (eased).
    @Test func transitionWedgeAndCurve() throws {
        func mark(_ curve: TransitionCurve, _ edge: TransitionEdge) -> some View {
            let size = CGSize(width: 180, height: 60)
            return ZStack(alignment: .topLeading) {
                Design.ClipTone.video.color
                TransitionWedge(curve: curve, edge: edge).fill(Color.white.opacity(0.34))
            }
            .frame(width: size.width, height: size.height)
        }
        try SnapshotSupport.render(
            HStack(spacing: 20) {
                mark(TransitionCurve(preset: .linear), .leading)
                mark(TransitionCurve(preset: .easyEase), .trailing)
            }
            .padding(16)
            .background(Design.Surface.sunken.color)
            .preferredColorScheme(.dark),
            "transition-wedge-curve", size: CGSize(width: 412, height: 92)
        )
    }

    /// An expanded transition joining two clips with sound: its footage
    /// lane, then its sound lane in each crossfade shape (S-curve, the
    /// project's, then equal power and linear).
    @Test func expandedTransition() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let media = MediaClip(
            name: "Interview", kind: .video, url: nil, duration: CMTime(seconds: 10, preferredTimescale: 600),
            frameRate: 24, colorSpace: .rec709, codecName: "Stub", hasAudio: true
        )
        let imported = project.importClip(media, intoTimeline: t)
        let placed = try #require(imported)
        project.trimClipEnd(placed.clipID, in: t, layer: placed.layerID, to: CMTime(seconds: 4, preferredTimescale: 600))
        let b = TimelineClip(
            source: .media(media.id), startOffset: CMTime(seconds: 4, preferredTimescale: 600),
            trimStart: CMTime(seconds: 6, preferredTimescale: 600), trimEnd: CMTime(seconds: 9, preferredTimescale: 600)
        )
        let tIndex = try #require(project.timelines.firstIndex { $0.id == t })
        project.timelines[tIndex].layers[0].clips.append(b)
        project.setTransition(.crossDissolve, at: .leading, of: b.id, in: t, layer: placed.layerID)
        project.applyJointEdit(.place(duration: CMTime(seconds: 2, preferredTimescale: 600), lead: CMTime(seconds: 1, preferredTimescale: 600)), at: b.id, in: t, layer: placed.layerID)
        let joint = try #require(project.joint(at: b.id, in: t, layer: placed.layerID))
        func sound(_ shape: AudioCrossfade?) -> some View {
            var shaped = joint
            shaped.transition.audioCrossfade = shape
            return TransitionSoundLane(joint: shaped, projectCrossfade: .sCurve, pixelsPerSecond: 60, width: 480, onSetCrossfade: { _ in })
        }
        try SnapshotSupport.render(
            VStack(spacing: 2) {
                TransitionFootageLane(
                    joint: joint, frameRate: 24, outgoingName: "Interview", incomingName: "Interview",
                    pixelsPerSecond: 60, width: 480, visibleX: 0...480,
                    preview: { _ in nil }, onCommit: { _ in }, tool: .arrow, onTrimPreview: { _, _ in }
                )
                sound(nil)
                sound(.equalPower)
                sound(.linear)
            }
            .background(Design.Surface.sunken.color)
            .preferredColorScheme(.dark),
            "expanded-transition", size: CGSize(width: 480, height: TransitionFootageLane.height + 3 * TransitionSoundLane.height + 6)
        )
    }

    /// Where a transition dragged over a cut would go: a second of it, a
    /// few frames, one frame, and the red line where there are none or the
    /// clip takes only the other kind.
    @Test func transitionLandingMarks() throws {
        func row(_ landing: TransitionLanding) -> some View {
            ZStack(alignment: .topLeading) {
                HStack(spacing: 1) {
                    RoundedRectangle(cornerRadius: 3).fill(Design.ClipTone.video.color).frame(width: 199)
                    RoundedRectangle(cornerRadius: 3).fill(Design.ClipTone.video.color)
                }
                TransitionLandingMark(landing: landing, frameDuration: CMTime(value: 1, timescale: 24), pixelsPerSecond: 100, height: 44)
            }
            .frame(width: 400, height: 44, alignment: .topLeading)
        }
        func placed(_ before: Int64, _ after: Int64) -> TransitionLanding {
            .placed(.init(
                clipID: UUID(), edge: .leading, transition: ClipTransition(kind: .crossDissolve, duration: CMTime(value: before + after, timescale: 24)),
                range: CMTimeRange(start: CMTime(value: 48 - before, timescale: 24), duration: CMTime(value: before + after, timescale: 24))
            ))
        }
        try SnapshotSupport.render(
            VStack(spacing: 8) {
                row(placed(12, 12))
                row(placed(3, 2))
                row(placed(0, 1))
                row(.noFootage(cut: CMTime(value: 2, timescale: 1)))
                row(.wrongKind(edge: .leading, time: .zero, takes: .picture))
                row(.wrongKind(edge: .trailing, time: CMTime(value: 2, timescale: 1), takes: .sound))
            }
            .padding(8)
            .background(Design.Surface.sunken.color)
            .preferredColorScheme(.dark),
            "transition-landing", size: CGSize(width: 416, height: 324)
        )
    }

    /// A name beside its icon, shown and being renamed: the field is
    /// bordered, and neither the icon nor the name moves.
    @Test func inlineNameField() throws {
        func row(editing: Bool) -> some View {
            Label {
                InlineNameField(name: "Chorus", isEditing: .constant(editing), onCommit: { _ in })
                    .foregroundStyle(Design.textPrimary)
            } icon: {
                Image(systemName: "rectangle.stack").foregroundStyle(Design.ClipTone.nested.color)
            }
            .font(Design.Typeface.label)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        try SnapshotSupport.render(
            VStack(alignment: .leading, spacing: 12) {
                row(editing: false)
                row(editing: true)
            }
            .padding(16)
            .frame(width: 260, alignment: .topLeading)
            .background(Design.Surface.base.color)
            .preferredColorScheme(.dark),
            "inline-name-field", size: CGSize(width: 260, height: 90)
        )
    }

    /// The toolbar's warning while automatic backups fail.
    @Test func autosaveWarning() throws {
        let status = AutosaveStatus()
        status.failed("The disk is full.")
        try SnapshotSupport.render(
            AutosaveWarning()
                .environment(status)
                .padding(10)
                .background(Design.Surface.raised.color)
                .preferredColorScheme(.dark),
            "autosave-warning", size: CGSize(width: 220, height: 44)
        )
    }

    /// Help > Keyboard Shortcuts: every key the editor answers, grouped.
    @Test func keyboardShortcuts() throws {
        try SnapshotSupport.render(KeyboardShortcutsView(), "keyboard-shortcuts", size: CGSize(width: 720, height: 620))
    }

    /// App > About: the app's version and the built-in Python's notices,
    /// the first one's license shown.
    @Test func aboutWithNotices() throws {
        let folder = try PythonNoticesTests.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let notices = try PythonNotices.load(from: folder)
        try SnapshotSupport.render(
            AboutView(bundled: .notices(notices), version: "Version 0.1 (1)"),
            "about-notices", size: CGSize(width: 680, height: 560)
        )
    }

    /// App > About in a build with no built-in Python.
    @Test func aboutWithoutPython() throws {
        try SnapshotSupport.render(
            AboutView(bundled: .noBuiltInPython, version: nil),
            "about-no-python", size: CGSize(width: 680, height: 560)
        )
    }

    /// The editor with an adjustment layer over three shape layers: its
    /// first clip reaches every layer below, its second only the one under
    /// it, each drawn as a box down over the layers it reaches.
    @Test func adjustmentReach() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let ten = CMTime(value: 10, timescale: 1)
        var shapes: [UUID] = []
        for kind in [EffectKind.rectangle, .ellipse, .star] {
            let added = project.addShapeLayer(kind, to: t, duration: ten)
            shapes.append(try #require(added).layerID)
        }
        let added = project.addAdjustmentLayer(to: t, duration: CMTime(value: 4, timescale: 1))
        let adjustment = try #require(added)
        project.split(adjustment.clipID, in: t, layer: adjustment.layerID, atTimelineTime: CMTime(value: 2, timescale: 1))
        let second = try #require(project.timeline(id: t)?.layer(id: adjustment.layerID)?.clips.last)
        // Shape layers go on top, so the last added is just under the adjustment.
        project.setReach(ofClip: second.id, in: t, toLayer: shapes[2])
        // Tall enough to show every layer.
        UserDefaults.standard.set(560.0, forKey: Preferences.timelineHeight)
        defer { UserDefaults.standard.removeObject(forKey: Preferences.timelineHeight) }
        let editor = EditorView(
            project: .constant(project), history: ProjectHistory(project: project), analysis: AssetAnalysis(),
            replacement: MediaReplacementController(), packageURL: nil
        )
        try SnapshotSupport.render(editor, "adjustment-reach", size: CGSize(width: 1500, height: 900))
    }

    /// The inspector for an adjustment clip reaching down to one layer,
    /// with a Music layer below that isn't offered.
    @Test func adjustmentInspector() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.timelines[0].layers.append(TimelineLayer(customName: nil, kind: .music, clips: []))
        let shape = project.addShapeLayer(.rectangle, to: t)
        let shapeLayer = try #require(shape).layerID
        let added = project.addAdjustmentLayer(to: t)
        let adjustment = try #require(added)
        project.setReach(ofClip: adjustment.clipID, in: t, toLayer: shapeLayer)
        let clip = try #require(project.clipAndLayer(adjustment.clipID, in: t)?.clip)
        try SnapshotSupport.render(
            InspectorPanel(
                project: .constant(project), timelineID: t,
                selection: TimelineSelection(timelineID: t, layerID: adjustment.layerID, timelineClipID: adjustment.clipID),
                info: .adjustment, timelineClip: clip, playheadTime: .zero, onSeek: { _ in }, onDeleteSelection: {}
            ),
            "adjustment-inspector", size: CGSize(width: 340, height: 420)
        )

        // The same clip open in the motion designer: its controls disabled
        // under a note saying why.
        let state = ProjectState(project)
        _ = state.lock([adjustment.clipID], in: t)
        try SnapshotSupport.render(
            InspectorPanel(
                project: .constant(project), timelineID: t,
                selection: TimelineSelection(timelineID: t, layerID: adjustment.layerID, timelineClipID: adjustment.clipID),
                info: .adjustment, timelineClip: clip, playheadTime: .zero, onSeek: { _ in }, onDeleteSelection: {}
            )
            .environment(state),
            "adjustment-inspector-locked", size: CGSize(width: 340, height: 460)
        )
    }

    /// A cross zoom's settings, the kind with the most, at the
    /// inspector's width: its motion, center, blur, fringing and bulge.
    @Test func crossZoomSettings() throws {
        var options = TransitionKind.crossZoom.defaultOptions
        options.zoomMotion = .forward
        options.fringing = 0.4
        options.bulge = 0.25
        let transition = ClipTransition(kind: .crossZoom, duration: CMTime(value: 1, timescale: 1), options: options)
        try SnapshotSupport.render(
            TransitionSettingsControls(transition: transition, videos: []) { _ in }.padding().background(Design.Surface.base.color),
            "cross-zoom-settings", size: CGSize(width: 300, height: 240)
        )
    }

    /// Speed Lines by each of its fills, at the inspector's width.
    @Test func speedLinesSettings() throws {
        let video = MediaClip(
            name: "Episode 4.mov", kind: .video, url: URL(filePath: "/nonexistent/e4.mov"), duration: CMTime(value: 90, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        let view = HStack(alignment: .top, spacing: 0) {
            ForEach(TransitionFill.allCases) { fill in
                let options = {
                    var options = TransitionKind.speedLines.defaultOptions
                    options.fill = fill
                    options.gradientRun = .across
                    if fill == .footage { options.matte = .clip(video.id) }
                    options.set(.footageStart, to: 12.5, on: .speedLines)
                    return options
                }()
                TransitionSettingsControls(
                    transition: ClipTransition(kind: .speedLines, duration: CMTime(value: 1, timescale: 1), options: options), videos: [video]
                ) { _ in }.padding().frame(width: 300)
            }
        }
        try SnapshotSupport.render(view.background(Design.Surface.base.color), "speed-lines-settings", size: CGSize(width: 1200, height: 420))
    }

    /// Glitch, with every option it has, at the inspector's width.
    @Test func glitchSettings() throws {
        var options = TransitionKind.glitch.defaultOptions
        options.set(.noise, to: 0.3, on: .glitch)
        options.set(.seed, to: 42, on: .glitch)
        try SnapshotSupport.render(
            TransitionSettingsControls(transition: ClipTransition(kind: .glitch, duration: CMTime(value: 1, timescale: 1), options: options), videos: []) { _ in }
                .padding().background(Design.Surface.base.color),
            "glitch-settings", size: CGSize(width: 300, height: 520)
        )
    }

    /// Transitions with options set, across, as they go: what their options
    /// and the newer kinds look like. Two sheets.
    @Test func transitionOptionSheets() throws {
        typealias Row = (name: String, kind: TransitionKind, change: (inout TransitionOptions) -> Void)
        func with(_ kind: TransitionKind, _ numbers: [TransitionNumber: Double], _ change: @escaping (inout TransitionOptions) -> Void = { _ in }) -> Row {
            (numbers.sorted { $0.key.rawValue < $1.key.rawValue }.map { "\($0.key.name) \($0.key.text($0.value))" }.joined(separator: ", "), kind, { options in
                for (number, value) in numbers { options.set(number, to: value, on: kind) }
                change(&options)
            })
        }
        let corner = CGPoint(x: 0.2, y: 0.25)
        let kinds: [Row] = [
            with(.zoom, [:]) { $0.center = corner }, with(.zoom, [.turns: 0.5, .overshoot: 1, .fade: 0]) { $0.center = corner },
            with(.zoom, [.blur: 1, .beforeZoom: 1]) { $0.center = corner }, with(.spin, [.turns: 2, .fade: 0]) { $0.center = corner },
            with(.wipe, [.tilt: 30, .softness: 0.4]), with(.wipe, [.tilt: -20, .border: 1]) { $0.color = .white },
            with(.iris, [.turns: 0.25]) { $0.shape = .star }, with(.iris, [.softness: 0.6]) { $0.shape = .heart }, with(.iris, [.reversed: 1]) { $0.shape = .hexagon },
            with(.clockWipe, [.hands: 3, .softness: 0.3]), with(.blinds, [.stagger: 1, .softness: 0.5]), with(.grid, [.cellFade: 0.1]) { $0.order = .center },
            with(.matteWipe, [.grain: 0.9, .softness: 0.3, .seed: 3]), with(.halftone, [:]), with(.halftone, [.stagger: 1]) { $0.direction = .down },
        ]
        let more: [Row] = [
            with(.whipPan, [:]), with(.slices, [:]), with(.doors, [:]), with(.doors, [.reversed: 1, .depth: 1]) { $0.direction = .up }, with(.speedLines, [:]),
            with(.speedLines, [.blur: 1]) { $0.bulge = 1 }, with(.speedLines, [:]) { $0.fill = .otherPicture },
            with(.speedLines, [:]) { $0.fill = .gradient; $0.color = TransitionColor(red: 1, green: 0.9, blue: 0.2); $0.secondColor = TransitionColor(red: 0.9, green: 0.1, blue: 0.4) },
            with(.speedLines, [.gradientAngle: 30]) { $0.fill = .gradient; $0.gradientRun = .across; $0.color = TransitionColor(red: 0.1, green: 0.8, blue: 1) },
            with(.lightLeak, [:]), with(.cube, [.depth: 1, .pullBack: 0.6]), with(.flip, [.pullBack: 1]) { $0.color = .white }, with(.pageCurl, [.curl: 1, .tilt: 30]),
            with(.push, [.blur: 1]), with(.split, [.settle: 1]), with(.pixelate, [.hold: 0.6]),
        ]
        let glitches: [Row] = [
            with(.glitch, [:]), with(.glitch, [.seed: 7]), with(.glitch, [.noise: 1]), with(.glitch, [.edges: 1, .tears: 0]), with(.glitch, [.wobble: 1, .tears: 0]),
            with(.glitch, [.blocks: 40]), with(.glitch, [.scanLines: 1, .colorCrush: 0.9]), with(.glitch, [.roll: 1]), with(.glitch, [.colorSplit: 1, .splitAngle: 60]),
            with(.glitch, [.flash: 1]), with(.glitch, [.noise: 0.4, .edges: 0.8, .blocks: 25, .wobble: 0.5, .scanLines: 0.6, .colorCrush: 0.4, .roll: 0.6, .flash: 0.4]) { $0.amount = 1 },
        ]
        let samples = TransitionSamples.pair()
        let steps = [0.12, 0.27, 0.42, 0.5, 0.58, 0.73, 0.88]
        for (sheet, rows) in [("transition-options", kinds), ("transition-new-kinds", more), ("transition-glitch", glitches)] {
            let view = VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    let options = { var options = row.kind.defaultOptions; row.change(&options); return options }()
                    HStack(spacing: 6) {
                        Text("\(row.kind.name)\n\(row.name)").font(.system(size: 10)).foregroundStyle(.white).frame(width: 130, alignment: .leading)
                        ForEach(steps, id: \.self) { step in
                            let picture = TransitionPreview.picture(row.kind, options, at: .leading, progress: step, of: samples)
                            if let image = picture.image { Image(decorative: image, scale: 1) }
                        }
                    }
                }
            }
            .padding(8).background(.black)
            try SnapshotSupport.render(view, sheet, size: CGSize(width: 1440, height: CGFloat(rows.count) * 106 + 16))
        }
    }

    /// The inspector for a clip of a PDF with three pages, its Page at 2.
    @Test func pageInspector() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-page-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Crests.pdf")
        var box = CGRect(x: 0, y: 0, width: 200, height: 200)
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        for _ in 0..<3 {
            context.beginPDFPage(nil)
            context.fillEllipse(in: box)
            context.endPDFPage()
        }
        context.closePDF()
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let added = project.importClip(try MediaImporter.importStill(at: url), intoTimeline: t)
        let placed = try #require(added)
        project.editClip(placed.clipID, in: t) { $0.page = 2 }
        let clip = try #require(project.clipAndLayer(placed.clipID, in: t)?.clip)
        try SnapshotSupport.render(
            InspectorPanel(
                project: .constant(project), timelineID: t,
                selection: TimelineSelection(timelineID: t, layerID: placed.layerID, timelineClipID: placed.clipID),
                info: project.resolvedInfo(for: clip), timelineClip: clip, playheadTime: .zero, onSeek: { _ in }, onDeleteSelection: {}
            ),
            "page-inspector", size: CGSize(width: 340, height: 420)
        )
    }

    /// The inspector for a text layer of two lines, right-aligned, with its
    /// size keyframed (shown read-only, with the keyframe badge): the
    /// words; Character and Paragraph as fields with icons two to a row,
    /// alignment, case, underline and OpenType as icon buttons; and a
    /// yellow fill with a stroke, its edge, join and cap as drawn buttons.
    @Test func textInspector() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let added = project.addShapeLayer(.text, to: t)
        let text = try #require(added)
        project.editClip(text.clipID, in: t) { clip in
            clip.effects[0].text?.string = "Animation\nmeets video"
            clip.effects[0].changeControl(.textAlign) { $0.choice = TextAlign.right.rawValue }
            clip.effects[0].changeControl(.tracking) { $0.setComponent(0, to: 40, at: .zero) }
            clip.effects[0].changeControl(.underline) { $0.choice = OnOff.on.rawValue }
            clip.effects[0].changeControl(.figures) { $0.choice = TextFigures.tabularLining.rawValue }
            clip.effects[0].changeControl(.fill) { $0.number = AnimatedValue(ComponentValue(values: [1, 0.8, 0.1, 1])) }
            clip.effects[0].changeControl(.strokeWidth) { $0.setComponent(0, to: 6, at: .zero) }
            clip.effects[0].changeControl(.fontSize) { size in
                size.number.setAnimated(true, at: .zero)
                size.setComponent(0, to: 160, at: CMTime(seconds: 2, preferredTimescale: 600))
            }
        }
        let clip = try #require(project.clipAndLayer(text.clipID, in: t)?.clip)
        try SnapshotSupport.render(
            InspectorPanel(
                project: .constant(project), timelineID: t,
                selection: TimelineSelection(timelineID: t, layerID: text.layerID, timelineClipID: text.clipID),
                info: project.resolvedInfo(for: clip), timelineClip: clip, playheadTime: .zero, onSeek: { _ in }, onDeleteSelection: {}
            ),
            "text-inspector", size: CGSize(width: 340, height: 1700)
        )
    }

    /// A Text effect's groups with "meets" selected, set apart in red and
    /// with a size keyframed from 80 to 160 pixels: the selected letters'
    /// rows, their own settings with a button giving the block's back, the
    /// size read-only with its badge, and the block's that can't be.
    @Test func textSelectionInspector() throws {
        var effect = Effect(kind: .text)
        effect.text = TextContent(string: "Animation meets video")
        effect.text?.changeStyle(in: NSRange(location: 10, length: 5)) { style in
            var size = AnimatedValue(80.0)
            size.setAnimated(true, at: .zero)
            size.set(160, at: CMTime(seconds: 1, preferredTimescale: 600))
            style.size = size
            style.fill = AnimatedValue(ComponentValue(values: [1, 0.2, 0.2, 1]))
        }
        try SnapshotSupport.render(
            ScrollView {
                TextInspectorGroup(
                    effect: effect, prefix: nil, playhead: PlayheadTime(fixed: .zero), onEdit: { _ in }, onSeek: { _ in },
                    selection: NSRange(location: 10, length: 5)
                )
                .padding(Design.Space.group)
            }
            .panelSurface(.base),
            "text-selection-inspector", size: CGSize(width: 340, height: 1300)
        )
    }

    /// A Text effect's Character group with the cursor between "A" and
    /// "V", kerned by hand: the block's rows and the pair's Kern row.
    @Test func textPairKerningInspector() throws {
        var effect = Effect(kind: .text)
        effect.text = TextContent(string: "AVATAR")
        effect.text?.changeStyle(in: NSRange(location: 0, length: 1)) { $0.kerning = AnimatedValue(-60) }
        try SnapshotSupport.render(
            ScrollView {
                TextInspectorGroup(
                    effect: effect, prefix: nil, playhead: PlayheadTime(fixed: .zero), onEdit: { _ in }, onSeek: { _ in },
                    selection: NSRange(location: 1, length: 0)
                )
                .padding(Design.Space.group)
            }
            .panelSurface(.base),
            "text-pair-kerning-inspector", size: CGSize(width: 340, height: 700)
        )
    }

    /// A Text effect in Skia, a variable font: its Weight and Width fields,
    /// the weight keyframed and so read-only.
    @Test func textVariableFontInspector() throws {
        var effect = Effect(kind: .text)
        effect.text = TextContent(string: "Variable", fontName: "Skia-Regular")
        effect.text?.changeVariation("wght", initial: 1) { value in
            value.setAnimated(true, at: .zero)
            value.set(2, at: CMTime(seconds: 1, preferredTimescale: 600))
        }
        try SnapshotSupport.render(
            ScrollView {
                TextInspectorGroup(effect: effect, prefix: nil, playhead: PlayheadTime(fixed: .zero), onEdit: { _ in }, onSeek: { _ in })
                    .padding(Design.Space.group)
            }
            .panelSurface(.base),
            "text-variable-font-inspector", size: CGSize(width: 340, height: 520)
        )
    }

    /// The inspector's clip sound rows, which don't keyframe: a fixed pan
    /// to type or drag, and a keyframed volume shown read-only with its
    /// badge.
    @Test func inspectorSoundRows() throws {
        var volume = AnimatedValue(-6.0)
        volume.setAnimated(true, at: .zero)
        volume.set(0, at: CMTime(seconds: 1, preferredTimescale: 600))
        try SnapshotSupport.render(
            InspectorGroup("Sound") {
                AudioPropertyRow(
                    value: volume, playhead: PlayheadTime(fixed: .zero), onEdit: { _ in }, onSeek: { _ in }, keyframing: false
                )
                AudioPropertyRow(
                    property: .pan, value: AnimatedValue(-30), playhead: PlayheadTime(fixed: .zero), onEdit: { _ in }, onSeek: { _ in },
                    keyframing: false
                )
            }
            .padding(Design.Space.group)
            .panelSurface(.base),
            "inspector-sound-rows", size: CGSize(width: 340, height: 120)
        )
    }

    /// The inspector for a text layer with a Text Animator below its Text
    /// effect: the animator's range, shape and properties, its Fill off.
    @Test func textAnimatorInspector() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let added = project.addShapeLayer(.text, to: t)
        let text = try #require(added)
        _ = project.addEffect(.textAnimator, toClip: text.clipID, in: t)
        project.editClip(text.clipID, in: t) { clip in
            clip.effects[1].changeControl(.animatorEnd) { range in
                range.number.setAnimated(true, at: .zero)
                range.setComponent(0, to: 0, at: .zero)
                range.setComponent(0, to: 100, at: CMTime(seconds: 2, preferredTimescale: 600))
            }
            clip.effects[1].changeControl(.animatorPosition) { $0.number = AnimatedValue(ComponentValue(values: [0, -80])) }
            clip.effects[1].changeControl(.animatorOpacity) { $0.setComponent(0, to: 0, at: .zero) }
            clip.effects[1].changeControl(.animatorShape) { $0.choice = TextAnimatorShape.rampDown.rawValue }
        }
        let clip = try #require(project.clipAndLayer(text.clipID, in: t)?.clip)
        try SnapshotSupport.render(
            InspectorPanel(
                project: .constant(project), timelineID: t,
                selection: TimelineSelection(timelineID: t, layerID: text.layerID, timelineClipID: text.clipID),
                info: project.resolvedInfo(for: clip), timelineClip: clip, playheadTime: .zero, onSeek: { _ in }, onDeleteSelection: {}
            ),
            "text-animator-inspector", size: CGSize(width: 340, height: 2400)
        )
    }

    /// The inspector for a text layer with two Text Behaviors below its
    /// Text effect, a Ping-Pong and a Random: each lists its pattern's
    /// settings.
    @Test func textBehaviorInspector() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let added = project.addShapeLayer(.text, to: t)
        let text = try #require(added)
        _ = project.addEffect(.textBehavior, toClip: text.clipID, in: t)
        _ = project.addEffect(.textBehavior, toClip: text.clipID, in: t)
        project.editClip(text.clipID, in: t) { clip in
            clip.effects[1].changeControl(.behaviorPattern) { $0.choice = TextBehaviorPattern.pingPong.rawValue }
            clip.effects[2].changeControl(.behaviorPattern) { $0.choice = TextBehaviorPattern.random.rawValue }
            clip.effects[2].changeControl(.behaviorSpeed) { $0.setComponent(0, to: 24, at: .zero) }
        }
        let clip = try #require(project.clipAndLayer(text.clipID, in: t)?.clip)
        try SnapshotSupport.render(
            InspectorPanel(
                project: .constant(project), timelineID: t,
                selection: TimelineSelection(timelineID: t, layerID: text.layerID, timelineClipID: text.clipID),
                info: project.resolvedInfo(for: clip), timelineClip: clip, playheadTime: .zero, onSeek: { _ in }, onDeleteSelection: {}
            ),
            "text-behavior-inspector", size: CGSize(width: 340, height: 2400)
        )
    }

    /// A word turned by each of a Text Behavior's patterns, drawn from the
    /// compositor's steps: Ramp, Ping-Pong and Oscillate (two passes),
    /// and Random.
    @Test func textBehaviorDrawing() throws {
        var paints: [(area: CGPath, color: [Double])] = []
        for (row, pattern) in TextBehaviorPattern.allCases.enumerated() {
            var text = Effect(kind: .text)
            text.text = TextContent(string: "SHAMPOO")
            text.changeControl(.fontSize) { $0.setComponent(0, to: 90, at: .zero) }
            text.changeControl(.shapePosition) { $0.number = AnimatedValue(ComponentValue(values: [0, Double(row) * 140 - 210])) }
            var behavior = Effect(kind: .textBehavior)
            behavior.changeControl(.behaviorPattern) { $0.choice = pattern.rawValue }
            behavior.changeControl(.behaviorPasses) { $0.setComponent(0, to: pattern == .ramp ? 1 : 2, at: .zero) }
            let steps = StackFolding.steps(
                effects: [text, behavior], anchorPoint: AnimatedValue(.zero), at: .zero, center: CGPoint(x: 350, y: 300)
            )
            for case .shape(let shape) in steps { paints += shape.paints.map { ($0.area, $0.color) } }
        }
        try SnapshotSupport.render(
            Canvas { context, _ in
                for paint in paints where paint.color.count == 4 {
                    context.fill(
                        Path(paint.area),
                        with: .color(Color(.sRGB, red: paint.color[0], green: paint.color[1], blue: paint.color[2], opacity: paint.color[3]))
                    )
                }
            }
            .background(Color.black),
            "text-behavior-drawing", size: CGSize(width: 700, height: 600)
        )
    }

    /// What the compositor's shape steps draw for a stack of a circle, a
    /// Text effect on its path, and a Text Animator raising and reddening
    /// the first word: the words around the circle. Drawn here with
    /// SwiftUI from the same paints, to see the glyphs' placement.
    @Test func textOnPathDrawing() throws {
        var circle = Effect(kind: .ellipse)
        circle.changeControl(.shapeSize) { $0.number = AnimatedValue(ComponentValue(values: [500, 500])) }
        circle.changeControl(.fill) { $0.number = AnimatedValue(ComponentValue(values: [0.15, 0.3, 0.6, 1])) }
        var text = Effect(kind: .text)
        text.text = TextContent(string: "Animation meets video · around and around")
        text.changeControl(.fontSize) { $0.setComponent(0, to: 44, at: .zero) }
        text.changeControl(.textOnPath) { $0.choice = OnOff.on.rawValue }
        text.changeControl(.underline) { $0.choice = OnOff.on.rawValue }
        text.changeControl(.strokeWidth) { $0.setComponent(0, to: 2, at: .zero) }
        var animator = Effect(kind: .textAnimator)
        animator.changeControl(.animatorEnd) { $0.setComponent(0, to: 25, at: .zero) }
        animator.changeControl(.animatorPosition) { $0.number = AnimatedValue(ComponentValue(values: [0, -12])) }
        animator.changeControl(.animatorFill) { $0.enabled = true }
        animator.changeControl(.animatorStroke) { $0.enabled = true; $0.number = AnimatedValue(ComponentValue(values: [1, 1, 0.3, 1])) }
        // From the top, clockwise round the outside, as in Illustrator.
        text.changeControl(.textAlign) { $0.choice = TextAlign.left.rawValue }
        // And flipped: inside, the other way round.
        var inside = Effect(kind: .text)
        inside.text = TextContent(string: "flipped inside")
        inside.changeControl(.fontSize) { $0.setComponent(0, to: 36, at: .zero) }
        inside.changeControl(.textAlign) { $0.choice = TextAlign.left.rawValue }
        inside.changeControl(.textOnPath) { $0.choice = OnOff.on.rawValue }
        inside.changeControl(.pathFlip) { $0.choice = OnOff.on.rawValue }
        inside.changeControl(.fill) { $0.number = AnimatedValue(ComponentValue(values: [0.6, 0.9, 1, 1])) }
        let steps = StackFolding.steps(
            effects: [circle, text, animator, inside], anchorPoint: AnimatedValue(.zero), at: .zero, center: CGPoint(x: 350, y: 350)
        )
        var paints: [(area: CGPath, color: [Double])] = []
        for case .shape(let shape) in steps { paints += shape.paints.map { ($0.area, $0.color) } }
        try SnapshotSupport.render(
            Canvas { context, _ in
                for paint in paints where paint.color.count == 4 {
                    context.fill(
                        Path(paint.area),
                        with: .color(Color(.sRGB, red: paint.color[0], green: paint.color[1], blue: paint.color[2], opacity: paint.color[3]))
                    )
                }
            }
            .background(Color.black),
            "text-on-path", size: CGSize(width: 700, height: 700)
        )
    }

    /// The inspector for a shape layer: a rounded rectangle's size, corners
    /// and position, then its fill and a dashed outside stroke.
    @Test func shapeInspector() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: t)
        let shape = try #require(added)
        project.editClip(shape.clipID, in: t) { clip in
            clip.effects[0].changeControl(.cornerRadius) { $0.setComponent(0, to: 24, at: .zero) }
            clip.effects[0].changeControl(.fill) { $0.number = AnimatedValue(ComponentValue(values: [0.2, 0.5, 0.9, 0.75])) }
            clip.effects[0].changeControl(.stroke) { $0.number = AnimatedValue(ComponentValue(values: [1, 1, 1, 1])) }
            clip.effects[0].changeControl(.strokeWidth) { $0.setComponent(0, to: 8, at: .zero) }
            clip.effects[0].changeControl(.strokeEdge) { $0.choice = StrokeEdge.outside.rawValue }
            clip.effects[0].changeControl(.dash) { $0.number = AnimatedValue(ComponentValue(values: [20, 10])) }
        }
        let clip = try #require(project.clipAndLayer(shape.clipID, in: t)?.clip)
        try SnapshotSupport.render(
            InspectorPanel(
                project: .constant(project), timelineID: t,
                selection: TimelineSelection(timelineID: t, layerID: shape.layerID, timelineClipID: shape.clipID),
                info: project.resolvedInfo(for: clip), timelineClip: clip, playheadTime: .zero, onSeek: { _ in }, onDeleteSelection: {}
            ),
            "shape-inspector", size: CGSize(width: 340, height: 820)
        )
    }

    /// The inspector for a Solid: its Color and Size in one group, with Fit
    /// to Frame under them, and no Fill & Stroke.
    @Test func solidInspector() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let added = project.addShapeLayer(.solid, to: t)
        let solid = try #require(added)
        project.editClip(solid.clipID, in: t) { clip in
            clip.effects[0].changeControl(.solidColor) { $0.number = AnimatedValue(ComponentValue(values: [0.9, 0.4, 0.2, 1])) }
        }
        let clip = try #require(project.clipAndLayer(solid.clipID, in: t)?.clip)
        try SnapshotSupport.render(
            InspectorPanel(
                project: .constant(project), timelineID: t,
                selection: TimelineSelection(timelineID: t, layerID: solid.layerID, timelineClipID: solid.clipID),
                info: project.resolvedInfo(for: clip), timelineClip: clip, playheadTime: .zero, onSeek: { _ in }, onDeleteSelection: {}
            ),
            "solid-inspector", size: CGSize(width: 340, height: 520)
        )
    }

    /// The inspector for an imported SVG: its Size and Position, no Fill
    /// & Stroke, and the note naming the file and what it doesn't draw.
    @Test func svgInspector() throws {
        let art = try SVGReader.read(Data(#"""
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 100">
              <rect width="200" height="100" fill="#3366cc"/>
              <text x="10" y="50">Title</text>
              <image href="photo.png" width="20" height="20"/>
            </svg>
            """#.utf8), name: "Logo")
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let added = project.addVectorLayer(art, to: t)
        let shape = try #require(added)
        let clip = try #require(project.clipAndLayer(shape.clipID, in: t)?.clip)
        try SnapshotSupport.render(
            InspectorPanel(
                project: .constant(project), timelineID: t,
                selection: TimelineSelection(timelineID: t, layerID: shape.layerID, timelineClipID: shape.clipID),
                info: project.resolvedInfo(for: clip), timelineClip: clip, playheadTime: .zero, onSeek: { _ in }, onDeleteSelection: {}
            ),
            "svg-inspector", size: CGSize(width: 340, height: 520)
        )
    }

    /// The inspector for a rectangle followed by a Stroke effect, its color
    /// on and moved out 12 pixels: the Stroke effect's group shows its
    /// color, then Width, Edge, Offset, Join, Cap and Dash, as a shape's
    /// Fill & Stroke does, without the Fill.
    @Test func strokeEffectInspector() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: t)
        let shape = try #require(added)
        _ = project.addEffect(.stroke, toClip: shape.clipID, in: t)
        project.editClip(shape.clipID, in: t) { clip in
            guard let index = clip.effects.firstIndex(where: { $0.kind == .stroke }) else { return }
            clip.effects[index].changeControl(.stroke) { $0.enabled = true; $0.number = AnimatedValue(ComponentValue(values: [1, 0.8, 0.2, 1])) }
            clip.effects[index].changeControl(.strokeOffset) { $0.setComponent(0, to: 12, at: .zero) }
        }
        let clip = try #require(project.clipAndLayer(shape.clipID, in: t)?.clip)
        try SnapshotSupport.render(
            InspectorPanel(
                project: .constant(project), timelineID: t,
                selection: TimelineSelection(timelineID: t, layerID: shape.layerID, timelineClipID: shape.clipID),
                info: project.resolvedInfo(for: clip), timelineClip: clip, playheadTime: .zero, onSeek: { _ in }, onDeleteSelection: {}
            ),
            "stroke-effect-inspector", size: CGSize(width: 340, height: 1100)
        )
    }

    /// The inspector for a shape filled with a linear gradient of three
    /// stops, the middle one leaning, and stroked with a radial one: each
    /// color's paint menu, and under it the preview, the stop bar with its
    /// midpoints, the picked stop's color, opacity and location, Reverse,
    /// Distribute and Remove, and the repeat, blend and placement menus.
    @Test func shapeInspectorGradients() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let added = project.addShapeLayer(.ellipse, to: t)
        let shape = try #require(added)
        project.editClip(shape.clipID, in: t) { clip in
            clip.effects[0].changeControl(.fill) { fill in
                fill.number = AnimatedValue(ComponentValue(values: [0.95, 0.35, 0.2, 1]))
                fill.setPaint(.linear)
                fill.addGradientStop(at: 0.4, time: .zero)
                fill.editGradient(at: .zero) { $0.stops[1].color = [1, 0.85, 0.2, 1]; $0.stops[1].midpoint = 0.3 }
                fill.paint?.blend = .perceptual
            }
            clip.effects[0].changeControl(.stroke) { stroke in
                stroke.number = AnimatedValue(ComponentValue(values: [1, 1, 1, 1]))
                stroke.setPaint(.radial)
                stroke.paint?.repeats = .reflect
            }
            clip.effects[0].changeControl(.strokeWidth) { $0.setComponent(0, to: 6, at: .zero) }
        }
        let clip = try #require(project.clipAndLayer(shape.clipID, in: t)?.clip)
        // At a usual width, and as narrow as the panel goes, where the
        // settings wrap.
        for (name, width) in [("shape-inspector-gradients", 340.0), ("shape-inspector-gradients-narrow", 220)] {
            try SnapshotSupport.render(
                InspectorPanel(
                    project: .constant(project), timelineID: t,
                    selection: TimelineSelection(timelineID: t, layerID: shape.layerID, timelineClipID: shape.clipID),
                    info: project.resolvedInfo(for: clip), timelineClip: clip, playheadTime: .zero, onSeek: { _ in }, onDeleteSelection: {}
                ),
                name, size: CGSize(width: width, height: 1000)
            )
        }
    }

    /// A layer's parameter rows: Transform open with Position (keyframed,
    /// its value at the playhead, the keyframe buttons) and Opacity, whose
    /// clips differ ("Mixed"), and Color closed; beside them, the lanes
    /// with Position's keyframes on both clips.
    @Test func parameterRows() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let media = MediaClip(
            name: "Walk", kind: .video, url: nil, duration: CMTime(value: 10, timescale: 1), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        let imported = project.importClip(media, intoTimeline: t)
        let placed = try #require(imported)
        _ = project.addEffect(.transform, toClip: placed.clipID, in: t)
        _ = project.addEffect(.color, toClip: placed.clipID, in: t)
        let clip = try #require(project.clipAndLayer(placed.clipID, in: t)?.clip)
        let transform = try #require(clip.effects.first { $0.kind == .transform })
        project.editEffect(transform.id, ofClip: placed.clipID, in: t) { effect in
            effect.changeControl(.position) { control in
                control.number = AnimatedValue(ComponentValue(values: [0, 0]), keyframes: [
                    Keyframe(time: .zero, value: ComponentValue(values: [0, 0])),
                    Keyframe(time: CMTime(value: 2, timescale: 1), value: ComponentValue(values: [120, -40]), easeIn: .easy),
                ])
            }
        }
        var rows = TimelineParameterRows()
        rows.show(
            [ParameterRowKey(effectKind: .transform, ordinal: 0, control: .opacity), ParameterRowKey(effectKind: .color, ordinal: 0, control: .exposure)],
            on: [placed.clipID]
        )
        let layer = try #require(project.clipAndLayer(placed.clipID, in: t)?.layer)
        rows.setClosed(true, "color#0", on: layer.id)
        let groups = project.parameterRows(on: layer, rows: rows, addsKeyframed: true, selected: [])
        let time = CMTime(value: 1, timescale: 1)
        let view = HStack(alignment: .top, spacing: 0) {
            ParameterRowHeaders(
                groups: groups, isClosed: { rows.isClosed($0, on: layer.id) }, onToggle: { _, _ in },
                state: { row in
                    ParameterRowState(
                        values: row.key.control == ControlKind.opacity.rawValue ? nil : [60, -20], actingClipCount: 1,
                        isAnimated: row.key.control == ControlKind.position.rawValue,
                        keyframeTimes: row.key.control == ControlKind.position.rawValue ? [.zero, CMTime(value: 2, timescale: 1)] : [],
                        unit: " px", dragStep: 1, range: nil, componentNames: ["Δx", "Δy"]
                    )
                },
                onSetComponent: { _, _, _ in }, onToggleAnimated: { _ in }, onToggleKeyframe: { _ in }, onRemove: { _ in }, onSeek: { _ in },
                time: time
            )
            .frame(width: 300)
            ParameterRowLanes(
                groups: groups, isClosed: { rows.isClosed($0, on: layer.id) },
                lane: { row in ParameterLaneMarks(row.key, of: layer.clips, frame: CMTime(value: 1, timescale: 24)) { _ in "Walk" } }, currentTime: time, pixelsPerSecond: 80, width: 500,
                snap: { $0 }, onSeek: { _ in }, onEdit: { _, _, _ in }
            )
        }
        .background(Design.Surface.base.color)
        try SnapshotSupport.render(view, "parameter-rows", size: CGSize(width: 800, height: 120))
    }

    /// The ease templates as a keyframe's popover has them, with the side
    /// to pick, and as they are for footage, without those that go past
    /// their ends. At rest: every mark arrived, over its ticks.
    @Test func easeTemplates() throws {
        let view = HStack(alignment: .top, spacing: 12) {
            EaseTemplatePopover { _, _ in }
            EaseTemplatePopover(templates: EaseTemplate.between, asksSide: false) { _, _ in }
        }
        .padding(12)
        .background(Design.Surface.sunken.color)
        try SnapshotSupport.render(view, "ease-templates", size: CGSize(width: 1230, height: 360))
    }

    /// A keyframe on a clip's end and one on the next clip's first frame,
    /// each half of a diamond on the cut, between whole ones; under it, the
    /// halves eased and held.
    @Test func keyframesMeetingOnACut() throws {
        func lane(easedIn: Bool, holds: Bool) -> some View {
            let s = { (seconds: Int64) in CMTime(value: seconds, timescale: 1) }
            return KeyframeLane(
                marks: [
                    KeyframeMark(time: s(1), easedIn: false, easedOut: false),
                    KeyframeMark(time: s(2), easedIn: easedIn, easedOut: false, half: .ending, place: "end of Beach"),
                    KeyframeMark(time: s(2), easedIn: false, easedOut: easedIn, holds: holds, half: .starting, place: "start of Walk"),
                    KeyframeMark(time: s(3), easedIn: false, easedOut: false),
                ],
                currentTime: .zero, pixelsPerSecond: 40, width: 160, height: 24,
                snap: { $0 }, onSeek: { _ in }, onMove: { _, _, _ in }, onDelete: { _ in }, onEase: { _, _ in }
            )
        }
        let view = VStack(spacing: 4) {
            lane(easedIn: false, holds: false)
            lane(easedIn: true, holds: false)
            lane(easedIn: false, holds: true)
        }
        .background(Design.Surface.sunken.color)
        try SnapshotSupport.render(view, "keyframes-on-a-cut", size: CGSize(width: 160, height: 80))
    }

    /// The inspector for a Waveform clip drawing round-ended bars of the
    /// spectrum round a ring, by level: the Graph picker on top with none
    /// lit (no preset is set up so), Mode, Shape and Draw as icon buttons,
    /// its Sound, Shape and Draw settings,
    /// only those of a ring, Spectrum and bars, then Listen To and its Fill
    /// & Stroke, the fill a gradient.
    @Test func waveformInspector() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let added = project.addShapeLayer(.waveform, to: t)
        let shape = try #require(added)
        project.editClip(shape.clipID, in: t) { clip in
            clip.effects[0].changeControl(.waveMode) { $0.choice = WaveformMode.spectrum.rawValue }
            clip.effects[0].changeControl(.waveShape) { $0.choice = WaveformShape.radial.rawValue }
            clip.effects[0].changeControl(.waveDraw) { $0.choice = WaveformDraw.bars.rawValue }
            clip.effects[0].changeControl(.barEnds) { $0.choice = WaveformEnds.round.rawValue }
            clip.effects[0].changeControl(.waveColoring) { $0.choice = WaveformColoring.byLevel.rawValue }
            clip.effects[0].changeControl(.fill) { $0.setPaint(.angular) }
        }
        let clip = try #require(project.clipAndLayer(shape.clipID, in: t)?.clip)
        try SnapshotSupport.render(
            InspectorPanel(
                project: .constant(project), timelineID: t,
                selection: TimelineSelection(timelineID: t, layerID: shape.layerID, timelineClipID: shape.clipID),
                info: project.resolvedInfo(for: clip), timelineClip: clip, playheadTime: .zero, onSeek: { _ in }, onDeleteSelection: {}
            ),
            "waveform-inspector", size: CGSize(width: 340, height: 1100)
        )
    }

    /// The inspector at its narrowest: controls too wide to be beside their
    /// names under them, for a Waveform and text with gradients and a
    /// pattern's settings with some animated.
    @Test func narrowInspectors() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        func render(_ kind: EffectKind, _ name: String) throws {
            let added = project.addShapeLayer(kind, to: t)
            let shape = try #require(added)
            project.editClip(shape.clipID, in: t) { clip in
                clip.effects[0].changeControl(.fill) { $0.setPaint(.linear) }
                clip.effects[0].changeControl(.stroke) { $0.enabled = true }
            }
            let clip = try #require(project.clipAndLayer(shape.clipID, in: t)?.clip)
            try SnapshotSupport.render(
                InspectorPanel(
                    project: .constant(project), timelineID: t,
                    selection: TimelineSelection(timelineID: t, layerID: shape.layerID, timelineClipID: shape.clipID),
                    info: project.resolvedInfo(for: clip), timelineClip: clip, playheadTime: .zero, onSeek: { _ in }, onDeleteSelection: {}
                ),
                name, size: CGSize(width: 280, height: 1500)
            )
        }
        try render(.waveform, "narrow-waveform-inspector")
        try render(.text, "narrow-text-inspector")
        let made = project.addNewPattern(like: t)
        let id = try #require(made)
        _ = project.addShapeLayer(.ellipse, to: id)
        project.setLength(ofPattern: id, to: CMTime(value: 5, timescale: 1))
        project.editPattern(id) { pattern in
            pattern.arrange(.brick)
            for kind in [ControlKind.cellSize, .offsetRotation] { pattern.cell.changeControl(kind) { $0.number.setAnimated(true, at: .zero) } }
        }
        try SnapshotSupport.render(
            InspectorPanel(
                project: .constant(project), timelineID: id, info: nil, timelineClip: nil, playheadTime: .zero, onSeek: { _ in }, onDeleteSelection: {}
            ),
            "narrow-pattern-settings", size: CGSize(width: 280, height: 1000)
        )
    }

    /// The audio meter mid-song: left in the red with a held peak, right
    /// in the yellow, and the left clip lamp lit. Side by side at the
    /// editor's width with readings of other lengths, which move nothing.
    @Test func audioMeter() throws {
        // Read at about the time the snapshot is taken, so the bars
        // haven't fallen by then.
        let now = Date().timeIntervalSinceReferenceDate + 0.3
        var meter = MeterBallistics()
        meter.update(peak: SIMD2(1, 0.3), at: now - 0.5)
        meter.update(peak: SIMD2(0.5, 0.25), at: now)
        try SnapshotSupport.render(
            HStack(spacing: 8) {
                ForEach([-14.2, -14, -9.5, 0, -100.5, -Double.infinity], id: \.self) { loudness in
                    AudioMeterView(playback: PlaybackModel(), showing: meter, loudness: loudness)
                        .frame(width: AudioMeterView.columnWidth)
                }
            },
            "audio-meter", size: CGSize(width: 360, height: 300)
        )
    }

    /// The Brush picked in the viewer's rail, with ⊕ and ⊖ and its size
    /// beside the tools: adding, as it starts, and with Option held, when
    /// ⊖ is lit instead.
    @Test func subjectBrushRail() throws {
        let adding = ViewerCanvasState()
        adding.pick(.brush)
        let flipped = ViewerCanvasState()
        flipped.pick(.brush)
        flipped.isBrushFlipped = true
        let kept = UserDefaults.standard.object(forKey: Preferences.subjectBrushSize)
        defer { UserDefaults.standard.set(kept, forKey: Preferences.subjectBrushSize) }
        SubjectBrush.size = 40
        func rail(_ state: ViewerCanvasState) -> some View {
            HStack(spacing: Design.Space.close) {
                ViewerToolPicker(state: state, offersTape: true)
                ViewerToolOptions(state: state, tape: (PlaybackModel(), true))
            }
                .padding(.horizontal, Design.Space.rail)
                .padding(.vertical, Design.Space.close)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .rail(.raised)
        }
        try SnapshotSupport.render(
            VStack(spacing: 4) { rail(adding); rail(flipped) }
                .background(Design.Surface.base.color)
                .preferredColorScheme(.dark),
            "subject-brush-rail", size: CGSize(width: 520, height: 84)
        )
    }

    /// The brush over a Subject Mask whose View shows the Result, where
    /// what it paints can't be seen: no circle, and the chip offering to
    /// show the matte instead.
    @Test func subjectBrushOnResult() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: timelineID)
        let shape = try #require(added)
        let mask = Effect(kind: .subjectMask)
        project.editClip(shape.clipID, in: timelineID) { $0.effects.append(mask) }
        let frameSize = try #require(project.timeline(id: timelineID)).frameSize
        let selection = TimelineSelection(timelineID: timelineID, layerID: shape.layerID, timelineClipID: shape.clipID)
        let effects = EffectsPanelState()
        effects.select(effect: mask.id)
        let state = ViewerCanvasState()
        state.pick(.brush)
        let view = ZStack {
            Design.Surface.well.color
            ViewerCanvas(
                framing: ViewerFraming(), frameSize: frameSize, playback: PlaybackModel(),
                handles: ViewerHandlesSource(
                    project: .constant(project), timelineID: timelineID, selection: selection,
                    effectsState: effects, playhead: PlayheadState(), state: state
                )
            )
        }
        .environment(ProjectState(project))
        .preferredColorScheme(.dark)
        try SnapshotSupport.render(view, "subject-brush-on-result", size: CGSize(width: 640, height: 360))
    }

    /// Trace picked in the viewer's rail, with nothing found and with an
    /// outline waiting to be used.
    @Test func traceRail() throws {
        let ready = ViewerCanvasState()
        ready.pick(.trace)
        let found = ViewerCanvasState()
        found.pick(.trace)
        found.trace.proposal = TraceModel.Proposal(traced: InkFigure.outline(), onLine: 1, time: .zero)
        let marquee = ViewerCanvasState()
        marquee.pick(.marquee)
        marquee.maskJoin = .subtract
        let lasso = ViewerCanvasState()
        lasso.pick(.lasso)
        let shape = ViewerCanvasState()
        shape.pick(.shape)
        shape.drawnShape = .star
        func rail(_ state: ViewerCanvasState) -> some View {
            HStack(spacing: Design.Space.close) {
                ViewerToolPicker(state: state, offersTape: true)
                ViewerToolOptions(state: state, tape: (PlaybackModel(), true))
            }
                .padding(.horizontal, Design.Space.rail)
                .padding(.vertical, Design.Space.close)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .rail(.raised)
        }
        try SnapshotSupport.render(
            VStack(spacing: 4) { rail(ready); rail(found); rail(marquee); rail(lasso); rail(shape) }
                .background(Design.Surface.base.color)
                .preferredColorScheme(.dark),
            "trace-rail", size: CGSize(width: 580, height: 210)
        )
    }

    /// The Tool Options of each tool that has any.
    @Test func toolOptions() throws {
        let kinds: [ViewerTool] = [.trace, .pen, .lasso, .marquee, .shape, .brush]
        try SnapshotSupport.render(
            HStack(alignment: .top, spacing: 12) {
                ForEach([[kinds[0]], [kinds[1], kinds[2]], [kinds[3], kinds[4], kinds[5]]], id: \.self) { column in
                    VStack(spacing: 12) {
                        ForEach(column, id: \.self) { tool in
                            let state = ViewerCanvasState()
                            ViewerToolSettings(state: state).onAppear { state.pick(tool) }
                        }
                    }
                }
            }
            .padding(12)
            .background(Design.Surface.base.color),
            "tool-options", size: CGSize(width: 980, height: 460)
        )
    }

    /// Trace over a drawn figure: an outline traced most of the way, the
    /// rest found and dashed; one carried from another drawing that isn't
    /// sure; and the mask's own once it is kept.
    @Test func traceOutline() throws {
        let added = try halfDrawnPath()
        var project = added.project
        let timelineID = project.rootTimelineID
        let size = CGSize(width: InkFigure.width, height: InkFigure.height)
        project.timelines[0].frameSize = size
        let selection = TimelineSelection(timelineID: timelineID, layerID: added.layerID, timelineClipID: added.clipID)
        let outline = InkFigure.outline()
        let aim = try TraceTool.aim(in: project, PenTool.Setting(timelineID: timelineID, time: .zero, selection: selection)).get()
        let path = try #require(OutlineFitting.path(around: InkFigure.matte(outline)))
        let kept = TraceTool.project(of: aim, tracing: path, timelineID: timelineID)
        func canvas(_ project: EditingProject, _ proposal: TraceModel.Proposal?, effect: UUID? = nil) -> some View {
            let state = ViewerCanvasState(), effects = EffectsPanelState()
            state.tool = .trace
            state.trace.proposal = proposal
            if let effect { effects.select(effect: effect) }
            return ZStack {
                Image(decorative: InkFigure.image(), scale: 1).resizable()
                ViewerCanvas(
                    framing: ViewerFraming(fitMargin: 0), frameSize: size, playback: PlaybackModel(),
                    handles: ViewerHandlesSource(
                        project: .constant(project), timelineID: timelineID, selection: selection,
                        effectsState: effects, playhead: PlayheadState(), state: state
                    )
                )
            }
            .frame(width: 480, height: 270)
            .clipped()
        }
        try SnapshotSupport.render(
            VStack(spacing: 4) {
                canvas(project, TraceModel.Proposal(traced: Array(outline[..<230]), rest: Array(outline[230...]), onLine: 1, time: .zero))
                canvas(project, TraceModel.Proposal(traced: [], rest: outline, onLine: 0.72, time: .zero, from: .zero))
                canvas(kept, nil, effect: aim.target.effectID)
            }
            .environment(ProjectState(project))
            .preferredColorScheme(.dark),
            "trace-outline", size: CGSize(width: 480, height: 818)
        )
    }

    /// The Tape Scrubber picked in the viewer's rail, its dial beside the
    /// tools, ready, and dimmed while a timeline other than Main is open.
    @Test func tapeScrubber() throws {
        let playback = PlaybackModel()
        let state = ViewerCanvasState()
        state.pick(.tape)
        try SnapshotSupport.render(
            VStack(spacing: 0) {
                HStack(spacing: Design.Space.close) {
                    ViewerToolPicker(state: state, offersTape: true)
                    ViewerToolOptions(state: state, tape: (playback, true))
                }
                    .padding(.horizontal, Design.Space.rail)
                    .padding(.vertical, Design.Space.close)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .rail(.raised)
                HStack(spacing: Design.Space.close) {
                    ViewerToolPicker(state: state, offersTape: true)
                    ViewerToolOptions(state: state, tape: (playback, false))
                }
                    .padding(.horizontal, Design.Space.rail)
                    .padding(.vertical, Design.Space.close)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .rail(.raised)
            }
            .background(Design.Surface.base.color)
            .preferredColorScheme(.dark),
            "tape-scrubber", size: CGSize(width: 460, height: 80)
        )
    }

    /// Looped clips with the loop tool: whole iterations, a part at the end,
    /// iterations too short to mark, and one too narrow for its badge.
    @Test func loopedClips() throws {
        func looped(_ start: Double, _ length: Double, iteration: Double) -> TimelineClip {
            var clip = TimelineClip(
                source: .media(UUID()), startOffset: CMTime(seconds: start, preferredTimescale: 600),
                trimStart: .zero, trimEnd: CMTime(seconds: length, preferredTimescale: 600)
            )
            clip.loop = ClipLoop(start: .zero, length: CMTime(seconds: iteration, preferredTimescale: 600))
            return clip
        }
        // Slowing down in every iteration, with its speeds along the bar.
        var ramp = looped(0.5, 8, iteration: 2)
        ramp.time.speed = AnimatedValue(100, keyframes: [
            Keyframe(time: CMTime(seconds: 0.4, preferredTimescale: 600), value: 150.0),
            Keyframe(time: CMTime(seconds: 1.4, preferredTimescale: 600), value: 80.0),
        ])
        func block(_ clip: TimelineClip, selected: Bool = false) -> some View {
            var model = ClipBlockModel.sample(clip, selected: selected, height: 48, tool: .loop)
            model.fold = clip.loop?.fold
            return ClipBlockView(model: model, handlers: LiveClipHandlers(.inert()))
                .frame(width: 520, height: 48, alignment: .topLeading)
                .padding(Design.Space.close)
        }
        try SnapshotSupport.render(
            VStack(alignment: .leading, spacing: 0) {
                block(looped(0.5, 8, iteration: 2))
                block(looped(0.5, 6.6, iteration: 2), selected: true)
                block(looped(0.5, 9, iteration: 0.1))
                block(looped(0.5, 0.9, iteration: 0.3))
                block(ramp)
            }
            .background(Design.Surface.base.color)
            .preferredColorScheme(.dark),
            "looped-clips", size: CGSize(width: 560, height: 340)
        )
    }

    /// The timeline's tools with each one chosen, the loop tool's infinity
    /// sign last, and a clip retimed to 50% drawn with it: its
    /// edges are its handles, its label its speed.
    @Test func timelineToolsWithRetime() throws {
        func picker(_ tool: TimelineTool) -> some View {
            TimelineToolPicker(current: tool, tool: .constant(tool))
                .padding(Design.Space.close)
                .frame(maxWidth: .infinity, alignment: .leading)
                .rail(.raised)
        }
        let slowed = TimelineClip(
            source: .media(UUID()), startOffset: CMTime(value: 1, timescale: 2),
            trimStart: .zero, trimEnd: CMTime(value: 4, timescale: 1)
        )
        var retimed = slowed
        retimed.time.speed = AnimatedValue(50)
        try SnapshotSupport.render(
            VStack(alignment: .leading, spacing: 0) {
                ForEach(TimelineTool.allCases) { picker($0) }
                ClipBlockView(model: .sample(retimed, height: 48, tool: .retime), handlers: LiveClipHandlers(.inert()))
                    .frame(width: 520, height: 48, alignment: .topLeading)
                    .padding(Design.Space.close)
            }
            .background(Design.Surface.base.color)
            .preferredColorScheme(.dark),
            "timeline-tools-retime", size: CGSize(width: 560, height: 236)
        )
    }

    /// A clip's sound rows: a steady volume, and a pan keyframed from left
    /// to right with the playhead on its first keyframe.
    @Test func audioPropertyRows() throws {
        var pan = AnimatedValue(-60.0)
        pan.setAnimated(true, at: .zero)
        pan.set(40, at: CMTime(value: 2, timescale: 1))
        try SnapshotSupport.render(
            VStack(spacing: 6) {
                AudioPropertyRow(value: AnimatedValue(-4.5), time: .zero, onEdit: { _ in }, onSeek: { _ in })
                AudioPropertyRow(property: .pan, value: pan, time: .zero, onEdit: { _ in }, onSeek: { _ in }, onShowGraph: {})
            }
            .padding(8)
            .background(Design.Surface.overlay.color),
            "audio-property-rows", size: CGSize(width: 320, height: 70)
        )
    }

    /// The effects panel with two clips picked together: the banner saying
    /// it edits both, over the stack of the one it shows.
    @Test func pickedClipsEffectsPanel() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        var ids: [UUID] = []
        for name in ["Beach.mov", "Pier.mov"] {
            let media = MediaClip(name: name, kind: .video, url: URL(fileURLWithPath: "/dev/null"), duration: CMTime(value: 240, timescale: 24), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
            let added = project.importClip(media, intoTimeline: timelineID)
            let clipID = try #require(added).clipID
            project.editClip(clipID, in: timelineID) { $0.effects = [Effect(kind: .transform)] }
            ids.append(clipID)
        }
        let state = EffectsPanelState()
        state.pickedClips = EffectsPanelState.PickedClips(timelineID: timelineID, ids: Set(ids), lead: ids[0])
        try SnapshotSupport.render(
            EffectsPanel(
                project: .constant(project), timelineID: timelineID, selection: nil,
                playheadTime: .zero, state: state, onSeek: { _ in }, onSelectTransition: { _ in }
            ),
            "picked-clips-effects-panel", size: CGSize(width: 520, height: 420)
        )
    }

    /// The settings of an open pattern, still and with a keyframed Offset;
    /// a clip of it in the inspector and the effects panel; and the
    /// filmstrip of the clip, finished, with a mark at each restart.
    /// Every layout with the pattern's own art, once each is drawn.
    @Test func patternLayoutGallery() async throws {
        var project = EditingProject.empty
        let made = project.addNewPattern(like: project.rootTimelineID)
        let id = try #require(made)
        project.start(id, with: .bricks)
        let ellipse = project.addShapeLayer(.ellipse, to: id)
        let shape = try #require(ellipse)
        project.editClip(shape.clipID, in: id) { clip in
            clip.effects[0].changeControl(.shapeSize) { $0.number = AnimatedValue(ComponentValue(values: [90, 50])) }
            clip.effects[0].changeControl(.shapePosition) { $0.number = AnimatedValue(ComponentValue(values: [50, -20])) }
            clip.effects[0].changeControl(.fill) { $0.number = AnimatedValue(ComponentValue(values: [0.8, 0.25, 0.2, 1])) }
        }
        var pictures: [PatternArrangement: NSImage] = [:]
        for layout in PatternArrangement.offered {
            let picture = await PatternLayoutGallery.picture(of: id, as: layout, in: project, at: .zero)
            pictures[layout] = picture
        }
        let timeline = try #require(project.timeline(id: id))
        try SnapshotSupport.render(
            PatternLayoutGallery(project: project, timeline: timeline, selection: .brick, time: .zero, pictures: pictures) { _ in },
            "pattern-layout-gallery", size: CGSize(width: 520, height: 640)
        )
    }

    /// Each starter as it is drawn, to hold beside its picture.
    @Test func patternStarters() async throws {
        var drawn: [NSImage] = []
        for starter in PatternStarter.allCases {
            var project = EditingProject.empty
            let made = project.addNewPattern(like: project.rootTimelineID)
            let id = try #require(made)
            project.start(id, with: starter)
            let viewed = project.viewingPattern(id, as: PatternShowing(.pattern, in: project.timelines[0].frameSize))
            drawn.append(try #require(await TimelinePreviews().preview(of: id, in: viewed)?.image(at: .zero, height: 270)))
        }
        try SnapshotSupport.render(
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(480)), count: 2), spacing: 8) {
                ForEach(Array(drawn.enumerated()), id: \.offset) { Image(nsImage: $1).resizable().frame(width: 480, height: 270) }
            },
            "pattern-starters", size: CGSize(width: 980, height: 830)
        )
    }

    /// Each palette on a pattern's own art, and without any.
    @Test func patternPalettes() async throws {
        var project = EditingProject.empty
        let made = project.addNewPattern(like: project.rootTimelineID)
        let id = try #require(made), empty = try #require(project.timeline(id: id))
        try SnapshotSupport.render(
            PatternPaletteGallery(project: project, timeline: empty, selection: nil, time: .zero) { _ in },
            "pattern-palettes-empty", size: CGSize(width: 520, height: 360)
        )
        project.start(id, with: .dots)
        project.editPattern(id) { $0.arrange(.brick); $0.paint(.sunset) }
        var pictures: [PatternPalette: NSImage] = [:]
        for palette in PatternPalette.allCases {
            let picture = await PatternPaletteGallery.picture(of: id, in: palette, project, at: .zero)
            pictures[palette] = picture
        }
        let timeline = try #require(project.timeline(id: id))
        try SnapshotSupport.render(
            PatternPaletteGallery(project: project, timeline: timeline, selection: timeline.pattern?.palette, time: .zero, pictures: pictures) { _ in },
            "pattern-palettes", size: CGSize(width: 520, height: 360)
        )
    }

    /// A pattern's ripples: none, one open and one closed, and a layer that
    /// can be left out of them; and each start as it is drawn.
    @Test func patternRipples() async throws {
        var project = EditingProject.empty
        let made = project.addNewPattern(like: project.rootTimelineID)
        let id = try #require(made)
        project.start(id, with: .bricks)
        func group(_ name: String, open: Set<UUID>, height: CGFloat) throws {
            try SnapshotSupport.render(
                PatternRippleGroup(
                    project: .constant(project), timeline: try #require(project.timeline(id: id)), playhead: PlayheadState(), open: open, onSeek: { _ in }
                ).padding(8),
                name, size: CGSize(width: 340, height: height)
            )
        }
        try group("pattern-ripples-none", open: [], height: 120)
        project.addRipple(.color, toPattern: id)
        let added = project.addRipple(.turn, toPattern: id)
        let turn = try #require(added)
        project.editPattern(id) { setup in
            setup.changeEffect(turn) { ripple in
                ripple.changeControl(.rippleShift) { $0.number.setAnimated(true, at: .zero) }
            }
        }
        try group("pattern-ripples-settings", open: [turn], height: 760)
        try SnapshotSupport.render(
            CellReachGroup(project: .constant(project), timelineID: id, layerID: try #require(project.timeline(id: id)?.layers.first?.id)),
            "pattern-ripples-layer", size: CGSize(width: 340, height: 190)
        )
        var drawn: [NSImage] = []
        for start in PatternRippleStart.allCases {
            project.editPattern(id) { $0.ripples = [] }
            project.addRipple(start, toPattern: id)
            let viewed = project.viewingPattern(id, as: PatternShowing(.pattern, in: project.timelines[0].frameSize))
            drawn.append(try #require(await TimelinePreviews().preview(of: id, in: viewed)?.image(at: .zero, height: 270)))
        }
        try SnapshotSupport.render(
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(480)), count: 2), spacing: 8) {
                ForEach(Array(drawn.enumerated()), id: \.offset) { Image(nsImage: $1).resizable().frame(width: 480, height: 270) }
            },
            "pattern-ripples", size: CGSize(width: 980, height: 830)
        )
    }

    /// Alternating colors: their settings, and patterns drawn with them.
    @Test func patternColors() async throws {
        var drawn: [NSImage] = []
        for (arrangement, count) in [(PatternArrangement.layout(.grid), ColoringCount.two), (.brick, .three), (.layout(.hexagon), .three), (.layout(.kaleidoscope), .two)] {
            var project = EditingProject.empty
            let made = project.addNewPattern(like: project.rootTimelineID)
            let id = try #require(made)
            project.start(id, with: .dots)
            project.editPattern(id) { pattern in
                pattern.arrange(arrangement)
                pattern.cell.changeControl(.colorings) { $0.choice = count.rawValue }
                PatternSetupTests.set(.secondHue, [140], in: &pattern.cell)
                PatternSetupTests.set(.thirdTintAmount, [80], in: &pattern.cell)
                PatternSetupTests.set(.thirdBrightness, [100], in: &pattern.cell)
            }
            let viewed = project.viewingPattern(id, as: PatternShowing(.pattern, in: project.timelines[0].frameSize))
            drawn.append(try #require(await TimelinePreviews().preview(of: id, in: viewed)?.image(at: .zero, height: 270)))
            guard count == .three, arrangement == .brick else { continue }
            try SnapshotSupport.render(
                InspectorPanel(
                    project: .constant(project), timelineID: id, info: nil, timelineClip: nil, playheadTime: .zero, onSeek: { _ in }, onDeleteSelection: {}
                ),
                "pattern-colors-settings", size: CGSize(width: 340, height: 1000)
            )
            try SnapshotSupport.render(
                CellReachGroup(project: .constant(project), timelineID: id, layerID: try #require(project.timeline(id: id)?.layers.first?.id)),
                "pattern-colors-layer", size: CGSize(width: 340, height: 160)
            )
        }
        try SnapshotSupport.render(
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(480)), count: 2), spacing: 8) {
                ForEach(Array(drawn.enumerated()), id: \.offset) { Image(nsImage: $1).resizable().frame(width: 480, height: 270) }
            },
            "pattern-colors", size: CGSize(width: 980, height: 556)
        )
    }

    @Test func patterns() async throws {
        var project = EditingProject.empty
        let root = project.rootTimelineID
        let made = project.addNewPattern(like: root)
        let id = try #require(made)
        try SnapshotSupport.render(
            InspectorPanel(
                project: .constant(project), timelineID: id, info: nil, timelineClip: nil, playheadTime: .zero, onSeek: { _ in }, onDeleteSelection: {}
            ),
            "pattern-settings-new", size: CGSize(width: 340, height: 820)
        )
        let ellipse = project.addShapeLayer(.ellipse, to: id)
        project.editClip(try #require(ellipse).clipID, in: id) { clip in
            clip.effects[0].changeControl(.shapeSize) { $0.number = AnimatedValue(ComponentValue(values: [240, 200])) }
        }
        project.editPattern(id) { pattern in
            pattern.arrange(.brick)
            pattern.cell.changeControl(.cellSize) { $0.number = AnimatedValue(ComponentValue(values: [340, 300])) }
        }
        func settings(_ name: String) throws {
            try SnapshotSupport.render(
                InspectorPanel(
                    project: .constant(project), timelineID: id, info: nil, timelineClip: nil, playheadTime: .zero, onSeek: { _ in }, onDeleteSelection: {}
                ),
                name, size: CGSize(width: 340, height: 640)
            )
        }
        try settings("pattern-settings")
        let art = try #require(project.timeline(id: id)?.layers.first { !$0.clips.isEmpty })
        try SnapshotSupport.render(
            InspectorPanel(
                project: .constant(project), timelineID: id,
                selection: TimelineSelection(timelineID: id, layerID: art.id, timelineClipID: art.clips[0].id),
                info: .graphic(title: nil), timelineClip: art.clips[0], playheadTime: .zero, onSeek: { _ in }, onDeleteSelection: {}
            ),
            "pattern-art-inspector", size: CGSize(width: 340, height: 720)
        )
        // Repeated between its effects, on a layout that turns.
        var repeated = project
        repeated.editPattern(id) { $0.arrange(.layout(.pinwheel)) }
        repeated.editClip(art.clips[0].id, in: id) { clip in
            var move = Effect(kind: .transform)
            move.controls[0].number = AnimatedValue(ComponentValue(values: [40, 0]))
            clip.effects += [Effect(kind: EffectKind(package: "sepia")), Effect(kind: EffectKind(package: "directionalBlur")), move]
        }
        try SnapshotSupport.render(
            EffectsPanel(
                project: .constant(repeated), timelineID: id, selection: TimelineSelection(timelineID: id, layerID: art.id, timelineClipID: art.clips[0].id),
                playheadTime: .zero, state: EffectsPanelState(), onSeek: { _ in }, onSelectTransition: { _ in }
            ),
            "pattern-art-effects-panel", size: CGSize(width: 520, height: 820)
        )
        // What the Layout menu shows beside each name.
        try SnapshotSupport.render(
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(110)), count: 4), spacing: 12) {
                ForEach(PatternArrangement.offered, id: \.self) { layout in
                    VStack {
                        Image(nsImage: PatternLayoutPicture.image(layout))
                        Text(layout.name).font(Design.Typeface.micro)
                    }
                }
            }
            .padding()
            .background(Design.Surface.raised.color),
            "pattern-layout-pictures", size: CGSize(width: 500, height: 440)
        )
        project.setLength(ofPattern: id, to: CMTime(value: 1, timescale: 1))
        project.editPattern(id) { pattern in
            pattern.cell.changeControl(.offsetPosition) { control in
                control.number.setAnimated(true, at: .zero)
                control.number.set(ComponentValue(values: [340, 0]), at: CMTime(value: 1, timescale: 1))
            }
        }
        try settings("pattern-settings-animated")
        let embedded = project.embedTimeline(id, intoTimeline: root)
        let placed = try #require(embedded)
        project.editClip(placed.clipID, in: root) { clip in
            clip.trimEnd = CMTime(value: 5, timescale: 2)
            clip.effects[0].setPatternSize(isOwn: true, in: CGSize(width: 800, height: 600))
        }
        let clip = try #require(project.clipAndLayer(placed.clipID, in: root)?.clip)
        let selection = TimelineSelection(timelineID: root, layerID: placed.layerID, timelineClipID: placed.clipID)
        let playhead = PlayheadState(time: .zero)
        try SnapshotSupport.render(
            VStack {
                PatternClipInspectorGroup(project: .constant(project), timelineID: root, clip: clip, playhead: playhead, showsContents: true) { _ in }
                InspectorPanel(
                    project: .constant(project), timelineID: root, selection: selection, info: project.resolvedInfo(for: clip), timelineClip: clip,
                    playheadTime: .zero, onSeek: { _ in }, onDeleteSelection: {}
                )
            }
            .padding(8),
            "pattern-clip-inspector", size: CGSize(width: 340, height: 820)
        )
        try SnapshotSupport.render(
            EffectsPanel(
                project: .constant(project), timelineID: root, selection: selection,
                playheadTime: .zero, state: EffectsPanelState(), onSeek: { _ in }, onSelectTransition: { _ in }
            ),
            "pattern-clip-effects-panel", size: CGSize(width: 520, height: 620)
        )
        let previews = NestedTimelinePreviews()
        previews.projectChanged(project)
        let preview = try #require(previews.preview(of: id))
        _ = await preview.image(at: .zero, height: 40)
        for frame in 1..<24 { _ = await preview.image(at: CMTime(value: Int64(frame), timescale: 24), height: 40) }
        try SnapshotSupport.render(
            VStack(spacing: 8) {
                ForEach(AfterItsEnd.allCases) { mode in
                    ClipThumbnails(
                        clip: clip, footage: .timeline(id, frame: CMTime(value: 1, timescale: 24)), fold: SourceFold(mode: mode, length: CMTime(value: 1, timescale: 1)),
                        pixelsPerSecond: 200, liveX: 0, drawnX: 0, width: 500, height: 40
                    )
                }
            }
            .padding(8)
            .background(Design.Surface.well.color)
            .environment(previews),
            "pattern-filmstrips", size: CGSize(width: 520, height: 152)
        )
    }

    /// The Time group of an animated picture's clip, with After Its End,
    /// and its filmstrip under Loop, with a mark at each restart, and Stop.
    @Test func afterItsEnd() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-after-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Loop.gif")
        try AnimatedFixtures.gif([3, 4, 5, 7].map { .fill($0, delay: 25) }).write(to: url)
        let media = try await MediaImporter.importClip(at: url, packageURL: nil)
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.importClip(media, intoTimeline: timelineID)
        let placed = try #require(added)
        project.editClip(placed.clipID, in: timelineID) {
            $0.trimEnd = CMTime(value: 5, timescale: 2)
            $0.afterItsEnd = .hold
        }
        try SnapshotSupport.render(
            EffectsPanel(
                project: .constant(project), timelineID: timelineID,
                selection: TimelineSelection(timelineID: timelineID, layerID: placed.layerID, timelineClipID: placed.clipID),
                playheadTime: .zero, state: EffectsPanelState(), onSeek: { _ in }, onSelectTransition: { _ in }
            ),
            "after-its-end-effects-panel", size: CGSize(width: 520, height: 420)
        )
        let clip = try #require(project.clipAndLayer(placed.clipID, in: timelineID)?.clip)
        // Kept in memory first, since a render doesn't wait for them.
        for tenth in 0..<10 {
            _ = await FrameThumbnails.image(url: url, time: CMTime(value: Int64(tenth), timescale: 10), height: 40)
        }
        try SnapshotSupport.render(
            VStack(spacing: 8) {
                ForEach(AfterItsEnd.allCases) { mode in
                    let shown = { var shown = clip; shown.afterItsEnd = mode; return shown }()
                    ClipThumbnails(clip: shown, footage: .file(media), fold: shown.sourceFold(in: media), pixelsPerSecond: 200, liveX: 0, drawnX: 0, width: 500, height: 40)
                }
            }
            .padding(8)
            .background(Design.Surface.well.color),
            "after-its-end-filmstrips", size: CGSize(width: 520, height: 152)
        )
    }

    /// The effects panel for a clip with a key nothing restores the lines
    /// of, so with its Restore Lines button, and below it a Luma Key whose
    /// lines a Restore Lines does, so without.
    @Test func restoreLinesEffectsPanel() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let media = MediaClip(name: "Beach.mov", kind: .video, url: URL(fileURLWithPath: "/dev/null"), duration: CMTime(value: 240, timescale: 24), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
        let added = project.importClip(media, intoTimeline: timelineID)
        let placed = try #require(added)
        let key = Effect(kind: try #require(EffectKind(rawValue: "chromaKey"))), luma = Effect(kind: try #require(EffectKind(rawValue: "lumaKey")))
        project.editClip(placed.clipID, in: timelineID) { $0.effects = [key, luma] }
        project.restoreLines(cutBy: luma.id, onClip: placed.clipID, in: timelineID)
        try SnapshotSupport.render(
            EffectsPanel(
                project: .constant(project), timelineID: timelineID,
                selection: TimelineSelection(timelineID: timelineID, layerID: placed.layerID, timelineClipID: placed.clipID),
                playheadTime: .zero, state: EffectsPanelState(), onSeek: { _ in }, onSelectTransition: { _ in }
            ),
            "restore-lines-effects-panel", size: CGSize(width: 520, height: 900)
        )
    }

    /// A Combined Mask with a region, a part taken away and one switched
    /// off, the picked part's settings showing.
    @Test func combinedMaskEffectsPanel() throws {
        var project = EditingProject.empty
        let id = project.rootTimelineID
        let media = MediaClip(name: "Beach.mov", kind: .video, url: URL(fileURLWithPath: "/dev/null"), duration: CMTime(value: 240, timescale: 24), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
        let added = project.importClip(media, intoTimeline: id)
        let placed = try #require(added)
        let made = project.addEffect(.combinedMask, toClip: placed.clipID, in: id)
        let mask = try #require(made)
        let box = try #require(EffectKind(rawValue: "rectangleMask")), key = try #require(EffectKind(rawValue: "chromaKey"))
        project.addMaskPart(.subjectMask, to: mask, ofClip: placed.clipID, in: id)
        let region = project.addMaskPart(box, to: mask, ofClip: placed.clipID, in: id)
        project.addMaskPart(key, to: mask, within: region, ofClip: placed.clipID, in: id)
        let path = project.addMaskPart(.pathMask, .subtract, to: mask, ofClip: placed.clipID, in: id)
        project.editEffect(try #require(region), ofClip: placed.clipID, in: id) { $0.name = "Hand" }
        let off = project.addMaskPart(.pathMask, .difference, to: mask, ofClip: placed.clipID, in: id)
        project.editEffect(try #require(off), ofClip: placed.clipID, in: id) { $0.enabled = false }
        let state = EffectsPanelState()
        state.select(effect: path)
        state.expandedParts = [try #require(path)]
        try SnapshotSupport.render(
            EffectsPanel(
                project: .constant(project), timelineID: id,
                selection: TimelineSelection(timelineID: id, layerID: placed.layerID, timelineClipID: placed.clipID),
                playheadTime: .zero, state: state, onSeek: { _ in }, onSelectTransition: { _ in }
            ),
            "combined-mask-effects-panel", size: CGSize(width: 520, height: 700)
        )
    }

    /// The Mask Designer open in the editor on a mask with a region holding
    /// a key and a part taken away: its card along the bottom, the viewer
    /// above it lit and the rest dimmed.
    @Test func maskDesigner() throws {
        var project = EditingProject.empty
        let id = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: id)
        let placed = try #require(added)
        let made = project.addEffect(.combinedMask, toClip: placed.clipID, in: id)
        let mask = try #require(made)
        let box = try #require(EffectKind(rawValue: "rectangleMask")), luma = try #require(EffectKind(rawValue: "lumaKey"))
        let region = project.addMaskPart(box, to: mask, ofClip: placed.clipID, in: id)
        project.addMaskPart(luma, to: mask, within: region, ofClip: placed.clipID, in: id)
        project.addMaskPart(.pathMask, .subtract, to: mask, ofClip: placed.clipID, in: id)
        // Outside it, for the row that brings them in.
        project.addEffect(.pathMask, toClip: placed.clipID, in: id)
        project.addEffect(.pathMask, toClip: placed.clipID, in: id)
        project.redrawShape(of: try #require(region), at: CMTime(value: 24, timescale: 24), ofClip: placed.clipID, in: id)
        let selection = TimelineSelection(timelineID: id, layerID: placed.layerID, timelineClipID: placed.clipID)
        let state = EffectsPanelState()
        state.select(effect: region)
        state.expandedParts = [try #require(region)]
        let hud = KeyframeGraphHUDs()
        hud.update(project: project)
        let playhead = PlayheadState(time: .zero)
        hud.showMaskDesigner(KeyframeDesignerKey(timelineID: id, clipID: placed.clipID), mask: mask) { design, _ in
            MaskDesigner(hud: hud, design: design, timelineID: id, effects: state, canvas: ViewerCanvasState(), playhead: playhead) {
                EffectsPanel(
                    project: .constant(project), timelineID: id, selection: selection, playhead: playhead, state: state,
                    onSeek: { _ in }, onSelectTransition: { _ in }, onlyEffect: design.maskID
                )
            }
        }
        defer { hud.closeAll() }
        hud.designerCard?.liveFrame = CGRect(x: 330, y: 50, width: 700, height: 420)
        let editor = EditorView(
            project: .constant(project), history: ProjectHistory(project: project), analysis: AssetAnalysis(),
            replacement: MediaReplacementController(), packageURL: nil
        )
        .overlay { DraftCardStage(card: hud.designerCard) }
        try SnapshotSupport.render(editor, "mask-designer-card", size: CGSize(width: 1500, height: 900))
        // As narrow as the window gets.
        try SnapshotSupport.render(DraftCardStage(card: hud.designerCard), "mask-designer-card-narrow", size: CGSize(width: 1100, height: 490))
    }

    /// The Mask Designer on a mask with nothing in it: the ways to start
    /// one, Lasso picked; and at the card's least height, as narrow as the
    /// window gets.
    @Test func maskDesignerStart() throws {
        var project = EditingProject.empty
        let id = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: id)
        let placed = try #require(added)
        let made = project.addEffect(.combinedMask, toClip: placed.clipID, in: id)
        let mask = try #require(made)
        let state = EffectsPanelState(), canvas = ViewerCanvasState()
        state.select(effect: mask)
        canvas.tool = .lasso
        let hud = KeyframeGraphHUDs()
        hud.update(project: project)
        hud.showMaskDesigner(KeyframeDesignerKey(timelineID: id, clipID: placed.clipID), mask: mask) { design, _ in
            MaskDesigner(hud: hud, design: design, timelineID: id, effects: state, canvas: canvas, playhead: PlayheadState(time: .zero)) { EmptyView() }
        }
        defer { hud.closeAll() }
        try SnapshotSupport.render(DraftCardStage(card: hud.designerCard), "mask-designer-start", size: CGSize(width: 1400, height: 490))
        try SnapshotSupport.render(DraftCardStage(card: hud.designerCard), "mask-designer-start-least", size: CGSize(width: 1100, height: 370))
    }

    /// The row that adds a part, with a tool that draws picked: how the next
    /// shape joins, and after Redraw; as wide as the least window, and less.
    @Test func maskAddBar() throws {
        let canvas = ViewerCanvasState()
        canvas.designing = ViewerDesigning(mask: PenTool.DesignedMask(clipID: UUID(), maskID: UUID()))
        canvas.pick(.lasso)
        let rows = VStack(spacing: 0) {
            MaskAddBar(canvas: canvas, redrawing: nil) { _ in }
            MaskAddBar(canvas: canvas, redrawing: "Path Mask") { _ in }
        }
        .rail(.raised)
        try SnapshotSupport.render(rows, "mask-add-bar", size: CGSize(width: 1084, height: 64))
        try SnapshotSupport.render(rows, "mask-add-bar-narrow", size: CGSize(width: 760, height: 64))
    }

    /// The Mask Designer on footage, its strip of the shot's drawings found:
    /// a box redrawn on the last, which the first two share.
    @Test func maskDesignerStrip() async throws {
        let fixture = try await InkFixture()
        defer { fixture.cleanUp() }
        var project = fixture.project
        let id = fixture.timelineID
        let made = project.addEffect(.combinedMask, toClip: fixture.clipID, in: id)
        let mask = try #require(made)
        let box = try #require(EffectKind(rawValue: "rectangleMask"))
        let added = project.addMaskPart(box, to: mask, ofClip: fixture.clipID, in: id)
        let part = try #require(added)
        project.editEffect(part, ofClip: fixture.clipID, in: id) { effect in
            // Smaller than the movie's frame, so that it cuts something.
            for index in effect.controls.indices where effect.controls[index].kind.savedName == "maskSize" {
                effect.controls[index].number.value = ComponentValue(values: [240, 240])
            }
        }
        project.redrawShape(of: part, at: CMTime(value: 6, timescale: 24), ofClip: fixture.clipID, in: id)
        let state = EffectsPanelState()
        state.select(effect: part)
        let hud = KeyframeGraphHUDs()
        hud.update(project: project)
        let playhead = PlayheadState(time: .zero)
        hud.showMaskDesigner(KeyframeDesignerKey(timelineID: id, clipID: fixture.clipID), mask: mask) { design, _ in
            MaskDesigner(hud: hud, design: design, timelineID: id, effects: state, canvas: ViewerCanvasState(), playhead: playhead) {
                EffectsPanel(
                    project: .constant(project), timelineID: id, selection: fixture.selection, playhead: playhead, state: state,
                    onSeek: { _ in }, onSelectTransition: { _ in }, onlyEffect: design.maskID
                )
            }
        }
        defer { hud.closeAll() }
        let drawings = try #require(hud.maskDesign?.drawings)
        drawings.follow(MaskDrawings.Subject(project: project, timelineID: id, clipID: fixture.clipID, maskID: mask))
        try await waitUntil("the drawings to be found") { drawings.isDone }
        try await SnapshotSupport.render(
            DraftCardStage(card: hud.designerCard), "mask-designer-strip", size: CGSize(width: 1100, height: 590), settle: .seconds(2)
        )
    }

    /// The Text Designer over the editor: its Text page, which a text with
    /// no motions yet opens on; the ready-made motions; its Motion page, the
    /// words over the letters' chart and the motion's settings; and as
    /// narrow as the window gets.
    @Test func textDesigner() throws {
        var project = EditingProject.empty
        let id = project.rootTimelineID
        let added = project.addShapeLayer(.text, to: id)
        let placed = try #require(added)
        let text = try #require(project.clipAndLayer(placed.clipID, in: id)?.clip.effects.first { $0.kind == .text }).id
        project.editEffect(text, ofClip: placed.clipID, in: id) { $0.text?.string = "Animation meets video" }
        let selection = TimelineSelection(timelineID: id, layerID: placed.layerID, timelineClipID: placed.clipID)
        let key = KeyframeDesignerKey(timelineID: id, clipID: placed.clipID)

        func render(_ project: EditingProject, picked: UUID, _ name: String, size: CGSize) throws {
            let state = EffectsPanelState()
            state.select(effect: picked)
            let hud = KeyframeGraphHUDs()
            hud.update(project: project)
            let playhead = PlayheadState(time: .zero)
            hud.showEffectDesigner(.text, key, effect: text) { _, _ in
                TextDesigner(hud: hud, key: key, textID: text, effects: state, playhead: playhead) { shown in
                    EffectsPanel(
                        project: .constant(project), timelineID: id, selection: selection, playhead: playhead, state: state,
                        onSeek: { _ in }, onSelectTransition: { _ in }, onlyEffect: shown
                    )
                }
            }
            defer { hud.closeAll() }
            hud.designerCard?.liveFrame = CGRect(origin: .zero, size: size)
            try SnapshotSupport.render(DraftCardStage(card: hud.designerCard), name, size: size)
        }
        try render(project, picked: text, "text-designer-empty", size: CGSize(width: 1300, height: 450))
        try SnapshotSupport.render(
            TextMotionGallery { _ in }.background(Design.Surface.base.color).preferredColorScheme(.dark),
            "text-designer-gallery", size: CGSize(width: 1300, height: 410)
        )
        let wave = project.addTextMotion(.wave, toText: text, ofClip: placed.clipID, in: id)
        try render(project, picked: try #require(wave), "text-designer-behavior", size: CGSize(width: 1300, height: 450))
        try render(project, picked: try #require(wave), "text-designer-narrow", size: CGSize(width: 1000, height: 360))
        let rise = project.addTextMotion(.riseIn, toText: text, ofClip: placed.clipID, in: id)
        let riseID = try #require(rise)
        let motion = try #require(project.clipAndLayer(placed.clipID, in: id)?.clip.effects.first(id: riseID))
        project.slideTextMotion(riseID, by: 0.4, from: motion, at: .zero, ofClip: placed.clipID, in: id)
        try render(project, picked: try #require(rise), "text-designer-animator", size: CGSize(width: 1300, height: 450))
        // Its Text page, with motions there already.
        try render(project, picked: text, "text-designer-text", size: CGSize(width: 1300, height: 490))
    }

    /// The Shape Designer over the editor: three shapes, two of them
    /// joined and picked; a path with three of its points picked; and as
    /// narrow as the window gets.
    @Test func shapeDesigner() throws {
        var project = EditingProject.empty
        let id = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: id)
        let placed = try #require(added)
        var path = Effect(kind: .path)
        path.changeControl(.path) {
            $0.setPath(FreePath(vertices: [(-300, 200), (-200, -200), (100, -260), (320, 40), (120, 240)].map {
                FreePath.Vertex(CGPoint(x: $0.0, y: $0.1))
            }, closed: true), at: .zero)
        }
        var ellipse = Effect(kind: .ellipse), star = Effect(kind: .star)
        ellipse.combining = .subtract
        star.enabled = false
        let first = try #require(project.clipAndLayer(placed.clipID, in: id)?.clip.designedShapes.first).id
        project.editClip(placed.clipID, in: id) { $0.effects += [ellipse, star, path] }
        project.editEffect(first, ofClip: placed.clipID, in: id) { $0.changeControl(.fill) { $0.setPaint(.linear) } }
        let selection = TimelineSelection(timelineID: id, layerID: placed.layerID, timelineClipID: placed.clipID)
        let key = KeyframeDesignerKey(timelineID: id, clipID: placed.clipID)

        func render(picked: [UUID], control: UUID? = nil, points: Set<Int> = [], _ name: String, size: CGSize) throws {
            let state = EffectsPanelState(), canvas = ViewerCanvasState()
            state.select(effect: picked.last, control: control)
            canvas.shapePicks.selectAll(in: picked)
            canvas.pickPoints(points, of: path.id, count: 5)
            let hud = KeyframeGraphHUDs()
            hud.update(project: project)
            let playhead = PlayheadState(time: .zero)
            hud.showEffectDesigner(.shape, key, effect: first) { _, _ in
                ShapeDesigner(hud: hud, key: key, effects: state, canvas: canvas, playhead: playhead) { shown in
                    EffectsPanel(
                        project: .constant(project), timelineID: id, selection: selection, playhead: playhead, state: state,
                        onSeek: { _ in }, onSelectTransition: { _ in }, onlyEffect: shown, controlWidth: 400
                    )
                }
            }
            defer { hud.closeAll() }
            hud.designerCard?.liveFrame = CGRect(origin: .zero, size: size)
            // In an overlay, as the editor has it, which changes how
            // SwiftUI lays out views no stack holds.
            try SnapshotSupport.render(Color.clear.overlay { DraftCardStage(card: hud.designerCard) }, name, size: size)
        }
        try render(picked: [first, ellipse.id], "shape-designer-combined", size: CGSize(width: 1300, height: 450))
        try render(picked: [path.id], points: [0, 1, 2], "shape-designer-points", size: CGSize(width: 1300, height: 450))
        // Two in a group, which a third is cut out of, picked with it.
        let plain = project
        project.editClip(placed.clipID, in: id) { clip in
            clip.effects.removeAll { $0.id == star.id }
            var other = Effect(kind: .ellipse), cut = Effect(kind: .star)
            other.name = "Ellipse 2"
            cut.combining = .subtract
            for index in clip.effects.indices { clip.effects[index].combining = .separate }
            clip.effects.insert(contentsOf: [other], at: 1)
            for index in 0...1 { clip.effects[index].shapeGroup = ShapeGroup(id: placed.clipID, name: "Group 1") }
            clip.effects.insert(cut, at: 2)
        }
        let grouped = project.clipAndLayer(placed.clipID, in: id)?.clip.effects.prefix(2).map(\.id) ?? []
        try render(picked: grouped, "shape-designer-group", size: CGSize(width: 1300, height: 450))
        project = plain
        try render(picked: [first], "shape-designer-narrow", size: CGSize(width: 1000, height: 360))
        // Nothing picked: the timeline stays to the right of the list.
        try render(picked: [], "shape-designer-none", size: CGSize(width: 1300, height: 450))
        // Text among them, with its words and font.
        let text = project.addEffect(.text, toClip: placed.clipID, in: id)
        try render(picked: [try #require(text)], "shape-designer-text", size: CGSize(width: 1300, height: 530))
        // Its gradient's stops, angle and settings, in what room there is.
        let fill = project.clipAndLayer(placed.clipID, in: id)?.clip.effect(id: first)?.control(.fill)?.id
        try render(picked: [first], control: fill, "shape-designer-gradient", size: CGSize(width: 1000, height: 530))
    }

    /// The Waveform Designer over the editor, hearing a tone at full scale:
    /// spectrum bars, a meter with its level over the last seconds and its
    /// response, a wave along a path, and as narrow as the window gets.
    @Test func waveformDesigner() async throws {
        let fixture = try WaveformFixture()
        let selection = TimelineSelection(timelineID: fixture.timelineID, layerID: fixture.layerID, timelineClipID: fixture.clipID)
        let key = fixture.key, waveID = fixture.waveID

        func render(_ name: String, size: CGSize, settle: Duration = .seconds(3), _ change: (inout WaveformFixture) -> Void) async throws {
            var fixture = fixture
            change(&fixture)
            let project = fixture.project
            let state = EffectsPanelState()
            state.select(effect: waveID)
            let hud = KeyframeGraphHUDs()
            hud.update(project: project)
            let time = CMTime(seconds: 5.5, preferredTimescale: 600)
            hud.playhead = time
            let playhead = PlayheadState(time: time)
            hud.showEffectDesigner(.waveform, key, effect: waveID) { _, _ in
                WaveformDesigner(hud: hud, key: key, waveID: waveID, effects: state) { shown in
                    EffectsPanel(
                        project: .constant(project), timelineID: key.timelineID, selection: selection, playhead: playhead, state: state,
                        onSeek: { _ in }, onSelectTransition: { _ in }, onlyEffect: shown
                    )
                }
            }
            defer { hud.closeAll() }
            hud.designerCard?.liveFrame = CGRect(origin: .zero, size: size)
            // The sound is heard off the main actor.
            try await SnapshotSupport.render(DraftCardStage(card: hud.designerCard), name, size: size, settle: settle)
        }
        let wide = CGSize(width: 1300, height: 490)
        // The tiles take longer than the charts.
        try await render("waveform-designer-bars", size: wide, settle: .seconds(8)) { $0.edit { WaveformGraph.bars.apply(to: &$0) } }
        try await render("waveform-designer-meter", size: wide) { fixture in
            fixture.edit { wave in
                WaveformGraph.meter.apply(to: &wave)
                for (kind, value) in [(ControlKind.waveAttack, 60.0), (.waveRelease, 300), (.wavePeakHold, 500)] {
                    wave.changeControl(kind) { $0.number = AnimatedValue(ComponentValue(values: [value])) }
                }
            }
        }
        try await render("waveform-designer-path", size: wide) { fixture in
            let clipID = fixture.clipID, timelineID = fixture.timelineID
            fixture.project.editClip(clipID, in: timelineID) { _ = $0.effects.addPathForWaveform(waveID) }
        }
        try await render("waveform-designer-narrow", size: CGSize(width: 1000, height: 400)) { $0.edit { WaveformGraph.bars.apply(to: &$0) } }

        // The tiles alone, of music, drawn before they are shown.
        let music = try WaveformFixture(music: true), sound = try #require(music.sound)
        let hud = KeyframeGraphHUDs()
        hud.update(project: music.project)
        let clip = try #require(music.project.clipAndLayer(music.clipID, in: music.timelineID)?.clip)
        let wave = try #require(clip.effect(id: music.waveID))
        for (name, tab) in [("waveform-graphs", WaveformTiles.Tab.graphs), ("waveform-styles", .styles)] {
            let tiles = WaveformTiles(.init(tab: tab, moment: .init(sound: sound, time: 5.5)))
            try SnapshotSupport.render(
                WaveformGallery(hud: hud, key: music.key, wave: wave, clip: clip, effects: EffectsPanelState(), tiles: tiles, tab: .constant(tab))
                    .background(Design.Surface.base.color),
                name, size: CGSize(width: 340, height: 520)
            )
        }
    }

    /// The Color Designer on a warm, dark shot: each scope, with a graded
    /// balance on the wheels; Curves' settings beside the parade; and as
    /// narrow as the window gets.
    @Test func colorDesigner() async throws {
        var made = try ColorDesignTests.solid([0.6, 0.55, 0.5, 1], [.color, #require(EffectKind(rawValue: "curves")), #require(EffectKind(rawValue: "levels"))])
        let main = made.project.rootTimelineID, clipID = made.clipID, colorID = made.ids[0]
        for (kind, values) in [(ControlKind.lift, [0.02, -0.03, 0.01, 0.05]), (.gamma, [1.1, 1, 1, 1]), (.gain, [1.2, 1.15, 1, 0.8])] {
            made.project.setNumbers(values, of: kind, ofEffect: colorID, clip: clipID, in: main, at: .zero)
        }
        let project = made.project
        let found = try #require(project.clipAndLayer(clipID, in: main))
        let selection = TimelineSelection(timelineID: main, layerID: found.layer.id, timelineClipID: clipID)
        let key = KeyframeDesignerKey(timelineID: main, clipID: clipID)
        // A sky over dark ground, with something red in it.
        let picture = ColorSample(width: 256, height: 144, colors: (0..<(256 * 144)).map { index in
            let x = Float(index % 256) / 255, y = Float(index / 256) / 143
            if x > 0.4, x < 0.5, y > 0.5, y < 0.8 { return SIMD4(0.72, 0.2 + x * 0.1, 0.18, 1) }
            return y < 0.6 ? SIMD4(0.35 + 0.35 * y + 0.1 * x, 0.5 + 0.25 * y, 0.82 - 0.2 * x, 1) : SIMD4(0.32 - 0.2 * x * y, 0.24 - 0.1 * x, 0.12, 1)
        })
        let scope = UserDefaults.standard.string(forKey: Preferences.colorScope)
        defer { UserDefaults.standard.set(scope, forKey: Preferences.colorScope) }

        func render(_ name: String, size: CGSize, _ scope: ColorScope, shows shown: UUID) async throws {
            UserDefaults.standard.set(scope.rawValue, forKey: Preferences.colorScope)
            let state = EffectsPanelState()
            state.select(effect: shown)
            let hud = KeyframeGraphHUDs()
            hud.update(project: project)
            let playhead = PlayheadState(time: .zero)
            hud.showEffectDesigner(.color, key, effect: colorID) { _, _ in
                ColorDesigner(hud: hud, key: key, colorID: colorID, effects: state, canvas: ViewerCanvasState(), picture: picture) { shown in
                    EffectsPanel(
                        project: .constant(project), timelineID: main, selection: selection, playhead: playhead, state: state,
                        onSeek: { _ in }, onSelectTransition: { _ in }, onlyEffect: shown
                    )
                }
            }
            defer { hud.closeAll() }
            hud.designerCard?.liveFrame = CGRect(origin: .zero, size: size)
            // The scope is worked out off the main actor.
            try await SnapshotSupport.render(DraftCardStage(card: hud.designerCard), name, size: size, settle: .seconds(1))
        }
        let wide = CGSize(width: 1300, height: 490)
        try await render("color-designer-waveform", size: wide, .waveform, shows: colorID)
        try await render("color-designer-parade", size: wide, .parade, shows: made.ids[1])
        try await render("color-designer-vectorscope", size: wide, .vectorscope, shows: colorID)
        try await render("color-designer-histogram", size: wide, .histogram, shows: colorID)
        try await render("color-designer-levels", size: wide, .histogram, shows: made.ids[2])
        try await render("color-designer-narrow", size: CGSize(width: 1000, height: 400), .vectorscope, shows: colorID)
    }

    /// The Transition Designer: an iris at a clip's open start with its
    /// kinds drawn from two pictures; a cut's push with a shaped curve,
    /// beside another at the clip's end; as narrow as the window gets; and
    /// the center's handle over a picture.
    @Test func transitionDesigner() async throws {
        // A street at dusk, and a face against the light.
        func picture(_ color: (Double, Double) -> SIMD3<Double>) -> SubjectPicture {
            SubjectPicture(width: 256, height: 144, pixels: (0..<(256 * 144)).flatMap { index -> [UInt8] in
                let made = color(Double(index % 256) / 255, Double(index / 256) / 143) * 255
                return [UInt8(made.z), UInt8(made.y), UInt8(made.x), 255]
            })
        }
        let street = picture { x, y in
            let isHouse = y > 0.35 + 0.12 * Double(Int(x * 6) % 3)
            let isWindow = isHouse && Int(x * 30) % 3 == 0 && Int(y * 20) % 3 == 0
            if isWindow { return SIMD3(0.95, 0.75, 0.35) }
            return isHouse ? SIMD3(0.12, 0.13, 0.22) : SIMD3(0.35 + 0.4 * y, 0.3 + 0.2 * y, 0.55)
        }
        let face = picture { x, y in
            let far = hypot((x - 0.55) * 1.78, y - 0.5)
            if far < 0.3 { return SIMD3(0.85 - far, 0.6 - far * 0.8, 0.45 - far * 0.6) }
            return SIMD3(0.95 - 0.3 * y, 0.8 - 0.25 * y, 0.55)
        }
        let pictures = TransitionPreview.Pair(before: street, after: face, frameSize: CGSize(width: 1920, height: 1080))

        func render(_ name: String, size: CGSize, _ project: EditingProject, clip clipID: UUID) async throws {
            let hud = KeyframeGraphHUDs(), key = KeyframeDesignerKey(timelineID: project.rootTimelineID, clipID: clipID)
            hud.update(project: project)
            hud.playhead = project.transitionSpan(at: .leading, of: clipID, in: project.rootTimelineID)?.time(at: 0.35) ?? .zero
            hud.showTransitionDesigner(key, edge: .leading) { _ in
                TransitionDesigner(hud: hud, key: key, canvas: ViewerCanvasState(), pictures: pictures)
            }
            defer { hud.closeAll() }
            hud.designerCard?.liveFrame = CGRect(origin: .zero, size: size)
            // The kinds are drawn off the main actor.
            try await SnapshotSupport.render(DraftCardStage(card: hud.designerCard), name, size: size, settle: .seconds(5))
        }

        var open = try ColorDesignTests.solid([0.2, 0.4, 0.6, 1], [])
        open.project.editClip(open.clipID, in: open.project.rootTimelineID) {
            $0.transitionIn = ClipTransition(kind: .iris, duration: ClipTransition.defaultDuration, curve: TransitionCurve(preset: .easyEase))
        }
        try await render("transition-designer-iris", size: CGSize(width: 1300, height: 450), open.project, clip: open.clipID)
        try await render("transition-designer-narrow", size: CGSize(width: 1000, height: 360), open.project, clip: open.clipID)

        var cut = EditingProject.empty
        let main = cut.rootTimelineID
        func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }
        let media = MediaClip(name: "Take", kind: .video, url: nil, duration: seconds(10), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
        let placed = cut.importClip(media, intoTimeline: main)
        let first = try #require(placed)
        cut.trimClipEnd(first.clipID, in: main, layer: first.layerID, to: seconds(4))
        var second = TimelineClip(source: .media(media.id), startOffset: seconds(4), trimStart: seconds(6), trimEnd: seconds(9))
        second.transitionOut = ClipTransition(kind: .crossDissolve, duration: seconds(1))
        cut.timelines[0].layers[0].clips.append(second)
        cut.setTransition(.push, at: .leading, of: second.id, in: main, layer: first.layerID)
        var curve = TransitionCurve(preset: .easyEase)
        curve.insertPoint(atTime: 0.5)
        curve.movePoint(1, to: CGPoint(x: 0.4, y: 0.75))
        cut.setTransitionCurve(curve, at: .leading, of: second.id, in: main, layer: first.layerID)
        try await render("transition-designer-cut", size: CGSize(width: 1300, height: 450), cut, clip: second.id)

        let mapping = ViewerMapping(frameSize: CGSize(width: 1920, height: 1080), wellSize: CGSize(width: 712, height: 441))
        let handle = ViewerCanvasState.PointHandle(name: "Center", at: { CGPoint(x: 0.6, y: 0.4) }, drag: { _ in }, end: {}, set: { _ in })
        try SnapshotSupport.render(
            ZStack {
                LinearGradient(colors: [.orange, .indigo], startPoint: .top, endPoint: .bottom)
                PointHandleOverlay(handle: handle, mapping: mapping, playback: PlaybackModel(), showsOtherPicture: false)
            },
            "transition-center", size: mapping.wellSize
        )
    }

    /// The Pattern Designer in an editor window: its card where the timeline
    /// is, with the pattern's settings beside it, the header resting, and the
    /// art with its neighbors dimmed in the viewer.
    @Test func patternDesigner() async throws {
        var (project, pattern) = PatternSetupTests.project()
        project.editPattern(pattern) { $0.arrange(PatternArrangement.offered[1]) }
        project.addRipple(.swell, toPattern: pattern)
        let state = ProjectState(project), history = ProjectHistory(project: project)
        history.current = { state.value }
        let design = PatternDesignController()
        design.connect(PatternDesignController.Editor(
            project: LiveProject(read: { state.value }, write: { state.value = $0 }), projectState: state, windowID: nil, history: history,
            shownTimeline: { project.rootTimelineID }, show: { _ in }, stopPlaying: {}
        ))
        design.open(pattern)
        defer { design.done() }
        let surface = TimelineEditorSurface(
            stored: .constant(project), timelineID: pattern, selection: .constant(nil), playback: PlaybackModel(), analysis: AssetAnalysis(),
            projectName: "Film"
        ) { Color.clear }
        .environment(state)
        .environment(\.projectHistory, history)
        .environment(RenderScheduler()).environment(MediaImports()).environment(BeatMatchController()).environment(MotionDesignController())
        .environment(BrowserSkim()).environment(SceneSplitter()).environment(UsesFinder()).environment(design)
        try SnapshotSupport.render(surface, "pattern-designer", size: CGSize(width: 1500, height: 900))
        // As narrow as the window gets.
        try SnapshotSupport.render(surface, "pattern-designer-narrow", size: CGSize(width: 1100, height: 700))
        // A new one, without art: the viewer black, its length a frame.
        var empty = project
        let made = empty.addNewPattern(like: empty.timelines[0].id)
        let new = try #require(made)
        state.value = empty
        design.done()
        design.open(new)
        let opened = TimelineEditorSurface(
            stored: .constant(empty), timelineID: new, selection: .constant(nil), playback: PlaybackModel(), analysis: AssetAnalysis(),
            projectName: "Film"
        ) { Color.clear }
        .environment(state)
        .environment(\.projectHistory, history)
        .environment(RenderScheduler()).environment(MediaImports()).environment(BeatMatchController()).environment(MotionDesignController())
        .environment(BrowserSkim()).environment(SceneSplitter()).environment(UsesFinder()).environment(design)
        try SnapshotSupport.render(opened, "pattern-designer-new", size: CGSize(width: 1500, height: 900))
        // Keyframed while it is a frame long, it is offered more.
        empty.editPattern(new) { $0.cell.changeControl(.offsetPosition) { $0.number.setAnimated(true, at: .zero) } }
        state.value = empty
        for (name, width) in [("pattern-designer-keyframed", 1500.0), ("pattern-designer-keyframed-narrow", 1100)] {
            let keyframed = TimelineEditorSurface(
                stored: .constant(empty), timelineID: new, selection: .constant(nil), playback: PlaybackModel(), analysis: AssetAnalysis(),
                projectName: "Film"
            ) { Color.clear }
            .environment(state)
            .environment(\.projectHistory, history)
            .environment(RenderScheduler()).environment(MediaImports()).environment(BeatMatchController()).environment(MotionDesignController())
            .environment(BrowserSkim()).environment(SceneSplitter()).environment(UsesFinder()).environment(design)
            try SnapshotSupport.render(keyframed, name, size: CGSize(width: width, height: 800))
        }
        // The picture of each view.
        // Without the solid, which is white from edge to edge.
        project.updateTimeline(pattern) { $0.layers.removeLast() }
        project.editPattern(pattern) { setup in
            setup.cell.changeControl(.cellSize) { $0.number = AnimatedValue(ComponentValue(values: [600, 480])) }
        }
        for view in PatternView.allCases {
            var viewed = project.viewingPattern(pattern, as: PatternShowing(view, in: project.timelines[0].frameSize))
            // A pattern's preview is tiled; the viewer shows Art as any timeline.
            if view == .art { viewed.updateTimeline(pattern) { $0.pattern = nil } }
            let preview = TimelinePreviews().preview(of: pattern, in: viewed)
            let image = await preview?.image(at: CMTime(value: 2, timescale: 1), height: 540)
            if let image { try SnapshotSupport.render(Image(nsImage: image).background(Color.black), "pattern-designer-\(view.rawValue)", size: image.size) }
        }
    }

    /// The designer's canvas over its picture: the cell's handles and the tile
    /// its art makes; what Check found; a cell that follows its art; and the
    /// Offset's handles over the finished pattern.
    @Test func patternCanvas() async throws {
        let handlesKey = Preferences.viewerHandles, remembered = UserDefaults.standard.object(forKey: handlesKey)
        UserDefaults.standard.set(true, forKey: handlesKey)
        defer { UserDefaults.standard.set(remembered, forKey: handlesKey) }
        let snaps = UserDefaults.standard.object(forKey: Preferences.snapping)
        UserDefaults.standard.set(true, forKey: Preferences.snapping)
        defer { UserDefaults.standard.set(snaps, forKey: Preferences.snapping) }
        let art = [
            PatternFixture.ellipse(CGSize(width: 90, height: 90), at: CGPoint(x: 70, y: 0)),
            PatternFixture.solid(CGSize(width: 156, height: 118)),
        ]
        func render(_ name: String, layout: PatternLayout = .grid, view: PatternView = .neighbors, checks: Bool = false, art: [Effect] = art, caught: Bool = false, pen: Bool = false, _ change: @escaping (inout PatternSetup) -> Void) async throws {
            let (project, pattern) = PatternMeasuringTests.project([art], layout: layout, change)
            let clip = project.timeline(id: pattern)!.layers[0].clips[0], effects = EffectsPanelState(), canvas = ViewerCanvasState()
            if caught {
                effects.select(effect: art[0].id)
                canvas.picked = PathHandles.Part.vertex(1).handle
                canvas.drag = ViewerCanvasState.Drag(
                    handle: PathHandles.Part.vertex(1).handle, clipID: clip.id, clip: clip, readout: "", pointer: .zero,
                    marks: [SnapMark(from: CGPoint(x: 400, y: 100), to: CGPoint(x: 400, y: 260), name: "Point 1, next instance")]
                )
            }
            if pen {
                canvas.tool = .pen
                canvas.pen.target = PenTarget(clipID: clip.id, effectID: art[0].id)
                canvas.picked = PathHandles.Part.vertex(0).handle
            }
            let state = ProjectState(project), history = ProjectHistory(project: project), design = PatternDesignController()
            history.current = { state.value }
            design.connect(PatternDesignController.Editor(
                project: LiveProject(read: { state.value }, write: { state.value = $0 }), projectState: nil, windowID: nil, history: history,
                shownTimeline: { project.rootTimelineID }, show: { _ in }, stopPlaying: {}
            ))
            design.open(pattern)
            defer { design.done() }
            design.view = view
            design.openRipple = project.timeline(id: pattern)?.pattern?.ripples.first?.id
            await design.gauge.follow(pattern, at: .zero, in: project, copies: nil)
            if checks {
                design.check(from: .zero) { _ in }
                await design.checker.work?.value
            }
            let frame = project.timelines[0].frameSize, size = CGSize(width: 960, height: 540)
            let viewed = project.viewingPattern(pattern, as: PatternShowing(view, in: frame))
            let image = await TimelinePreviews().preview(of: pattern, in: viewed)?.image(at: .zero, height: 540)
            let picture = ViewerMapping(frameSize: frame, wellSize: size, backingScale: 2).pictureRect
            try SnapshotSupport.render(
                ZStack(alignment: .topLeading) {
                    Color.black
                    if let image { Image(nsImage: image).resizable().frame(width: picture.width, height: picture.height).position(x: picture.midX, y: picture.midY) }
                    ViewerCanvas(
                        framing: ViewerFraming(), frameSize: frame, playback: PlaybackModel(),
                        handles: ViewerHandlesSource(
                            project: .constant(project), timelineID: pattern,
                            selection: caught
                                ? TimelineSelection(timelineID: pattern, layerID: project.timeline(id: pattern)!.layers[0].id, timelineClipID: clip.id) : nil,
                            effectsState: effects, playhead: PlayheadState(), state: canvas, designing: ViewerDesigning(pattern: design)
                        )
                    )
                }
                .environment(state).preferredColorScheme(.dark),
                "pattern-canvas-\(name)", size: size
            )
        }
        var piece = PatternFixture.path([CGPoint(x: -80, y: -60), CGPoint(x: 80, y: -60), CGPoint(x: 80, y: 60), CGPoint(x: -80, y: 60)])
        piece.changeControl(.path) { $0.join([PatternMeeting(point: 1, instance: PatternInstance(move: 0, across: 1, down: 0), source: .own(0))], count: 4) }
        // A ripple's handles over the finished pattern, and it at rest.
        for (name, view, source) in [("ripple", PatternView.pattern, RippleSource.point), ("ripple-direction", .pattern, .direction), ("ripple-at-rest", .neighbors, .point)] {
            try await render(name, view: view) { setup in
                setup.cell.setNumbers(.cellSize, [160, 120], at: .zero)
                var ripple = Effect(kind: .patternRipple)
                ripple.changeControl(.rippleFrom) { $0.choice = source.rawValue }
                ripple.setNumbers(.rippleLength, [700], at: .zero)
                ripple.setNumbers(.rippleAngle, [30], at: .zero)
                ripple.setNumbers(.rippleScale, [60], at: .zero)
                setup.ripples = [ripple]
            }
        }
        try await render("joined", art: [piece], caught: true) { $0.cell.setNumbers(.cellSize, [160, 120], at: .zero) }
        // Being drawn: a point on the left edge with its image, fainter, on the
        // right; and then placed there, both with their handles.
        var wave = PatternFixture.path([CGPoint(x: -80, y: 10), CGPoint(x: -10, y: -30)])
        wave.changeControl(.path) { control in
            control.closed = false
            control.mapPath { path in
                path.vertices[0].inTangent = CGVector(dx: -24, dy: -20)
                path.vertices[0].outTangent = CGVector(dx: 24, dy: 20)
            }
        }
        try await render("pen-edge", art: [wave], pen: true) { $0.cell.setNumbers(.cellSize, [160, 120], at: .zero) }
        wave.changeControl(.path) { control in
            control.mapPath { $0.vertices.append(FreePath.Vertex(CGPoint(x: 80, y: 10))) }
            control.join([PatternMeeting(point: 2, instance: PatternInstance(move: 0, across: 1, down: 0), source: .own(0))], count: 3, linkingHandles: true)
        }
        try await render("pen-edge-linked", art: [wave], pen: true) { $0.cell.setNumbers(.cellSize, [160, 120], at: .zero) }
        try await render("cell") { $0.cell.setNumbers(.cellSize, [160, 120], at: .zero) }
        try await render("faults", checks: true) { $0.cell.setNumbers(.cellSize, [160, 114], at: .zero) }
        try await render("hexagon", layout: .hexagon) { $0.cell.setNumbers(.cellSize, [220, 200], at: .zero) }
        try await render("follow") { setup in setup.cell.changeControl(.cellFollowsArt) { $0.choice = OnOff.on.rawValue } }
        try await render("offset", view: .pattern) { setup in
            setup.cell.setNumbers(.cellSize, [160, 120], at: .zero)
            setup.cell.setNumbers(.offsetRotation, [20], at: .zero)
        }
    }

    /// The effects panel for a sound clip: an EQ with its high shelf cut and a
    /// compressor, then volume and pan.
    @Test func soundEffectsPanel() throws {
        var (project, clipID, layerID) = try AudioMixSupport.project(playing: URL(filePath: "/dev/null"), seconds: 8)
        let timelineID = project.rootTimelineID
        let eqID = project.addEffect(.equalizer, toClip: clipID, in: timelineID)
        let eq = try #require(eqID)
        project.editEffect(eq, ofClip: clipID, in: timelineID) { effect in
            guard let index = effect.controls.firstIndex(where: { $0.kind == .eqHighShelf }) else { return }
            effect.controls[index].enabled = true
            effect.controls[index].setComponent(1, to: -6, at: .zero)
        }
        project.addEffect(.compressor, toClip: clipID, in: timelineID)
        try SnapshotSupport.render(
            EffectsPanel(
                project: .constant(project), timelineID: timelineID,
                selection: TimelineSelection(timelineID: timelineID, layerID: layerID, timelineClipID: clipID),
                playheadTime: .zero, state: EffectsPanelState(), onSeek: { _ in }, onSelectTransition: { _ in }
            ),
            "sound-effects-panel", size: CGSize(width: 520, height: 760)
        )
    }

    /// The expanded EQ sheet, in the frame every sheet has: the clip and
    /// EQ as its title, how to work the graph under it, the graph with a
    /// high shelf cut and its band strip, and Done in the footer.
    @Test func expandedEqualizerSheet() throws {
        var (project, clipID, layerID) = try AudioMixSupport.project(playing: URL(filePath: "/dev/null"), seconds: 8)
        let timelineID = project.rootTimelineID
        let eqID = project.addEffect(.equalizer, toClip: clipID, in: timelineID)
        let eq = try #require(eqID)
        project.editEffect(eq, ofClip: clipID, in: timelineID) { effect in
            guard let index = effect.controls.firstIndex(where: { $0.kind == .eqHighShelf }) else { return }
            effect.controls[index].enabled = true
            effect.controls[index].setComponent(1, to: -6, at: .zero)
        }
        let panel = EffectsPanel(
            project: .constant(project), timelineID: timelineID,
            selection: TimelineSelection(timelineID: timelineID, layerID: layerID, timelineClipID: clipID),
            playheadTime: .zero, state: EffectsPanelState(), onSeek: { _ in }, onSelectTransition: { _ in }
        )
        try SnapshotSupport.render(
            panel.expandedEqualizerSheet(EffectsPanel.ExpandedEqualizer(clipID: clipID, effectID: eq)),
            "expanded-equalizer-sheet", size: CGSize(width: Design.SheetWidth.graph, height: 620)
        )
    }

    /// The effects panel for a nested timeline retimed to 106.1%: Time with
    /// its speed, Reverse and Sound, without Frames and Echo.
    @Test func nestedTimelineEffectsPanel() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let inner = project.addTimeline(name: "Inner", frameSize: CGSize(width: 1920, height: 1080), frameRate: 24, colorSpace: .rec709)
        var clip = TimelineClip(source: .timeline(inner), startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 52, timescale: 24))
        clip.time.speed = AnimatedValue(5200.0 / 49)
        let layer = TimelineLayer(clips: [clip])
        project.timelines[0].layers.append(layer)
        try SnapshotSupport.render(
            EffectsPanel(
                project: .constant(project), timelineID: timelineID,
                selection: TimelineSelection(timelineID: timelineID, layerID: layer.id, timelineClipID: clip.id),
                playheadTime: .zero, state: EffectsPanelState(), onSeek: { _ in }, onSelectTransition: { _ in }
            ),
            "nested-timeline-effects-panel", size: CGSize(width: 520, height: 420)
        )
    }

    /// The effects panel for a video clip: Time at 50% with Echo on and
    /// Shutter with Motion Blur on, each headed as an effect is, with their
    /// rows lined up with a Curves effect's controls between them.
    @Test func videoEffectsPanel() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let video = MediaClip(
            name: "Walk", kind: .video, url: nil, duration: CMTime(value: 10, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        let imported = project.importClip(video, intoTimeline: timelineID)
        let placed = try #require(imported)
        let kind = try #require(EffectKind(rawValue: "curves"))
        let added = project.addEffect(kind, toClip: placed.clipID, in: timelineID)
        let curves = try #require(added)
        project.editEffect(curves, ofClip: placed.clipID, in: timelineID) { effect in
            guard let index = effect.controls.firstIndex(where: { $0.kind.savedName == "masterCurve" }) else { return }
            effect.controls[index].number = AnimatedValue(ComponentValue(values: [0.06, 0, 0.25, 0.18, 0.75, 0.84, 0.92, 1]))
        }
        project.editClip(placed.clipID, in: timelineID) { clip in
            clip.time.speed = AnimatedValue(50)
            clip.time.echo = Echo(count: 4, delay: CMTime(value: 2, timescale: 24), decay: 0.6)
            clip.shutter.motionBlur = MotionBlur()
        }
        try SnapshotSupport.render(
            EffectsPanel(
                project: .constant(project), timelineID: timelineID,
                selection: TimelineSelection(timelineID: timelineID, layerID: placed.layerID, timelineClipID: placed.clipID),
                playheadTime: .zero, state: EffectsPanelState(), onSeek: { _ in }, onSelectTransition: { _ in }
            ),
            "video-effects-panel", size: CGSize(width: 560, height: 960)
        )
    }

    /// The Time rows of a looped clip, with how long each iteration is.
    @Test func loopedClipEffectsPanel() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let video = MediaClip(
            name: "Walk", kind: .video, url: nil, duration: CMTime(value: 1, timescale: 2),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        let imported = project.importClip(video, intoTimeline: timelineID)
        let placed = try #require(imported)
        project.loopClip(placed.clipID, in: timelineID, layer: placed.layerID, edge: .trailing, to: CMTime(value: 2, timescale: 1))
        try SnapshotSupport.render(
            EffectsPanel(
                project: .constant(project), timelineID: timelineID,
                selection: TimelineSelection(timelineID: timelineID, layerID: placed.layerID, timelineClipID: placed.clipID),
                playheadTime: .zero, state: EffectsPanelState(), onSeek: { _ in }, onSelectTransition: { _ in }
            ),
            "looped-clip-effects-panel", size: CGSize(width: 560, height: 700)
        )
    }

    /// The Time rows of a looped clip whose speed changes: the keyframes in
    /// its first whole iteration, and how long each iteration is.
    @Test func loopedRampEffectsPanel() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let video = MediaClip(
            name: "Walk", kind: .video, url: nil, duration: CMTime(value: 1, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        let imported = project.importClip(video, intoTimeline: timelineID)
        let placed = try #require(imported)
        project.editTime(ofClip: placed.clipID, in: timelineID, layer: placed.layerID) {
            $0.speed = AnimatedValue(100, keyframes: [
                Keyframe(time: CMTime(value: 1, timescale: 4), value: 100.0), Keyframe(time: CMTime(value: 3, timescale: 4), value: 40.0),
            ])
        }
        project.loopClip(placed.clipID, in: timelineID, layer: placed.layerID, edge: .trailing, to: CMTime(value: 5, timescale: 1))
        try SnapshotSupport.render(
            EffectsPanel(
                project: .constant(project), timelineID: timelineID,
                selection: TimelineSelection(timelineID: timelineID, layerID: placed.layerID, timelineClipID: placed.clipID),
                playheadTime: .zero, state: EffectsPanelState(), onSeek: { _ in }, onSelectTransition: { _ in }
            ),
            "looped-ramp-effects-panel", size: CGSize(width: 560, height: 700)
        )
    }

    /// The effects panel for a clip with a Subject Mask whose footage
    /// waits for its ProRes copy: the section's note wraps within the
    /// control column rather than widening the panel.
    @Test func subjectMaskWaitingPanel() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let video = MediaClip(
            name: "Movie", kind: .video, url: URL(fileURLWithPath: "/tmp/amv-snapshot-movie.mkv"), duration: CMTime(value: 10, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "HEVC"
        )
        let imported = project.importClip(video, intoTimeline: timelineID)
        let placed = try #require(imported)
        project.editClip(placed.clipID, in: timelineID) { $0.effects = [Effect(kind: .subjectMask)] }
        let renderer = RenderScheduler()
        renderer.subjectMasks.update(project: project)
        // With the keyframe lanes beside the controls, and without.
        let key = Preferences.effectsPanelShowsKeyframeLanes
        let before = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(before, forKey: key) }
        for lanes in [true, false] {
            UserDefaults.standard.set(lanes, forKey: key)
            try SnapshotSupport.render(
                EffectsPanel(
                    project: .constant(project), timelineID: timelineID,
                    selection: TimelineSelection(timelineID: timelineID, layerID: placed.layerID, timelineClipID: placed.clipID),
                    playheadTime: .zero, state: EffectsPanelState(), onSeek: { _ in }, onSelectTransition: { _ in }
                )
                .environment(renderer),
                lanes ? "subject-mask-waiting-panel" : "subject-mask-waiting-panel-no-lanes", size: CGSize(width: 560, height: 700)
            )
        }
    }

    /// The effects panel for a clip whose Transform Position a Wiggler
    /// drives and whose Rotation Beat Keys would, with no layer of beats:
    /// no row for either, but a badge on each control, Rotation's in the
    /// warning tone.
    @Test func effectsPanelMethodBadges() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let video = MediaClip(
            name: "Walk", kind: .video, url: nil, duration: CMTime(value: 10, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        let imported = project.importClip(video, intoTimeline: timelineID)
        let placed = try #require(imported)
        let added = project.addEffect(.transform, toClip: placed.clipID, in: timelineID)
        let transformID = try #require(added)
        let transform = try #require(project.clipAndLayer(placed.clipID, in: timelineID)?.clip.effect(id: transformID))
        for (kind, method) in [(ControlKind.position, EffectKind.wiggler), (.rotation, .beatKeys)] {
            let control = try #require(transform.control(kind))
            project.setKeyframing(method, driving: .control(effectID: transformID, controlID: control.id), onClip: placed.clipID, in: timelineID)
        }
        try SnapshotSupport.render(
            EffectsPanel(
                project: .constant(project), timelineID: timelineID,
                selection: TimelineSelection(timelineID: timelineID, layerID: placed.layerID, timelineClipID: placed.clipID),
                playheadTime: .zero, state: EffectsPanelState(), onSeek: { _ in }, onSelectTransition: { _ in }
            ),
            "effects-panel-method-badges", size: CGSize(width: 560, height: 520)
        )
    }

    /// The EQ's graph: a 24 dB low cut, a low shelf down, a narrow bell up
    /// and a high shelf, over the frequency and gain grid.
    @Test func equalizerGraph() throws {
        var effect = Effect(kind: .equalizer)
        for (kind, values) in [
            (ControlKind.eqLowCut, [60, EqualizerBand.flatQ]), (.eqLowShelf, [150, -6, EqualizerBand.flatQ]),
            (.eqBell2, [900, 9, 3]), (.eqHighShelf, [9000, 4, EqualizerBand.flatQ]),
        ] {
            guard let index = effect.controls.firstIndex(where: { $0.kind == kind }) else { continue }
            effect.controls[index].enabled = true
            effect.controls[index].number = AnimatedValue(ComponentValue(values: values))
        }
        if let slope = effect.controls.firstIndex(where: { $0.kind == .eqLowCutSlope }) { effect.controls[slope].choice = "24" }
        try SnapshotSupport.render(
            EqualizerGraph(effect: effect, time: .zero, onEdit: { _, _ in }, onExpand: {})
                .frame(width: 480, height: 200)
                .background(Design.Surface.overlay.color),
            "equalizer-graph", size: CGSize(width: 480, height: 200)
        )
    }

    /// The tone graphs over a histogram: Curves with an S curve on RGB and
    /// red lifted, the RGB curve picked; Levels with its sliders, on RGB,
    /// on red, narrow, and with nothing set; Highs & Lows with shadows
    /// lifted.
    @Test func toneGraphs() async throws {
        func setting(_ id: String, _ settings: [String: [Double]]) throws -> Effect {
            var effect = Effect(kind: try #require(EffectKind(rawValue: id)))
            for index in effect.controls.indices {
                if let values = settings[effect.controls[index].kind.savedName] {
                    effect.controls[index].number = AnimatedValue(ComponentValue(values: values))
                }
            }
            return effect
        }
        // Dark ground, a bright sky and a little of everything between.
        let picture = ColorSample(width: 256, height: 144, colors: (0..<(256 * 144)).map { index in
            let x = Float(index % 256) / 255, y = Float(index / 256) / 143
            return y < 0.4 ? SIMD4(0.5 + 0.2 * y, 0.6 + 0.2 * x * y, 0.85 - 0.1 * x, 1) : SIMD4(0.15 + 0.4 * x * y, 0.12 + 0.3 * x * y, 0.1 + 0.2 * x * y, 1)
        })
        let histogram = ToneHistogram(picture, in: .rec709)
        let cases: [(String, Effect)] = [
            ("tone-graph-curves", try setting("curves", [
                "masterCurve": [0.06, 0, 0.25, 0.18, 0.75, 0.84, 0.92, 1], "redCurve": [0, 0.08, 1, 1],
            ])),
            ("tone-graph-highs-lows", try setting("shadowsHighlights", ["shadows": [70], "highlights": [-40]])),
        ]
        for (name, effect) in cases {
            try await SnapshotSupport.render(
                ToneGraph(effect: effect, time: .zero, histogram: histogram, onEdit: { _, _ in })
                    .padding(8)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .background(Design.Surface.sunken.color),
                name, size: CGSize(width: 440, height: 430), settle: .seconds(1)
            )
        }
        let set = try setting("levels", [
            "inputBlack": [12], "inputWhite": [88], "levelsGamma": [1.6], "outputBlack": [4], "redInputBlack": [20], "redGamma": [0.8],
        ])
        for (name, effect, channel, width) in [
            ("levels-rgb", set, 0, 440.0), ("levels-red", set, 1, 440), ("levels-narrow", set, 0, 270), ("levels-new", try setting("levels", [:]), 0, 440),
        ] {
            try await SnapshotSupport.render(
                LevelsGraph(
                    effect: effect, levels: try #require(effect.kind.toneGraph?.levels), time: .zero, histogram: histogram,
                    channel: .constant(channel), onEdit: { _, _ in }
                )
                .padding(8)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(Design.Surface.sunken.color),
                name, size: CGSize(width: width, height: 330), settle: .milliseconds(300)
            )
        }
    }

    /// Levels in the effects panel, with keyframe lanes beside its rows:
    /// the graph goes across them, as wide as the panel, and the playhead's
    /// line leaves it out.
    @Test func levelsInTheEffectsPanel() async throws {
        let made = try ColorDesignTests.solid([0.6, 0.55, 0.5, 1], [#require(EffectKind(rawValue: "levels")), #require(EffectKind(rawValue: "curves"))])
        let main = made.project.rootTimelineID
        let layer = try #require(made.project.clipAndLayer(made.clipID, in: main)?.layer)
        for (name, shown, width) in [("effects-panel-levels", made.ids[0], 760.0), ("effects-panel-curves", made.ids[1], 760), ("effects-panel-levels-narrow", made.ids[0], 330)] {
            let state = EffectsPanelState()
            state.select(effect: shown)
            try await SnapshotSupport.render(
                EffectsPanel(
                    project: .constant(made.project), timelineID: main,
                    selection: TimelineSelection(timelineID: main, layerID: layer.id, timelineClipID: made.clipID),
                    playhead: PlayheadState(time: CMTime(seconds: 1, preferredTimescale: 600)), state: state,
                    onSeek: { _ in }, onSelectTransition: { _ in }, onlyEffect: shown
                ),
                name, size: CGSize(width: width, height: 620), settle: .seconds(3)
            )
        }
    }

    /// A Sound layer's sound effects in the inspector: an EQ and a
    /// compressor, closed, and the menu to add more.
    @Test func layerSoundEffectsList() throws {
        var (project, _, layerID) = try AudioMixSupport.project(playing: URL(filePath: "/dev/null"))
        let timelineID = project.rootTimelineID
        project.addEffect(.equalizer, toLayer: layerID, in: timelineID)
        project.addEffect(.compressor, toLayer: layerID, in: timelineID)
        let layer = try #require(project.timeline(id: timelineID)?.layer(id: layerID))
        try SnapshotSupport.render(
            LayerSoundEffectsList(project: .constant(project), timelineID: timelineID, layer: layer, time: .zero)
                .padding(8)
                .background(Design.Surface.overlay.color),
            "layer-sound-effects", size: CGSize(width: 300, height: 120)
        )
    }

    /// The larger EQ sheet's fields: two bands on, a 48 dB high cut.
    @Test func equalizerBandStrip() throws {
        var effect = Effect(kind: .equalizer)
        for (kind, values) in [(ControlKind.eqBell1, [320, -3.5, 1.4]), (.eqHighCut, [12_000, EqualizerBand.flatQ])] {
            guard let index = effect.controls.firstIndex(where: { $0.kind == kind }) else { continue }
            effect.controls[index].enabled = true
            effect.controls[index].number = AnimatedValue(ComponentValue(values: values))
        }
        if let slope = effect.controls.firstIndex(where: { $0.kind == .eqHighCutSlope }) { effect.controls[slope].choice = "48" }
        try SnapshotSupport.render(
            EqualizerBandStrip(effect: effect, time: .zero, onEdit: { _, _ in })
                .padding(8)
                .background(Design.Surface.overlay.color),
            "equalizer-band-strip", size: CGSize(width: 520, height: 300)
        )
    }

    /// The effects panel for a shape clip: the rectangle pinned at the top
    /// as the clip's own content, with rounded corners, an orange fill and
    /// a stroke, so the color wells show, each with its Type row (Color)
    /// under it; its Shape and Fill & Stroke headers, and no Edge, Join or
    /// Cap, which are the inspector's.
    @Test func shapeEffectsPanel() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: timelineID)
        let shape = try #require(added)
        project.editClip(shape.clipID, in: timelineID) { clip in
            for index in clip.effects[0].controls.indices {
                switch clip.effects[0].controls[index].kind {
                case .cornerRadius: clip.effects[0].controls[index].number = AnimatedValue(ComponentValue(values: [24]))
                case .fill: clip.effects[0].controls[index].number = AnimatedValue(ComponentValue(values: [0.95, 0.55, 0.15, 1]))
                case .strokeWidth: clip.effects[0].controls[index].number = AnimatedValue(ComponentValue(values: [6]))
                default: break
                }
            }
        }
        try SnapshotSupport.render(
            EffectsPanel(
                project: .constant(project), timelineID: timelineID,
                selection: TimelineSelection(timelineID: timelineID, layerID: shape.layerID, timelineClipID: shape.clipID),
                playheadTime: .zero, state: EffectsPanelState(), onSeek: { _ in }, onSelectTransition: { _ in }
            ),
            "shape-effects-panel", size: CGSize(width: 520, height: 480)
        )
    }

    /// The effects panel for a text layer in Skia, a variable font, its
    /// Text effect cut down to Size: rows for its Weight and Width axes
    /// after Size under Character, the weight keyframed, with its lane.
    @Test func textAxesEffectsPanel() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.addShapeLayer(.text, to: timelineID)
        let text = try #require(added)
        project.editClip(text.clipID, in: timelineID) { clip in
            clip.effects[0].controls = clip.effects[0].controls.filter { $0.kind == .fontSize }
            clip.effects[0].text?.fontName = "Skia-Regular"
            clip.effects[0].text?.changeVariation("wght", initial: 1) { value in
                value.setAnimated(true, at: CMTime(seconds: 1, preferredTimescale: 600))
                value.set(0.6, at: CMTime(seconds: 1, preferredTimescale: 600))
                value.set(2.5, at: CMTime(seconds: 3, preferredTimescale: 600))
            }
        }
        try SnapshotSupport.render(
            EffectsPanel(
                project: .constant(project), timelineID: timelineID,
                selection: TimelineSelection(timelineID: timelineID, layerID: text.layerID, timelineClipID: text.clipID),
                playheadTime: CMTime(seconds: 2, preferredTimescale: 600), state: EffectsPanelState(), onSeek: { _ in }, onSelectTransition: { _ in }
            ),
            "text-axes-effects-panel", size: CGSize(width: 620, height: 300)
        )
    }

    /// The effects panel for a text clip in Skia, a variable font, with a
    /// Transform after it: the Text pinned at the top as the clip's own
    /// content, its numbers and colors under Character (the font's axes
    /// last), Paragraph, Path, OpenType and Fill & Stroke headers, none of
    /// its choices, and the Transform in the stack below the anchor point.
    @Test func textEffectsPanel() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.addShapeLayer(.text, to: timelineID)
        let text = try #require(added)
        project.editClip(text.clipID, in: timelineID) { clip in
            clip.effects[0].text?.fontName = "Skia-Regular"
            clip.effects[0].changeControl(.tracking) { control in
                control.number.setAnimated(true, at: .zero)
                control.number.set(ComponentValue(values: [0]), at: .zero)
                control.number.set(ComponentValue(values: [200]), at: CMTime(seconds: 2, preferredTimescale: 600))
            }
        }
        _ = project.addEffect(.transform, toClip: text.clipID, in: timelineID)
        try SnapshotSupport.render(
            EffectsPanel(
                project: .constant(project), timelineID: timelineID,
                selection: TimelineSelection(timelineID: timelineID, layerID: text.layerID, timelineClipID: text.clipID),
                playheadTime: CMTime(seconds: 1, preferredTimescale: 600), state: EffectsPanelState(), onSeek: { _ in }, onSelectTransition: { _ in }
            ),
            "text-effects-panel", size: CGSize(width: 620, height: 1100)
        )
    }

    /// The effects panel for a text clip with "meets" set apart: after the
    /// text's own sections, a Letters “meets” header with its keyframed
    /// Size and its Fill, the settings it has its own of.
    @Test func textRunEffectsPanel() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.addShapeLayer(.text, to: timelineID)
        let text = try #require(added)
        project.editClip(text.clipID, in: timelineID) { clip in
            clip.effects[0].text = TextContent(string: "Animation meets video")
            clip.effects[0].text?.changeStyle(in: NSRange(location: 10, length: 5)) { style in
                var size = AnimatedValue(80.0)
                size.setAnimated(true, at: .zero)
                size.set(160, at: CMTime(seconds: 2, preferredTimescale: 600))
                style.size = size
                style.fill = AnimatedValue(ComponentValue(values: [1, 0.2, 0.2, 1]))
            }
        }
        try SnapshotSupport.render(
            EffectsPanel(
                project: .constant(project), timelineID: timelineID,
                selection: TimelineSelection(timelineID: timelineID, layerID: text.layerID, timelineClipID: text.clipID),
                playheadTime: CMTime(seconds: 1, preferredTimescale: 600), state: EffectsPanelState(), onSeek: { _ in }, onSelectTransition: { _ in }
            ),
            "text-run-effects-panel", size: CGSize(width: 620, height: 1200)
        )
    }

    /// The effects library with a package that couldn't be read and a look
    /// whose kernel doesn't compile: the chip is marked, and both are
    /// listed at the end with why.
    @Test func effectsLibraryProblems() throws {
        let project = EditingProject.empty
        let unread = EffectPackageProblem(
            url: URL(filePath: "/Effects/Glow.amveffect"),
            message: "The package can't be used. Unknown name \"spped\" at arguments[1]."
        )
        let status = EffectPackageStatus(kernelProblems: ["hueCycle": "kernel.metal:4:12: use of undeclared identifier 'turnn'"])
        try EffectRegistry.$override.withValue(EffectRegistry.withBuiltIns(problems: [unread])) {
            try SnapshotSupport.render(
                EffectsListPanel(
                    project: .constant(project), timelineID: project.rootTimelineID, selection: nil,
                    state: EffectsPanelState(), packageStatus: status
                ),
                "effects-library-problems", size: CGSize(width: 380, height: 1100)
            )
        }
    }

    /// The effects library at its first width with something typed: what a
    /// category's name finds, and where something that isn't an effect is.
    @Test func effectsLibrarySearch() throws {
        let project = EditingProject.empty
        for (typed, name) in [("blur", "found"), ("wiggler", "elsewhere")] {
            try SnapshotSupport.render(
                EffectsListPanel(
                    project: .constant(project), timelineID: project.rootTimelineID, selection: nil,
                    state: EffectsPanelState(), packageStatus: EffectPackageStatus(), typed: typed
                ),
                "effects-library-search-\(name)", size: CGSize(width: 280, height: 320)
            )
        }
    }

    /// The effects library with a package from outside the app that isn't
    /// approved to run: its chip is marked, and it is listed with the
    /// button that asks (decision D8).
    @Test func effectsLibraryWaitingForApproval() throws {
        let project = EditingProject.empty
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-snapshot-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try writeEffectPackage(
            effectManifest("com.example.duotone", function: "exDuotone", extra: ["name": "Duotone"]),
            kernel: "extern \"C\" [[stitchable]] float4 exDuotone(coreimage::sample_t s, float space) { return s; }",
            in: folder, named: "Duotone.amveffect", approved: false
        )
        let package = try EffectPackageStore.read(url)
        try EffectRegistry.$override.withValue(EffectRegistry.withBuiltIns([package])) {
            try SnapshotSupport.render(
                EffectsListPanel(
                    project: .constant(project), timelineID: project.rootTimelineID, selection: nil,
                    state: EffectsPanelState(), packageStatus: EffectPackageStatus()
                ),
                "effects-library-waiting-for-approval", size: CGSize(width: 380, height: 1600)
            )
        }
    }

    /// A rectangle with an effect whose package isn't installed below it,
    /// and a copy turned off: each says what it is and does nothing.
    @Test func missingEffectsPanel() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: timelineID)
        let shape = try #require(added)
        let saved = JSONValue.object(["id": .string(UUID().uuidString), "kind": .string("com.example.glow"), "controls": .array([])])
        let glow = Effect.missing(MissingEffect(kind: "com.example.glow", saved: saved), id: UUID(), enabled: true)
        var off = glow.duplicated()
        off.enabled = false
        project.editClip(shape.clipID, in: timelineID) { $0.effects += [glow, off] }
        try SnapshotSupport.render(
            EffectsPanel(
                project: .constant(project), timelineID: timelineID,
                selection: TimelineSelection(timelineID: timelineID, layerID: shape.layerID, timelineClipID: shape.clipID),
                playheadTime: .zero, state: EffectsPanelState(), onSeek: { _ in }, onSelectTransition: { _ in }
            ),
            "missing-effects-panel", size: CGSize(width: 520, height: 520)
        )
    }

    /// The same panel with a rectangle size too wide for the control column:
    /// the column widens to fit it, and the lanes keep what is left.
    @Test func wideValuesEffectsPanel() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: timelineID)
        let shape = try #require(added)
        project.editClip(shape.clipID, in: timelineID) { clip in
            for index in clip.effects[0].controls.indices where clip.effects[0].controls[index].kind == .shapeSize {
                clip.effects[0].controls[index].setComponent(0, to: 1_234_567, at: .zero)
                clip.effects[0].controls[index].setComponent(1, to: 7_654_321, at: .zero)
            }
        }
        try SnapshotSupport.render(
            EffectsPanel(
                project: .constant(project), timelineID: timelineID,
                selection: TimelineSelection(timelineID: timelineID, layerID: shape.layerID, timelineClipID: shape.clipID),
                playheadTime: .zero, state: EffectsPanelState(), onSeek: { _ in }, onSelectTransition: { _ in }
            ),
            "wide-values-effects-panel", size: CGSize(width: 620, height: 420)
        )
    }

    /// The timeline's header inside a nested timeline: the project, then
    /// the timelines gone through to reach it before its own name, each a
    /// way back; the timebase in the middle and the window's controls at
    /// the right.
    @Test func timelineBreadcrumb() throws {
        var project = EditingProject.empty
        let outer = project.rootTimelineID
        let nested = project.addTimeline(name: "Nested 1", frameSize: CGSize(width: 1920, height: 1080), frameRate: 24, colorSpace: .rec709)
        let deeper = project.addTimeline(name: "Nested 2", frameSize: CGSize(width: 1920, height: 1080), frameRate: 24, colorSpace: .rec709)
        // With the project's size beside its name, and on a bar too short
        // for it, where the size gives way before the name is cut.
        for (name, width) in [("timeline-breadcrumb", 1100.0), ("timeline-breadcrumb-narrow", 760.0)] {
            try SnapshotSupport.render(
                TimelineHeaderBar(
                    project: .constant(project), timelineID: .constant(deeper), trail: [outer, nested],
                    projectName: "Summer Reel", projectSize: ProjectSizeLabel(bytes: 4_230_000_000)
                ) {
                    Button("Export\u{2026}") {}
                        .buttonStyle(.borderedProminent)
                        .tint(Design.accentFill)
                },
                name, size: CGSize(width: width, height: 44)
            )
        }
    }

    /// The viewer's trim preview while a left edge is dragged: the first
    /// frame alone, with its timecode (black here, as no file is read).
    @Test func trimEdgePreview() throws {
        let model = TrimPreviewModel()
        let missing = URL(fileURLWithPath: "/nonexistent/clip.mov")
        model.show(.file(missing), first: .zero, last: .zero, labelFirst: CMTime(value: 49, timescale: 24), labelLast: .zero, frames: .first)
        try SnapshotSupport.render(
            TrimPreviewOverlay(model: model, frameRate: 24, aspectRatio: 16 / 9).padding(20),
            "trim-edge-preview", size: CGSize(width: 520, height: 340)
        )
    }

    /// A selected rectangle's linear fill gradient in the viewer, three
    /// stops: its line with a round handle at each end, and each stop
    /// drawn a little below the line on a guide, clear of the ends.
    @Test func viewerGradientHandles() throws {
        let key = Preferences.viewerHandles
        let remembered = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(true, forKey: key)
        defer { UserDefaults.standard.set(remembered, forKey: key) }
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: timelineID)
        let shape = try #require(added)
        let shapeID = try #require(project.clipAndLayer(shape.clipID, in: timelineID)?.clip.effects.first?.id)
        project.editEffect(shapeID, ofClip: shape.clipID, in: timelineID) { effect in
            effect.changeControl(.fill) { fill in
                fill.number = AnimatedValue(ComponentValue(values: [1, 0.5, 0.1, 1]))
                fill.setPaint(.linear)
                fill.addGradientStop(at: 0.4, time: .zero)
            }
        }
        let frameSize = try #require(project.timeline(id: timelineID)).frameSize
        let selection = TimelineSelection(timelineID: timelineID, layerID: shape.layerID, timelineClipID: shape.clipID)
        let effects = EffectsPanelState()
        effects.select(effect: shapeID, control: project.clipAndLayer(shape.clipID, in: timelineID)?.clip.effect(id: shapeID)?.control(.fill)?.id)
        let view = ZStack {
            Design.Surface.well.color
            ViewerCanvas(
                framing: ViewerFraming(), frameSize: frameSize, playback: PlaybackModel(),
                handles: ViewerHandlesSource(
                    project: .constant(project), timelineID: timelineID, selection: selection,
                    effectsState: effects, playhead: PlayheadState(), state: ViewerCanvasState()
                )
            )
        }
        .environment(ProjectState(project))
        .preferredColorScheme(.dark)
        try SnapshotSupport.render(view, "viewer-gradient-handles", size: CGSize(width: 800, height: 500))
    }

    /// The box over the pointer while something on the timeline is
    /// dragged: moved later, earlier, and back where it started; a
    /// transition lengthened; a slip.
    /// The viewer's handles on a shrunk, stretched and turned rectangle
    /// whose anchor is moved off its middle: the box, the scale handles
    /// turned with it, the crosshair and the opacity chip. Then a turn
    /// under way, with its lever from the crosshair to the pointer and the
    /// readout, the other handles hidden.
    /// A Box Mask turned about its bottom right corner: the crosshair
    /// there, its handles on the far sides.
    @Test func viewerMaskAnchor() throws {
        let key = Preferences.viewerHandles
        let remembered = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(true, forKey: key)
        defer { UserDefaults.standard.set(remembered, forKey: key) }
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: timelineID)
        let shape = try #require(added)
        var mask = Effect(kind: EffectKind(package: "rectangleMask"))
        for (name, values) in ["maskAnchor": [100.0, 100], "maskCenter": [400, 200], "maskAngle": [15]] {
            mask.changeControl(ControlKind(package: "rectangleMask", control: name)) { $0.number = AnimatedValue(ComponentValue(values: values)) }
        }
        project.editClip(shape.clipID, in: timelineID) { $0.effects.append(mask) }
        let frameSize = try #require(project.timeline(id: timelineID)).frameSize
        let effects = EffectsPanelState()
        effects.selectedEffectID = mask.id
        let view = ZStack {
            Design.Surface.well.color
            ViewerCanvas(
                framing: ViewerFraming(), frameSize: frameSize, playback: PlaybackModel(),
                handles: ViewerHandlesSource(
                    project: .constant(project), timelineID: timelineID,
                    selection: TimelineSelection(timelineID: timelineID, layerID: shape.layerID, timelineClipID: shape.clipID),
                    effectsState: effects, playhead: PlayheadState(), state: ViewerCanvasState()
                )
            )
        }
        .environment(ProjectState(project))
        .preferredColorScheme(.dark)
        try SnapshotSupport.render(view, "viewer-mask-anchor", size: CGSize(width: 800, height: 500))
    }

    @Test func viewerHandles() throws {
        let key = Preferences.viewerHandles
        let remembered = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(true, forKey: key)
        defer { UserDefaults.standard.set(remembered, forKey: key) }
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: timelineID)
        let shape = try #require(added)
        project.editClip(shape.clipID, in: timelineID) { clip in
            var transform = Effect(kind: .transform)
            transform.changeControl(.scale) { $0.number = AnimatedValue(ComponentValue(values: [50, 40])) }
            transform.changeControl(.rotation) { $0.number = AnimatedValue(ComponentValue(values: [20])) }
            clip.effects.append(transform)
            clip.anchorPoint = AnimatedValue(Vector2(x: 300, y: -200))
        }
        let frameSize = try #require(project.timeline(id: timelineID)).frameSize
        let clip = try #require(project.clipAndLayer(shape.clipID, in: timelineID)).clip
        let selection = TimelineSelection(timelineID: timelineID, layerID: shape.layerID, timelineClipID: shape.clipID)
        let state = ProjectState(project)
        func canvas(_ canvasState: ViewerCanvasState) -> some View {
            ZStack {
                Design.Surface.well.color
                ViewerCanvas(
                    framing: ViewerFraming(), frameSize: frameSize, playback: PlaybackModel(),
                    handles: ViewerHandlesSource(
                        project: .constant(project), timelineID: timelineID, selection: selection,
                        effectsState: EffectsPanelState(), playhead: PlayheadState(), state: canvasState
                    )
                )
            }
            .environment(state)
            .preferredColorScheme(.dark)
        }
        let size = CGSize(width: 800, height: 500)
        try SnapshotSupport.render(canvas(ViewerCanvasState()), "viewer-handles", size: size)
        let turning = ViewerCanvasState()
        turning.drag = ViewerCanvasState.Drag(
            handle: .rotate(.topRight), clipID: shape.clipID, clip: clip, readout: "37.5\u{00B0}", pointer: CGPoint(x: 600, y: 110)
        )
        try SnapshotSupport.render(canvas(turning), "viewer-handles-turning", size: size)
        // A move caught on a guide and the frame's middle.
        project.setGuide(TimelineGuide(axis: .vertical, position: 420), in: timelineID)
        project.setGuide(TimelineGuide(axis: .horizontal, position: 900), in: timelineID)
        let caught = ViewerCanvasState()
        caught.drag = ViewerCanvasState.Drag(
            handle: .move, clipID: shape.clipID, clip: clip, readout: "\u{2212}120, 0", pointer: CGPoint(x: 420, y: 260),
            marks: [
                SnapMark(from: CGPoint(x: 420, y: 0), to: CGPoint(x: 420, y: 1080), name: "Guide"),
                SnapMark(from: CGPoint(x: 0, y: 540), to: CGPoint(x: 1920, y: 540), name: "Center of Frame"),
            ]
        )
        try SnapshotSupport.render(canvas(caught), "viewer-handles-caught", size: size)
    }

    /// A shape layer whose Path is half drawn: three points, the middle one
    /// ease, open, the pen picked and drawing on it.
    private func halfDrawnPath() throws -> (project: EditingProject, layerID: UUID, clipID: UUID, effectID: UUID) {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.addShapeLayer(.path, to: timelineID)
        let shape = try #require(added)
        let effectID = try #require(project.clipAndLayer(shape.clipID, in: timelineID)?.clip.effects.first?.id)
        project.editEffect(effectID, ofClip: shape.clipID, in: timelineID) { effect in
            effect.changeControl(.path) {
                $0.setPath(FreePath(vertices: [
                    .init(CGPoint(x: -520, y: 220)),
                    .init(CGPoint(x: -80, y: -260), in: CGVector(dx: -220, dy: 0), out: CGVector(dx: 220, dy: 0)),
                    .init(CGPoint(x: 360, y: 180), in: CGVector(dx: -60, dy: -160), out: CGVector(dx: 60, dy: 160)),
                ]), at: .zero)
            }
        }
        return (project, shape.layerID, shape.clipID, effectID)
    }

    /// The pen's path half drawn (Show Handles off) over a dark, a bright,
    /// a middle-gray and a busy picture: the check on the path color, a
    /// magenta line over a dark casing, which should read on all four. Its
    /// points are hollow squares, the last one picked and filled, with its
    /// tangents and the point before's. (The next stretch's preview follows
    /// the pointer, so it isn't in the picture.)
    @Test func penDrawing() throws {
        let drawn = try halfDrawnPath()
        let project = drawn.project
        let timelineID = project.rootTimelineID
        let frameSize = try #require(project.timeline(id: timelineID)).frameSize
        let state = ProjectState(project)
        let selection = TimelineSelection(timelineID: timelineID, layerID: drawn.layerID, timelineClipID: drawn.clipID)
        func canvas<Picture: View>(_ picture: Picture) -> some View {
            let canvasState = ViewerCanvasState()
            canvasState.tool = .pen
            canvasState.pen.target = PenTarget(clipID: drawn.clipID, effectID: drawn.effectID)
            canvasState.picked = PathHandles.Part.vertex(2).handle
            return ZStack {
                picture
                ViewerCanvas(
                    framing: ViewerFraming(fitMargin: 0), frameSize: frameSize, playback: PlaybackModel(),
                    handles: ViewerHandlesSource(
                        project: .constant(project), timelineID: timelineID, selection: selection,
                        effectsState: EffectsPanelState(), playhead: PlayheadState(), state: canvasState
                    )
                )
            }
            .frame(width: 480, height: 270)
            .clipped()
        }
        let busy = LinearGradient(
            stops: (0..<24).map { Gradient.Stop(color: [.orange, .black, .cyan, .white, .green, .purple][$0 % 6], location: Double($0) / 23) },
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
        try SnapshotSupport.render(
            Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                GridRow {
                    canvas(Color.black)
                    canvas(Color.white)
                }
                GridRow {
                    canvas(Color(white: 0.5))
                    canvas(busy)
                }
            }
            .background(Design.Surface.well.color)
            .environment(state)
            .preferredColorScheme(.dark),
            "pen-drawing", size: CGSize(width: 964, height: 544)
        )
    }

    /// The pen's pointers at eight times their size over a light and a
    /// dark square, with a red cross where a click lands (the hot spot),
    /// which should be the pen's tip: plain, and with each badge (ring,
    /// caret, slash, plus, minus), then Option's convert pointer.
    @Test func penCursors() throws {
        let kinds: [HandleCursor] = [.pen(.none), .pen(.ring), .pen(.caret), .pen(.slash), .pen(.plus), .pen(.minus), .convert]
        let scale = 8.0
        func tile(_ kind: HandleCursor, light: Bool) -> some View {
            let cursor = HandleCursors.cursor(for: kind)
            let size = cursor.image.size
            let hot = cursor.hotSpot
            return ZStack(alignment: .topLeading) {
                (light ? Color(white: 0.85) : Color(white: 0.15))
                Image(nsImage: cursor.image)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: size.width * scale, height: size.height * scale)
                Path { path in
                    let x = hot.x * scale, y = hot.y * scale
                    path.move(to: CGPoint(x: x - 10, y: y))
                    path.addLine(to: CGPoint(x: x + 10, y: y))
                    path.move(to: CGPoint(x: x, y: y - 10))
                    path.addLine(to: CGPoint(x: x, y: y + 10))
                }
                .stroke(Color.red, lineWidth: 1)
            }
            .frame(width: size.width * scale, height: size.height * scale)
        }
        try SnapshotSupport.render(
            VStack(spacing: 4) {
                HStack(spacing: 4) { ForEach(kinds.indices, id: \.self) { tile(kinds[$0], light: true) } }
                HStack(spacing: 4) { ForEach(kinds.indices, id: \.self) { tile(kinds[$0], light: false) } }
            }
            .padding(4)
            .preferredColorScheme(.dark),
            "pen-cursors", size: CGSize(width: 7 * 28 * 8 + 32, height: 2 * 28 * 8 + 16)
        )
    }

    /// A Path selected in the effects panel, with the arrow and Show
    /// Handles on: its outline in the path color, every point, and the
    /// tangents of the picked (middle, filled) point and those either side.
    @Test func pathHandles() throws {
        let key = Preferences.viewerHandles
        let remembered = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(true, forKey: key)
        defer { UserDefaults.standard.set(remembered, forKey: key) }
        let drawn = try halfDrawnPath()
        let project = drawn.project
        let timelineID = project.rootTimelineID
        let frameSize = try #require(project.timeline(id: timelineID)).frameSize
        let effects = EffectsPanelState()
        effects.select(effect: drawn.effectID)
        let canvasState = ViewerCanvasState()
        canvasState.picked = PathHandles.Part.vertex(1).handle
        try SnapshotSupport.render(
            ZStack {
                Design.Surface.well.color
                ViewerCanvas(
                    framing: ViewerFraming(), frameSize: frameSize, playback: PlaybackModel(),
                    handles: ViewerHandlesSource(
                        project: .constant(project), timelineID: timelineID,
                        selection: TimelineSelection(timelineID: timelineID, layerID: drawn.layerID, timelineClipID: drawn.clipID),
                        effectsState: effects, playhead: PlayheadState(), state: canvasState
                    )
                )
            }
            .environment(ProjectState(project))
            .preferredColorScheme(.dark),
            "path-handles", size: CGSize(width: 800, height: 500)
        )
    }

    /// Show Matches: on a path's second keyframe, a shape of six points over
    /// the four of the first, fainter, with a line from each point to where
    /// it comes from; and beside it the words shown where there is none.
    @Test func pathMatches() throws {
        let drawn = try halfDrawnPath()
        var project = drawn.project
        let timelineID = project.rootTimelineID
        let later = CMTime(value: 1, timescale: 1)
        project.editEffect(drawn.effectID, ofClip: drawn.clipID, in: timelineID) { effect in
            effect.changeControl(.path) { control in
                control.number.setAnimated(true, at: .zero)
                control.setPath(FreePath(vertices: [
                    .init(CGPoint(x: -500, y: -250)), .init(CGPoint(x: 100, y: -300)), .init(CGPoint(x: 150, y: 250)), .init(CGPoint(x: -450, y: 200)),
                ], closed: true), at: .zero)
                control.redrawPath(FreePath(vertices: [
                    .init(CGPoint(x: 520, y: 300)), .init(CGPoint(x: 100, y: 330)), .init(CGPoint(x: -150, y: 220)),
                    .init(CGPoint(x: -200, y: -200)), .init(CGPoint(x: 150, y: -380)), .init(CGPoint(x: 480, y: -200)),
                ], closed: true), at: later)
            }
        }
        let frameSize = try #require(project.timeline(id: timelineID)).frameSize
        func canvas(at time: CMTime) -> some View {
            let state = ViewerCanvasState(), effects = EffectsPanelState()
            effects.select(effect: drawn.effectID)
            state.tool = .pen
            state.showsMatches = true
            state.pen.target = PenTarget(clipID: drawn.clipID, effectID: drawn.effectID)
            state.pen.ended = true
            state.picked = PathHandles.Part.vertex(4).handle
            return ZStack {
                Color(white: 0.35)
                ViewerCanvas(
                    framing: ViewerFraming(fitMargin: 0), frameSize: frameSize, playback: PlaybackModel(),
                    handles: ViewerHandlesSource(
                        project: .constant(project), timelineID: timelineID,
                        selection: TimelineSelection(timelineID: timelineID, layerID: drawn.layerID, timelineClipID: drawn.clipID),
                        effectsState: effects, playhead: PlayheadState(time: time), state: state
                    )
                )
            }
            .frame(width: 640, height: 360)
            .clipped()
        }
        try SnapshotSupport.render(
            HStack(spacing: 4) {
                canvas(at: later)
                canvas(at: .zero)
            }
            .environment(ProjectState(project))
            .preferredColorScheme(.dark),
            "path-matches", size: CGSize(width: 1284, height: 360)
        )
    }

    /// The effects panel with a Path Mask on a shape clip: with no path
    /// yet (its row asks for one and offers Draw with Pen), and with a
    /// closed path of four points (Edit with Pen), its Feather, Expand,
    /// Keep and Amount rows under it.
    @Test func pathMaskPanel() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: timelineID)
        let shape = try #require(added)
        let maskAdded = project.addEffect(.pathMask, toClip: shape.clipID, in: timelineID)
        let maskID = try #require(maskAdded)
        let selection = TimelineSelection(timelineID: timelineID, layerID: shape.layerID, timelineClipID: shape.clipID)
        func panel(_ project: EditingProject) -> some View {
            let state = EffectsPanelState()
            state.drawWithPen = { _, _ in }
            state.collapsed = [project.clipAndLayer(shape.clipID, in: timelineID)?.clip.effects.first?.id].compactMap { $0 }.reduce(into: Set()) { $0.insert($1) }
            return EffectsPanel(
                project: .constant(project), timelineID: timelineID, selection: selection,
                playheadTime: .zero, state: state, onSeek: { _ in }, onSelectTransition: { _ in }
            )
        }
        try SnapshotSupport.render(panel(project), "path-mask-panel-empty", size: CGSize(width: 520, height: 420))
        project.editEffect(maskID, ofClip: shape.clipID, in: timelineID) { effect in
            effect.changeControl(.path) {
                $0.setPath(FreePath(vertices: [
                    .init(CGPoint(x: -100, y: -100)), .init(CGPoint(x: 100, y: -100)),
                    .init(CGPoint(x: 100, y: 100)), .init(CGPoint(x: -100, y: 100)),
                ], closed: true), at: .zero)
            }
            effect.changeControl(.maskFeather) { $0.number = AnimatedValue(ComponentValue(values: [24])) }
        }
        try SnapshotSupport.render(panel(project), "path-mask-panel", size: CGSize(width: 520, height: 420))
    }

    /// The external display synced, with handles on: the bar as it is at
    /// first, at the bottom with the viewer's controls, the frame filling
    /// the screen edge to edge, and the selected clip's box, handles and
    /// opacity chip over it.
    @Test func externalDisplaySynced() throws {
        let key = Preferences.viewerHandles
        let remembered = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(true, forKey: key)
        defer { UserDefaults.standard.set(remembered, forKey: key) }
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.addShapeLayer(.ellipse, to: timelineID)
        let shape = try #require(added)
        project.editClip(shape.clipID, in: timelineID) { clip in
            var transform = Effect(kind: .transform)
            transform.changeControl(.scale) { $0.number = AnimatedValue(ComponentValue(values: [60, 60])) }
            transform.changeControl(.position) { $0.number = AnimatedValue(ComponentValue(values: [-200, 80])) }
            clip.effects.append(transform)
        }
        let selection = TimelineSelection(timelineID: timelineID, layerID: shape.layerID, timelineClipID: shape.clipID)
        try SnapshotSupport.render(
            ExternalViewerContent(
                project: .constant(project), primaryTimelineID: .constant(timelineID), primarySelection: .constant(selection),
                sharedPlayback: PlaybackModel(), canvasState: ViewerCanvasState(), musicUses: MusicUses(), analysis: AssetAnalysis(), onClose: {}
            )
            .environment(ProjectState(project)).environment(TapeScrubber()),
            "external-display-synced", size: CGSize(width: 960, height: 600)
        )
    }

    /// The viewer's Center and Fit chips, zoomed in to 150% off center.
    @Test func viewerZoomed() throws {
        let framing = ViewerFraming()
        let size = CGSize(width: 640, height: 400)
        let mapping = framing.mapping(frameSize: CGSize(width: 1920, height: 1080), wellSize: size, backingScale: 2)
        framing.apply(mapping.zoomed(to: 1.5, about: CGPoint(x: 160, y: 120)))
        let picture = try #require(framing.current).pictureRect
        try SnapshotSupport.render(
            ZStack(alignment: .topLeading) {
                Design.Surface.well.color
                Rectangle()
                    .fill(LinearGradient(colors: [.indigo, .teal], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: picture.width, height: picture.height)
                    .position(x: picture.midX, y: picture.midY)
                ViewerFramingChips(framing: framing)
            }
            .clipped()
            .preferredColorScheme(.dark),
            "viewer-zoomed", size: size
        )
    }

    /// The loop bar as the main timeline's rail stacks it, over a sections
    /// row: a region on; the sections; a region off, greyed; one too
    /// narrow for its length, cut off; one selected; no region. The
    /// loop's cyan and the sections' bronze should read as two different
    /// rows.
    @Test func loopBar() throws {
        var project = EditingProject.empty
        project.addSection(named: "Chorus", in: project.rootTimelineID, from: .zero, to: CMTime(value: 8, timescale: 1))
        let timeline = project.timelines[0]
        let width: CGFloat = 480
        let length = CMTime(value: 12, timescale: 1)
        let viewport = TimelineViewport(durationSeconds: length.seconds, frameRate: 24, width: width, requestedPixelsPerSecond: nil, requestedScrollX: 0)
        func at(_ frames: Int64) -> CMTime { CMTime(value: frames, timescale: 24) }
        func bar(_ region: LoopRegion?, selected: Bool = false) -> some View {
            LoopBar(
                region: region, timeline: timeline, limits: CMTimeRange(start: .zero, end: length),
                x: { viewport.x(atSeconds: $0.seconds) },
                time: { CMTime(seconds: viewport.seconds(atX: $0), preferredTimescale: 600) },
                snap: { _ in nil }, onSnapIndicator: { _ in },
                onDraw: { _ in }, onAdjust: { _ in }, onRemove: {}, onToggle: {},
                isSelected: selected, onSelect: {}
            )
            .frame(width: width, height: LoopBar.height)
        }
        let sections = SectionLane(
            sections: timeline.sections, viewport: viewport,
            snap: { _, _ in nil }, resolveMove: { _, _ in nil }, resolveEdge: { _, _, _ in nil },
            onSelect: { _ in }, onCreate: { _, _ in nil }, onMove: { _, _ in },
            resolveCopy: { _, _ in nil }, onCopy: { _, _ in }, onSetEdge: { _, _, _ in },
            onRename: { _, _ in }, onDelete: { _ in }, onSnapIndicator: { _ in }
        )
        try SnapshotSupport.render(
            VStack(spacing: 0) {
                bar(LoopRegion(start: at(96), end: at(192)))
                sections
                bar(LoopRegion(start: at(48), end: at(240), isOn: false))
                bar(LoopRegion(start: at(24), end: at(30)))
                bar(LoopRegion(start: at(96), end: at(192)), selected: true)
                bar(nil)
            }
            .background(Design.Surface.raised.color)
            .preferredColorScheme(.dark),
            "loop-bar", size: CGSize(width: width, height: 6 * LoopBar.height)
        )
    }

    /// Sections following the music: one tied to a song, one with no song in
    /// it, one that doesn't follow, one too short for its name, and one of
    /// a color of its own, selected.
    @Test func sectionsFollowingMusic() throws {
        func at(_ seconds: Int64) -> CMTime { CMTime(value: seconds, timescale: 1) }
        let tied = MusicAttachment(songClipID: UUID(), assetID: UUID(), songTime: .zero)
        let sections = [
            TimelineSection(name: "Verse", start: at(0), end: at(4), followsMusic: true, music: tied),
            TimelineSection(name: "No Song", start: at(4), end: at(8), followsMusic: true),
            TimelineSection(name: "Stays Put", start: at(8), end: at(12)),
            TimelineSection(name: "Chorus 4", start: at(12), end: at(13), followsMusic: true, music: tied),
            TimelineSection(name: "Outro", start: at(13), end: at(18), color: BarColor(hex: "#E8D36A"), followsMusic: true, music: tied),
        ]
        let width: CGFloat = 640
        let viewport = TimelineViewport(durationSeconds: 18, frameRate: 24, width: width, requestedPixelsPerSecond: nil, requestedScrollX: 0)
        try SnapshotSupport.render(
            SectionLane(
                sections: sections, viewport: viewport, picks: SectionPicks(ids: [sections[4].id]),
                snap: { _, _ in nil }, resolveMove: { _, _ in nil }, resolveEdge: { _, _, _ in nil },
                onSelect: { _ in }, onCreate: { _, _ in nil }, onMove: { _, _ in },
                resolveCopy: { _, _ in nil }, onCopy: { _, _ in }, onSetEdge: { _, _, _ in },
                onRename: { _, _ in }, onDelete: { _ in }, onSnapIndicator: { _ in }
            )
            .background(Design.Surface.raised.color)
            .preferredColorScheme(.dark),
            "sections-following-music", size: CGSize(width: width, height: SectionLane.height)
        )
    }

    /// Markers: a section with one named and one near its end, and the
    /// flags over a clip's fill, beside its name.
    @Test func timelineMarkers() async throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.addSection(named: "Chorus", in: t, from: CMTime(value: 1, timescale: 1), to: CMTime(value: 7, timescale: 1))
        let section = try #require(project.timelines[0].sections.first)
        for second in [Int64(3), 6] { project.toggleMarkers(on: [.section(section.id)], at: CMTime(value: second, timescale: 1), in: t) }
        let width: CGFloat = 480
        let viewport = TimelineViewport(durationSeconds: 9.6, frameRate: 24, width: width, requestedPixelsPerSecond: nil, requestedScrollX: 0)
        var clip = TimelineClip(source: .media(UUID()), startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 8, timescale: 1))
        clip.markers = [Int64(0), 2, 5].map { TimelineMarker(time: CMTime(value: $0, timescale: 1)) }
        try SnapshotSupport.render(
            VStack(alignment: .leading, spacing: 8) {
                SectionLane(
                    sections: project.timelines[0].sections, viewport: viewport,
                    snap: { _, _ in nil }, resolveMove: { _, _ in nil }, resolveEdge: { _, _, _ in nil },
                    onSelect: { _ in }, onCreate: { _, _ in nil }, onMove: { _, _ in },
                    resolveCopy: { _, _ in nil }, onCopy: { _, _ in }, onSetEdge: { _, _, _ in },
                    onRename: { _, _ in }, onDelete: { _ in }, onSnapIndicator: { _ in }
                )
                ClipBlockView(model: .sample(clip), handlers: LiveClipHandlers(.inert()))
                    .frame(width: width, height: 40, alignment: .leading)
            }
            .background(Design.Surface.sunken.color)
            .preferredColorScheme(.dark),
            "timeline-markers", size: CGSize(width: width, height: 76)
        )
    }

    @Test func dragTimecodeLabel() throws {
        try SnapshotSupport.render(
            VStack(alignment: .leading, spacing: 12) {
                DragTimecodeLabel(value: .time(CMTime(value: 349, timescale: 24)), moved: CMTime(value: 36, timescale: 24), frameRate: 24)
                DragTimecodeLabel(value: .time(CMTime(value: 7_225, timescale: 24)), moved: CMTime(value: -1_441, timescale: 24), frameRate: 24)
                DragTimecodeLabel(value: .time(CMTime(value: 48, timescale: 24)), moved: .zero, frameRate: 24)
                DragTimecodeLabel(value: .length(CMTime(value: 30, timescale: 24)), moved: CMTime(value: 6, timescale: 24), frameRate: 24)
                DragTimecodeLabel(value: .length(CMTime(value: 12, timescale: 24)), moved: CMTime(value: 2, timescale: 24), times: "3.3", frameRate: 24)
                DragTimecodeLabel(value: nil, moved: CMTime(value: -17, timescale: 24), frameRate: 24)
            }
            .padding(20)
            .background(Design.Surface.sunken.color)
            .preferredColorScheme(.dark),
            "drag-timecode-label", size: CGSize(width: 260, height: 245)
        )
    }

    /// Clip blocks on the timeline, a row each: a video clip with its
    /// pictures; the same selected, with its shadow outside it only; the
    /// same turned off, grey and faded, then also selected, its shadow's
    /// cleared inside not showing through; clips too narrow for a name,
    /// drawn as fill and outline; a sound clip's volume ramping up.
    @Test func clipBlocks() async throws {
        let movie = FileManager.default.temporaryDirectory.appending(path: "amv-snapshot-blocks-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: movie) }
        try await writeMovie(to: movie, segments: [(60, 24), (200, 24), (120, 24), (230, 24)])
        let footage = MediaClip(
            name: "Skate", kind: .video, url: movie, duration: CMTime(value: 4, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }
        let video = TimelineClip(source: .media(footage.id), startOffset: seconds(0.4), trimStart: .zero, trimEnd: seconds(4))
        var off = video
        off.enabled = false
        let narrow = TimelineClip(source: .media(footage.id), startOffset: seconds(0.4), trimStart: .zero, trimEnd: seconds(0.3))
        let sliver = TimelineClip(source: .media(footage.id), startOffset: seconds(1.2), trimStart: .zero, trimEnd: seconds(0.08))
        let wide = TimelineClip(source: .media(footage.id), startOffset: seconds(1.6), trimStart: .zero, trimEnd: seconds(2))
        var song = TimelineClip(source: .media(UUID()), startOffset: seconds(0.4), trimStart: .zero, trimEnd: seconds(8))
        song.streams = .audio
        song.volume = AnimatedValue(0, keyframes: [Keyframe(time: seconds(1), value: -30), Keyframe(time: seconds(5), value: 0)])

        func block(_ model: ClipBlockModel) -> some View {
            ClipBlockView(model: model, handlers: LiveClipHandlers(.inert()))
        }
        func row(_ height: CGFloat, @ViewBuilder _ blocks: () -> some View) -> some View {
            ZStack(alignment: .topLeading) { blocks() }
                .frame(width: 520, height: height, alignment: .topLeading)
        }
        let pictures = ResolvedClipInfo.media(footage)
        let view = VStack(alignment: .leading, spacing: 14) {
            row(64) { block(.sample(video, info: pictures, height: 64)) }
            row(64) { block(.sample(video, info: pictures, selected: true, height: 64)) }
            row(64) { block(.sample(off, info: pictures, height: 64)) }
            row(64) { block(.sample(off, info: pictures, selected: true, height: 64)) }
            row(40) {
                block(.sample(narrow, info: pictures))
                block(.sample(sliver, info: pictures))
                block(.sample(wide, info: pictures))
            }
            row(40) { block(.sample(song, info: nil, color: Design.ClipTone.audio.color, showsVolumeLine: true)) }
        }
        .padding(20)
        .background(Design.Surface.base.color)
        .preferredColorScheme(.dark)
        try await SnapshotSupport.render(view, "clip-blocks", size: CGSize(width: 560, height: 460), settle: .seconds(2))

        // Open in the motion designer: hatched, with a lock, on a wide and
        // a narrow block, a selected one, a sound clip and a still.
        func locked(_ model: ClipBlockModel) -> ClipBlockModel {
            var model = model
            model.isLocked = true
            return model
        }
        let still = TimelineClip(source: .graphic, startOffset: seconds(0.4), trimStart: .zero, trimEnd: seconds(3))
        let lockedView = VStack(alignment: .leading, spacing: 14) {
            row(64) { block(locked(.sample(video, info: pictures, height: 64))) }
            row(64) { block(locked(.sample(video, info: pictures, selected: true, height: 64))) }
            row(40) {
                block(locked(.sample(narrow, info: pictures)))
                block(.sample(wide, info: pictures))
            }
            row(40) { block(locked(.sample(song, info: nil, color: Design.ClipTone.audio.color, showsVolumeLine: true))) }
            row(40) { block(locked(.sample(still, info: .graphic(title: "Title"), color: Design.ClipTone.graphic.color))) }
        }
        .padding(20)
        .background(Design.Surface.base.color)
        .preferredColorScheme(.dark)
        try await SnapshotSupport.render(lockedView, "clip-blocks-locked", size: CGSize(width: 560, height: 340), settle: .seconds(2))
    }

    /// Bars in colors a person gave them (docs/bar-colors.md): clips in a
    /// light, a middle and a dark preset, each plain and selected, with
    /// their names in the ink that reads (black on the light one); one
    /// turned off, greyed whatever its color; then a section and the loop
    /// region in the same color, which is allowed, and still readable.
    @Test func coloredBars() throws {
        func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }
        let light = BarColor(0xFED2CD), middle = BarColor(0x05A7A7), dark = BarColor(0x174276)
        func clip(_ color: BarColor, enabled: Bool = true) -> TimelineClip {
            var clip = TimelineClip(source: .graphic, startOffset: seconds(0.2), trimStart: .zero, trimEnd: seconds(4))
            clip.color = color
            clip.enabled = enabled
            return clip
        }
        func block(_ clip: TimelineClip, selected: Bool = false) -> some View {
            let info = ResolvedClipInfo.graphic(title: clip.color?.name ?? "Title")
            return ClipBlockView(
                model: .sample(clip, info: info, color: Design.tone(of: clip, info: info, on: .video), selected: selected),
                handlers: LiveClipHandlers(.inert())
            )
            .frame(width: 240, height: 40, alignment: .topLeading)
        }
        func row(@ViewBuilder _ blocks: () -> some View) -> some View {
            HStack(spacing: 20) { blocks() }.frame(height: 40)
        }

        var project = EditingProject.empty
        let added = project.addSection(named: "Chorus", in: project.rootTimelineID, from: .zero, to: CMTime(value: 4, timescale: 1))
        let sectionID = try #require(added)
        project.setColor(middle, ofSection: sectionID, in: project.rootTimelineID)
        let timeline = project.timelines[0]
        let width: CGFloat = 480
        let viewport = TimelineViewport(durationSeconds: 8, frameRate: 24, width: width, requestedPixelsPerSecond: nil, requestedScrollX: 0)
        let loop = LoopBar(
            region: LoopRegion(start: CMTime(value: 4, timescale: 1), end: CMTime(value: 7, timescale: 1), color: middle),
            timeline: timeline, limits: CMTimeRange(start: .zero, end: CMTime(value: 8, timescale: 1)),
            x: { viewport.x(atSeconds: $0.seconds) },
            time: { CMTime(seconds: viewport.seconds(atX: $0), preferredTimescale: 600) },
            snap: { _ in nil }, onSnapIndicator: { _ in },
            onDraw: { _ in }, onAdjust: { _ in }, onRemove: {}, onToggle: {},
            isSelected: false, onSelect: {}
        )
        let sections = SectionLane(
            sections: timeline.sections, viewport: viewport,
            snap: { _, _ in nil }, resolveMove: { _, _ in nil }, resolveEdge: { _, _, _ in nil },
            onSelect: { _ in }, onCreate: { _, _ in nil }, onMove: { _, _ in },
            resolveCopy: { _, _ in nil }, onCopy: { _, _ in }, onSetEdge: { _, _, _ in },
            onRename: { _, _ in }, onDelete: { _ in }, onSnapIndicator: { _ in }
        )

        let view = VStack(alignment: .leading, spacing: 14) {
            row { block(clip(light)); block(clip(light), selected: true) }
            row { block(clip(middle)); block(clip(middle), selected: true) }
            row { block(clip(dark)); block(clip(dark), selected: true) }
            row { block(clip(middle, enabled: false)) }
            VStack(spacing: 0) {
                loop.frame(width: width, height: LoopBar.height)
                sections
            }
            .background(Design.Surface.raised.color)
        }
        .padding(20)
        .background(Design.Surface.sunken.color)
        .preferredColorScheme(.dark)
        try SnapshotSupport.render(view, "colored-bars", size: CGSize(width: 560, height: 320))
    }

    /// Nested timeline clips showing the timeline's own frames, as video
    /// clips show their file's: the second plays a second later into the
    /// same timeline, so its pictures sit a second further left, as a slip
    /// draws them.
    @Test func nestedClipBlocks() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let url = fixture.directory.appending(path: "steps.mov")
        try await writeMovie(to: url, segments: [(40, 24), (200, 24), (110, 24), (235, 24)])
        let media = MediaClip(
            name: "steps", kind: .video, url: url, duration: CMTime(value: 4, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        let size = fixture.project.timelines[0].frameSize
        let inner = fixture.project.addTimeline(name: "Chorus", frameSize: size, frameRate: 24, colorSpace: .rec709)
        _ = fixture.project.importClip(media, intoTimeline: inner)
        let timeline = try #require(fixture.project.timeline(id: inner))
        let previews = NestedTimelinePreviews()
        previews.projectChanged(fixture.project)

        func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }
        let nested = TimelineClip(source: .timeline(inner), startOffset: seconds(0.4), trimStart: .zero, trimEnd: seconds(3))
        var slipped = nested
        slipped.trimStart = seconds(1)
        slipped.trimEnd = seconds(4)
        let tone = Design.ClipTone.nested.color
        func row(_ clip: TimelineClip, tool: TimelineTool = .arrow) -> some View {
            ClipBlockView(model: .sample(clip, info: .timeline(timeline), color: tone, height: 64, tool: tool), handlers: LiveClipHandlers(.inert()))
                .frame(width: 520, height: 64, alignment: .topLeading)
        }
        let view = VStack(alignment: .leading, spacing: 14) {
            row(nested)
            row(slipped, tool: .trim)
        }
        .padding(20)
        .environment(previews)
        .background(Design.Surface.base.color)
        .preferredColorScheme(.dark)
        try await SnapshotSupport.render(view, "nested-clip-blocks", size: CGSize(width: 560, height: 182), settle: .seconds(3))
    }

    /// A half-second clip with a keyframe on its end, the next clip's first
    /// frame, in the effects panel and in its graph: the frame shaded past
    /// the clip's brackets, and the selected effect's outline short of it.
    @Test func frameAfterTheClip() throws {
        var project = EditingProject.empty
        let id = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: id, duration: CMTime(value: 12, timescale: 24))
        let shape = try #require(added)
        let made = project.addEffect(.transform, toClip: shape.clipID, in: id)
        let transform = try #require(made)
        var control = UUID()
        project.editClip(shape.clipID, in: id) { clip in
            let e = clip.effects.index(of: transform)!
            control = clip.effects[e].controls[0].id
            clip.effects[e].controls[0].number = AnimatedValue(ComponentValue(values: [0, 0]), keyframes: [0, 12].map {
                Keyframe(time: CMTime(value: $0, timescale: 24), value: ComponentValue(values: [Double($0) * 20, 0]))
            })
        }
        let state = EffectsPanelState()
        state.select(effect: transform)
        try SnapshotSupport.render(
            EffectsPanel(
                project: .constant(project), timelineID: id,
                selection: TimelineSelection(timelineID: id, layerID: shape.layerID, timelineClipID: shape.clipID),
                playheadTime: CMTime(value: 6, timescale: 24), state: state, onSeek: { _ in }, onSelectTransition: { _ in }
            ),
            "frame-after-clip-panel", size: CGSize(width: 760, height: 420)
        )
        let hud = KeyframeGraphHUDs()
        hud.update(project: project)
        let key = ParameterKey(timelineID: id, parameter: .control(.position, clipID: shape.clipID, effectID: transform, controlID: control))
        try SnapshotSupport.render(
            KeyframeGraphView(hud: hud, key: key, input: GraphInput()), "frame-after-clip-graph", size: CGSize(width: 620, height: 320)
        )
    }

    /// A selected effect outlined whole, its controls included, in the
    /// active panel (accent) and in one that isn't (grey).
    @Test func selectedEffectOutline() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: timelineID)
        let shape = try #require(added)
        project.addEffect(.color, toClip: shape.clipID, in: timelineID)
        let selected = try #require(project.clipAndLayer(shape.clipID, in: timelineID)?.clip.effects.last?.id)
        for active in [true, false] {
            let state = EffectsPanelState()
            state.select(effect: selected)
            try SnapshotSupport.render(
                EffectsPanel(
                    project: .constant(project), timelineID: timelineID,
                    selection: TimelineSelection(timelineID: timelineID, layerID: shape.layerID, timelineClipID: shape.clipID),
                    playheadTime: .zero, state: state, onSeek: { _ in }, onSelectTransition: { _ in }
                )
                .environment(\.isInActivePanel, active),
                active ? "selected-effect-active" : "selected-effect-inactive", size: CGSize(width: 520, height: 520)
            )
        }
    }

    /// A Wiggler writing to a rectangle's Position, above an Oscillator
    /// whose target is gone: their Target, Component and Combine rows, the
    /// curve in place of a thumbnail, the generated keyframes in the lane
    /// and the note on the one that writes nothing.
    @Test func keyframingEffectsPanel() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: timelineID)
        let shape = try #require(added)
        let ids = [EffectKind.oscillator, .wiggler].map { project.addEffect($0, toClip: shape.clipID, in: timelineID) }
        let oscillatorID = try #require(ids[0])
        project.editEffect(oscillatorID, ofClip: shape.clipID, in: timelineID) {
            $0.keyframing?.target = .control(effectID: UUID(), controlID: UUID())
        }
        try SnapshotSupport.render(
            EffectsPanel(
                project: .constant(project), timelineID: timelineID,
                selection: TimelineSelection(timelineID: timelineID, layerID: shape.layerID, timelineClipID: shape.clipID),
                playheadTime: .zero, state: EffectsPanelState(), onSeek: { _ in }, onSelectTransition: { _ in }
            ),
            "keyframing-effects-panel", size: CGSize(width: 560, height: 640)
        )
    }

    /// A rectangle's Transform with Position keyframed at 0, 2 and 4 s and
    /// Rotation at 1 and 3 s: two of Position's and one of Rotation's
    /// keyframes picked (ringed in the accent), and the Position and
    /// Rotation rows picked together (both outlined).
    @Test func pickedKeyframesEffectsPanel() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: timelineID)
        let shape = try #require(added)
        let transform = project.addEffect(.transform, toClip: shape.clipID, in: timelineID)
        let transformID = try #require(transform)
        var controls: [EffectControl] = []
        project.editClip(shape.clipID, in: timelineID) { clip in
            let e = clip.effects.index(of: transformID)!
            let s = { (seconds: Int64) in CMTime(value: seconds, timescale: 1) }
            clip.effects[e].controls[0].number = AnimatedValue(ComponentValue(values: [0, 0]), keyframes: [0, 2, 4].map {
                Keyframe(time: s($0), value: ComponentValue(values: [Double($0) * 50, 0]))
            })
            if let r = clip.effects[e].controls.firstIndex(where: { $0.kind == .rotation }) {
                clip.effects[e].controls[r].number = AnimatedValue(ComponentValue(values: [0]), keyframes: [1, 3].map {
                    Keyframe(time: s($0), value: ComponentValue(values: [Double($0) * 30]))
                })
            }
            controls = clip.effects[e].controls
        }
        let position = try #require(controls.first { $0.kind == .position })
        let rotation = try #require(controls.first { $0.kind == .rotation })
        let key = { (control: EffectControl) in
            ParameterKey(timelineID: timelineID, parameter: .control(control.kind, clipID: shape.clipID, effectID: transformID, controlID: control.id))
        }
        let state = EffectsPanelState()
        let order = [transformID, position.id, rotation.id]
        state.click(effect: transformID, control: position.id, in: order, as: .only)
        state.click(effect: transformID, control: rotation.id, in: order, as: .toggle)
        state.keyframes.click(LaneKeyframePicks.Key(lane: key(position), time: CMTime(value: 2, timescale: 1)), .only)
        state.keyframes.click(LaneKeyframePicks.Key(lane: key(position), time: CMTime(value: 4, timescale: 1)), .toggle)
        state.keyframes.click(LaneKeyframePicks.Key(lane: key(rotation), time: CMTime(value: 3, timescale: 1)), .toggle)
        try SnapshotSupport.render(
            EffectsPanel(
                project: .constant(project), timelineID: timelineID,
                selection: TimelineSelection(timelineID: timelineID, layerID: shape.layerID, timelineClipID: shape.clipID),
                playheadTime: .zero, state: state, onSeek: { _ in }, onSelectTransition: { _ in }
            ),
            "picked-keyframes-effects-panel", size: CGSize(width: 640, height: 520)
        )
    }

    /// A selected Wiggler writing to the second and third seconds of its
    /// clip: its range as a band over the ruler, with a handle at each end.
    @Test func keyframingRangeBar() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: timelineID)
        let shape = try #require(added)
        let wiggler = project.addEffect(.wiggler, toClip: shape.clipID, in: timelineID)
        let id = try #require(wiggler)
        let clip = try #require(project.clipAndLayer(shape.clipID, in: timelineID)?.clip)
        project.editEffect(id, ofClip: shape.clipID, in: timelineID) {
            $0.keyframing?.setRange(start: CMTime(value: 1, timescale: 1), end: CMTime(value: 3, timescale: 1), in: clip)
        }
        let state = EffectsPanelState()
        state.select(effect: id)
        try SnapshotSupport.render(
            EffectsPanel(
                project: .constant(project), timelineID: timelineID,
                selection: TimelineSelection(timelineID: timelineID, layerID: shape.layerID, timelineClipID: shape.clipID),
                playheadTime: .zero, state: state, onSeek: { _ in }, onSelectTransition: { _ in }
            ),
            "keyframing-range-bar", size: CGSize(width: 640, height: 200)
        )
    }

    /// A Wiggler whose keyframes were edited by hand before its clip was
    /// trimmed: the Regenerate and Keep Edits row.
    @Test func keyframingEditsPanel() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: timelineID)
        let shape = try #require(added)
        _ = project.addEffect(.wiggler, toClip: shape.clipID, in: timelineID)
        project.editClip(shape.clipID, in: timelineID) { clip in
            clip.effects[1].controls[0].number.set(ComponentValue(values: [800, 400]), at: CMTime(value: 1, timescale: 1))
            clip.trimEnd = CMTimeSubtract(clip.trimEnd, CMTime(value: 1, timescale: 1))
        }
        try SnapshotSupport.render(
            EffectsPanel(
                project: .constant(project), timelineID: timelineID,
                selection: TimelineSelection(timelineID: timelineID, layerID: shape.layerID, timelineClipID: shape.clipID),
                playheadTime: .zero, state: EffectsPanelState(), onSeek: { _ in }, onSelectTransition: { _ in }
            ),
            "keyframing-edits-panel", size: CGSize(width: 560, height: 360)
        )
    }

    /// Audio Keys listening to a song's low burst, with the playhead in
    /// it: Listen To, the spectrum and its box, and the settings.
    @Test func audioKeysPanel() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: timelineID)
        let shape = try #require(added)
        let url = URL(fileURLWithPath: "/tmp/audio-keys-snapshot-\(UUID().uuidString).wav")
        let samples = tone(60, amplitude: 0.5, seconds: 1) + tone(2500, amplitude: 0.05, seconds: 1)
        SpectrogramStore.shared.set(Spectrogram.analyze(zip(samples, tone(400, amplitude: 0.1, seconds: 2)).map { $0 + $1 }), for: url)
        var song = MediaClip(
            name: "Song.wav", kind: .audio, url: url, duration: CMTime(value: 2, timescale: 1), frameRate: 24,
            colorSpace: .rec709, codecName: "PCM"
        )
        song.hasAudio = true
        project.clips.append(song)
        project.putOnMusicLayer([song.id])
        _ = project.addEffect(.audioKeys, toClip: shape.clipID, in: timelineID)
        try SnapshotSupport.render(
            EffectsPanel(
                project: .constant(project), timelineID: timelineID,
                selection: TimelineSelection(timelineID: timelineID, layerID: shape.layerID, timelineClipID: shape.clipID),
                playheadTime: CMTime(value: 1, timescale: 2), state: EffectsPanelState(), onSeek: { _ in }, onSelectTransition: { _ in }
            ),
            "audio-keys-panel", size: CGSize(width: 560, height: 560)
        )
    }

    /// The graph editor on a Position keyframed in x and y, the second
    /// keyframe eased and selected and the third a hold, stepping to the
    /// fourth: the legend's chips, the zoom sliders, the toolbar's eases and
    /// the playhead inside the clip, which starts later on the timeline
    /// than its footage does.
    @Test func keyframeGraph() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: timelineID)
        let shape = try #require(added)
        let transform = project.addEffect(.transform, toClip: shape.clipID, in: timelineID)
        let transformID = try #require(transform)
        var controlID = UUID()
        project.editClip(shape.clipID, in: timelineID) { clip in
            clip.startOffset = CMTime(value: 1, timescale: 1)
            let e = clip.effects.index(of: transformID)!
            controlID = clip.effects[e].controls[0].id
            clip.effects[e].controls[0].number = AnimatedValue(ComponentValue(values: [0, 0]), keyframes: [
                Keyframe(time: .zero, value: ComponentValue(values: [0, 0])),
                Keyframe(time: CMTime(value: 2, timescale: 1), value: ComponentValue(values: [400, 60]), easeIn: .easy, easeOut: .easy),
                Keyframe(time: CMTime(value: 4, timescale: 1), value: ComponentValue(values: [200, -40]), hold: true),
                Keyframe(time: CMTime(value: 5, timescale: 1), value: ComponentValue(values: [320, 20])),
            ])
        }
        let hud = KeyframeGraphHUDs()
        hud.update(project: project)
        hud.playhead = CMTime(value: 2, timescale: 1)
        let key = ParameterKey(timelineID: timelineID, parameter: .control(.position, clipID: shape.clipID, effectID: transformID, controlID: controlID))
        try SnapshotSupport.render(
            KeyframeGraphView(hud: hud, key: key, input: GraphInput()),
            "keyframe-graph", size: CGSize(width: 620, height: 320)
        )
    }

    /// A graph on a clip whose speed ramps from 100% to 300%, its Opacity
    /// pulsing every half second of the timeline, as Strobe Keys would make
    /// it: in Timeline Time (the toolbar's picker) the pulses are even; in
    /// Clip Time they spread apart as the clip speeds up.
    @Test func retimedKeyframeGraph() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: timelineID, duration: CMTime(value: 8, timescale: 1))
        let shape = try #require(added)
        let transform = project.addEffect(.transform, toClip: shape.clipID, in: timelineID)
        let transformID = try #require(transform)
        var controlID = UUID()
        project.editClip(shape.clipID, in: timelineID) { clip in
            clip.time.speed = AnimatedValue(100, keyframes: [
                Keyframe(time: .zero, value: 100), Keyframe(time: CMTime(value: 8, timescale: 1), value: 300),
            ])
            let e = clip.effects.index(of: transformID)!
            let opacity = clip.effects[e].controls.first { $0.kind == .opacity }!
            controlID = opacity.id
            let pulses = (0...8).map { index in
                Keyframe(
                    time: clip.sourceTime(atTimelineTime: CMTime(seconds: Double(index) * 0.5, preferredTimescale: 600)),
                    value: ComponentValue(values: [index.isMultiple(of: 2) ? 100 : 0]), hold: true
                )
            }
            clip.effects[e].controls[clip.effects[e].controlIndex(controlID)!].number = AnimatedValue(ComponentValue(values: [100]), keyframes: pulses)
        }
        let hud = KeyframeGraphHUDs()
        hud.update(project: project)
        let key = ParameterKey(timelineID: timelineID, parameter: .control(.opacity, clipID: shape.clipID, effectID: transformID, controlID: controlID))
        let defaults = UserDefaults.standard
        let before = defaults.string(forKey: Preferences.keyframeGraphTimeBasis)
        defer { defaults.set(before, forKey: Preferences.keyframeGraphTimeBasis) }
        for basis in GraphTimeBasis.allCases {
            defaults.set(basis.rawValue, forKey: Preferences.keyframeGraphTimeBasis)
            try SnapshotSupport.render(
                KeyframeGraphView(hud: hud, key: key, input: GraphInput()),
                "keyframe-graph-retimed-\(basis.rawValue)", size: CGSize(width: 620, height: 320)
            )
        }
    }

    /// Two shapes' Position graphs linked into one panel, the second shape
    /// starting 2 s after the first: one row of presets on top for the
    /// first, each graph's row with its name and Unlink, and one time slider
    /// under both, on one shared stretch of the timeline, so their
    /// keyframes, 2 s apart in each clip, sit 2 s apart across too.
    @Test func linkedKeyframeGraphs() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        var keys: [ParameterKey] = []
        for start in [1.0, 3.0] {
            let added = project.addShapeLayer(.rectangle, to: timelineID)
            let shape = try #require(added)
            let transform = project.addEffect(.transform, toClip: shape.clipID, in: timelineID)
            let effectID = try #require(transform)
            var controlID = UUID()
            project.editClip(shape.clipID, in: timelineID) { clip in
                clip.startOffset = CMTime(seconds: start, preferredTimescale: 600)
                let e = clip.effects.index(of: effectID)!
                controlID = clip.effects[e].controls[0].id
                clip.effects[e].controls[0].number = AnimatedValue(ComponentValue(values: [0, 0]), keyframes: [
                    Keyframe(time: .zero, value: ComponentValue(values: [0, 0])),
                    Keyframe(time: CMTime(value: 2, timescale: 1), value: ComponentValue(values: [300, 80]), easeIn: .easy),
                ])
            }
            keys.append(ParameterKey(timelineID: timelineID, parameter: .control(.position, clipID: shape.clipID, effectID: effectID, controlID: controlID)))
        }
        let hud = KeyframeGraphHUDs()
        hud.update(project: project)
        hud.playhead = CMTime(value: 3, timescale: 1)
        try SnapshotSupport.render(
            KeyframeGraphStack(hud: hud, link: KeyframeGraphLink(keys), input: GraphInput()),
            "keyframe-graphs-linked", size: CGSize(width: 620, height: 600)
        )
        // One graph alone: one row, its presets ending in Link With.
        try SnapshotSupport.render(
            KeyframeGraphStack(hud: hud, link: KeyframeGraphLink([keys[0]]), input: GraphInput()),
            "keyframe-graph-single", size: CGSize(width: 620, height: 320)
        )
    }

    /// The Keyframe Designer driving a shape's Position with a Wiggler: the
    /// control picker along the top, the methods with Wiggler lit, what it
    /// applies to and its settings down the left, and Position's graph
    /// with its wiggle, under the time row, on the right.
    @Test func keyframeDesigner() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: timelineID)
        let shape = try #require(added)
        let transform = project.addEffect(.transform, toClip: shape.clipID, in: timelineID)
        let transformID = try #require(transform)
        let clip = try #require(project.clipAndLayer(shape.clipID, in: timelineID)?.clip)
        let position = try #require(clip.effect(id: transformID)?.control(.position))
        let target = KeyframingTarget.control(effectID: transformID, controlID: position.id)
        let hud = KeyframeGraphHUDs()
        hud.update(project: project)
        hud.playhead = CMTime(value: 1, timescale: 1)
        func designer() -> some View {
            KeyframeDesigner(
                hud: hud, key: KeyframeDesignerKey(timelineID: timelineID, clipID: shape.clipID),
                focus: KeyframeDesignerFocus(target: target), input: GraphInput()
            )
        }
        try SnapshotSupport.render(designer(), "keyframe-designer-empty", size: CGSize(width: 900, height: 520))
        project.setKeyframing(.wiggler, driving: target, onClip: shape.clipID, in: timelineID)
        hud.update(project: project)
        try SnapshotSupport.render(designer(), "keyframe-designer-minimum", size: CGSize(width: 700, height: 400))
        try SnapshotSupport.render(
            KeyframeDesigner(
                hud: hud, key: KeyframeDesignerKey(timelineID: timelineID, clipID: shape.clipID),
                focus: KeyframeDesignerFocus(target: target), input: GraphInput()
            ),
            "keyframe-designer", size: CGSize(width: 900, height: 520)
        )
        // What the wiggle starts from, a move, with the wiggle behind it.
        var moved = project
        let baseKey = ParameterKey(
            timelineID: timelineID, parameter: .control(.position, clipID: shape.clipID, effectID: transformID, controlID: position.id), isBase: true
        )
        moved.editComponents(of: baseKey) { base in
            base.toggleKeyframe(at: .zero)
            base.toggleKeyframe(at: CMTime(value: 3, timescale: 1))
            base.set(ComponentValue(values: [60, -20]), at: CMTime(value: 3, timescale: 1))
        }
        hud.update(project: moved)
        let onBase = KeyframeDesignerFocus(target: target)
        onBase.showsBase = true
        try SnapshotSupport.render(
            KeyframeDesigner(
                hud: hud, key: KeyframeDesignerKey(timelineID: timelineID, clipID: shape.clipID), focus: onBase, input: GraphInput()
            ),
            "keyframe-designer-base", size: CGSize(width: 900, height: 520)
        )
        hud.update(project: project)
        // In its card along the bottom of the editor, which is dimmed.
        hud.showDesigner(KeyframeDesignerKey(timelineID: timelineID, clipID: shape.clipID), target: target)
        defer { hud.closeAll() }
        let editor = EditorView(
            project: .constant(project), history: ProjectHistory(project: project), analysis: AssetAnalysis(),
            replacement: MediaReplacementController(), packageURL: nil
        )
        .overlay { DraftCardStage(card: hud.designerCard) }
        try SnapshotSupport.render(editor, "keyframe-designer-card", size: CGSize(width: 1500, height: 900))
        let graph = try #require(KeyframeDesigner.parameterKey(of: target, in: clip, timelineID: timelineID))
        let time = try #require(project.components(of: graph)?.keyframes.dropFirst().first?.time)
        project.editComponents(of: graph) { $0.applyEase(.easyEase, at: time) }
        hud.update(project: project)
        try SnapshotSupport.render(KeyframeEaseControls(hud: hud, key: graph, time: time),
                                   "keyframe-ease-controls", size: CGSize(width: 300, height: 310))
    }

    /// The Keyframe Designer with Strobe Keys driving a shape's Opacity five
    /// times a second: the flashing warning under the methods, its settings
    /// under Timing, Envelope (with Duty), Levels (with Swap and what Min
    /// and Max mean under Multiply), Variation (with its pattern) and
    /// Keyframes, the note that the rate falls between frames, and the
    /// blinking opacity on the graph.
    @Test func keyframeDesignerStrobeKeys() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: timelineID)
        let shape = try #require(added)
        let transform = project.addEffect(.transform, toClip: shape.clipID, in: timelineID)
        let transformID = try #require(transform)
        let clip = try #require(project.clipAndLayer(shape.clipID, in: timelineID)?.clip)
        let opacity = try #require(clip.effect(id: transformID)?.control(.opacity))
        let target = KeyframingTarget.control(effectID: transformID, controlID: opacity.id)
        let made = project.setKeyframing(.strobeKeys, driving: target, onClip: shape.clipID, in: timelineID)
        let strobeID = try #require(made)
        project.editEffect(strobeID, ofClip: shape.clipID, in: timelineID) { effect in
            effect.changeControl(.strobeRate) { $0.setComponent(0, to: 5, at: .zero) }
            effect.keyframing?.pattern = "x.xX"
        }
        let hud = KeyframeGraphHUDs()
        hud.update(project: project)
        hud.playhead = CMTime(value: 1, timescale: 1)
        try SnapshotSupport.render(
            KeyframeDesigner(
                hud: hud, key: KeyframeDesignerKey(timelineID: timelineID, clipID: shape.clipID),
                focus: KeyframeDesignerFocus(target: target), input: GraphInput()
            ),
            "keyframe-designer-strobe-keys", size: CGSize(width: 900, height: 1100)
        )
    }

    /// The Keyframe Designer with Audio Keys driving a shape's Scale from a
    /// song, the playhead in its low burst: the spectrum and its box, with
    /// the level across it, over Scale's graph, and Listen To with the
    /// settings as fields on the left.
    @Test func keyframeDesignerAudioKeys() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: timelineID)
        let shape = try #require(added)
        let transform = project.addEffect(.transform, toClip: shape.clipID, in: timelineID)
        let transformID = try #require(transform)
        let url = URL(fileURLWithPath: "/tmp/audio-keys-editor-\(UUID().uuidString).wav")
        let samples = tone(60, amplitude: 0.5, seconds: 1) + tone(2500, amplitude: 0.05, seconds: 1)
        SpectrogramStore.shared.set(Spectrogram.analyze(zip(samples, tone(400, amplitude: 0.1, seconds: 2)).map { $0 + $1 }), for: url)
        var song = MediaClip(
            name: "Song.wav", kind: .audio, url: url, duration: CMTime(value: 2, timescale: 1), frameRate: 24,
            colorSpace: .rec709, codecName: "PCM"
        )
        song.hasAudio = true
        project.clips.append(song)
        project.putOnMusicLayer([song.id])
        let clip = try #require(project.clipAndLayer(shape.clipID, in: timelineID)?.clip)
        let scale = try #require(clip.effect(id: transformID)?.control(.scale))
        let target = KeyframingTarget.control(effectID: transformID, controlID: scale.id)
        project.setKeyframing(.audioKeys, driving: target, onClip: shape.clipID, in: timelineID)
        let hud = KeyframeGraphHUDs()
        hud.update(project: project)
        hud.playhead = CMTime(value: 1, timescale: 2)
        try SnapshotSupport.render(
            KeyframeDesigner(
                hud: hud, key: KeyframeDesignerKey(timelineID: timelineID, clipID: shape.clipID),
                focus: KeyframeDesignerFocus(target: target), input: GraphInput()
            ),
            "keyframe-designer-audio-keys", size: CGSize(width: 900, height: 620)
        )
        try SnapshotSupport.render(
            KeyframeDesigner(
                hud: hud, key: KeyframeDesignerKey(timelineID: timelineID, clipID: shape.clipID),
                focus: KeyframeDesignerFocus(target: target), input: GraphInput()
            ),
            "keyframe-designer-audio-minimum", size: CGSize(width: 700, height: 400)
        )
    }

    /// The shape button's popover: a row for each shape a new layer can
    /// start with, then SVG… for a drawing from a file.
    @Test func newShapePopover() throws {
        try SnapshotSupport.render(
            NewShapePopover(onAdd: { _ in }, onChooseSVG: {}).background(Design.Surface.overlay.color),
            "new-shape-popover", size: CGSize(width: 200, height: 230)
        )
    }

    /// The record popover before a take, with the last take's error.
    @Test func recordPopover() throws {
        try SnapshotSupport.render(
            RecordPopover(
                recorder: AudioRecorder(), onRecord: { _, _ in }, onStop: {},
                error: RecordingError.nothingRecorded.localizedDescription
            )
            .background(Design.Surface.overlay.color),
            "record-popover", size: CGSize(width: 300, height: 230)
        )
    }

    /// The record popover during a take that hears nothing at all.
    @Test func recordPopoverHearingNothing() throws {
        let recorder = AudioRecorder()
        recorder.showRecordingWithoutCapture(seconds: 0, hearsNothing: true)
        try SnapshotSupport.render(
            RecordPopover(recorder: recorder, onRecord: { _, _ in }, onStop: {}, error: nil)
                .background(Design.Surface.overlay.color),
            "record-popover-hearing-nothing", size: CGSize(width: 300, height: 260)
        )
    }

    /// The record popover in a build with recording from inputs off (one
    /// signed ad hoc for Cortex XDR): an input picked, so Record is off
    /// and the popover says why.
    @Test func recordPopoverInputsOff() throws {
        let recorder = AudioRecorder()
        recorder.inputsOff = MicrophoneAvailability.offReason
        UserDefaults.standard.removeObject(forKey: Preferences.recordingSource)
        try SnapshotSupport.render(
            RecordPopover(recorder: recorder, onRecord: { _, _ in }, onStop: {}, error: nil)
                .background(Design.Surface.overlay.color),
            "record-popover-inputs-off", size: CGSize(width: 300, height: 260)
        )
    }

    /// The record popover while a stopped take is saved.
    @Test func recordPopoverSaving() throws {
        try SnapshotSupport.render(
            RecordPopover(recorder: AudioRecorder(), isSaving: true, onRecord: { _, _ in }, onStop: {}, error: nil)
                .background(Design.Surface.overlay.color),
            "record-popover-saving", size: CGSize(width: 300, height: 200)
        )
    }

    /// Each tab of the Settings window. The window's tab is remembered,
    /// so it is put back afterwards.
    @Test func settingsWindow() throws {
        let key = "settingsTab"
        let remembered = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(remembered, forKey: key) }
        for tab in ["viewer", "timeline", "sound", "library", "projects", "layout"] {
            UserDefaults.standard.set(tab, forKey: key)
            try SnapshotSupport.render(SettingsView(), "settings-\(tab)", size: CGSize(width: 460, height: tab == "projects" ? 560 : 420))
        }
    }

    @Test func projectSettings() throws {
        try SnapshotSupport.render(
            ProjectSettingsView(project: .empty, packageURL: FileManager.default.temporaryDirectory) { _ in }, "project-settings",
            size: CGSize(width: 460, height: 640)
        )
    }

    /// The browser's tab bar at widths that fit its tabs in each style: they
    /// step down to small, then to a menu, clear of the panel's buttons.
    @Test func panelTabBarWidths() throws {
        for width in [400, 310, 280, 260, 200] {
            let bar = PanelTabBar(tabs: BrowserTab.allCases, selection: .constant(.clips), title: \.title, symbol: \.symbol, onClose: {}, closeHelp: "Close") {
                Button {} label: { Image(systemName: "plus") }
                    .buttonStyle(.icon)
            }
            try SnapshotSupport.render(bar.preferredColorScheme(.dark), "panel-tab-bar-\(width)", size: CGSize(width: width, height: 40))
        }
    }

    /// The Effects Library's Presets tab with the look recipes and one
    /// preset whose file can't be read, under the library's tab bar.
    @Test func presetsList() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-snapshot-presets-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        for recipe in LookRecipes.all.prefix(5) { try PresetStore.save(recipe.bundle, named: recipe.name, in: folder) }
        try Data("{}".utf8).write(to: folder.appending(path: "Broken.json"))
        let project = EditingProject.empty
        let library = EffectsLibrary(
            project: .constant(project), timelineID: project.rootTimelineID, selection: nil, state: EffectsPanelState(),
            tab: .constant(.presets), onClose: {}, presets: PresetsModel(folder: folder)
        )
        try SnapshotSupport.render(library.preferredColorScheme(.dark), "presets-list", size: CGSize(width: 280, height: 360))
    }

    /// The Effects Library's Effects tab: no text or shapes, which are
    /// generators, and Stroke and Text Animator under their own heading.
    @Test func effectsLibraryEffects() throws {
        let project = EditingProject.empty
        let library = EffectsLibrary(
            project: .constant(project), timelineID: project.rootTimelineID, selection: nil, state: EffectsPanelState(),
            tab: .constant(.effects), onClose: {}, presets: PresetsModel(folder: FileManager.default.temporaryDirectory.appending(path: "amv-none-\(UUID().uuidString)"))
        )
        try SnapshotSupport.render(library.preferredColorScheme(.dark), "effects-library-effects", size: CGSize(width: 280, height: 900))
    }

    /// The browser's Generators tab: text and the shapes, each making a
    /// clip of its own.
    @Test func generatorsList() throws {
        let list = GeneratorsList(onAdd: { _ in }, onAddToSelected: nil)
            .panelSurface(.base)
        try SnapshotSupport.render(list.preferredColorScheme(.dark), "generators-list", size: CGSize(width: 280, height: 420))
    }

    /// The project's shapes in the Assets tab.
    @Test func assetShapes() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        for kind in [EffectKind.star, .ellipse, .text] {
            let added = project.addShapeLayer(kind, to: main)
            let placed = try #require(added)
            guard kind == .ellipse else { continue }
            var cut = Effect(kind: .rectangle)
            cut.changeControl(.shapePosition) { $0.number = AnimatedValue(ComponentValue(values: [300, 0])) }
            cut.combining = .subtract
            project.editClip(placed.clipID, in: main) { $0.effects.append(cut) }
        }
        let shapes = ShapeAssets(
            timelineID: main, width: 256, actions: ShapeAssetActions(addName: "Add a Copy at the Playhead", add: { _ in }, design: { _ in })
        )
            .padding(Design.Space.group)
            .frame(maxHeight: .infinity, alignment: .top)
            .panelSurface(.base)
            .environment(ProjectState(project))
        try SnapshotSupport.render(shapes.preferredColorScheme(.dark), "assets-shapes", size: CGSize(width: 280, height: 260))
    }

    /// The timeline's view options, with skimming beside zoom and the
    /// areas.
    @Test func timelineViewOptions() throws {
        let popover = ViewOptionsPopover(
            zoomFraction: .constant(0.4), onFit: {}, areaLayout: .constant(TimelineAreaLayout()),
            followsPlayhead: .constant(true), beatLayers: [], beatLayerID: .constant(nil),
            clickOnBeats: .constant(false), clickFrequency: .constant(1_000), clickVolume: .constant(0.8), onPreviewClick: {}
        )
        try SnapshotSupport.render(
            popover.background(Design.Surface.floating.color).preferredColorScheme(.dark),
            "timeline-view-options", size: CGSize(width: 320, height: 640)
        )
    }

    /// Files on their way into the Assets tab: a Matroska file partway
    /// through, and one that can't tell its progress yet.
    @Test func importingClips() throws {
        let imports = MediaImports()
        let ids = imports.begin([URL(fileURLWithPath: "/Movies/Movie.mkv"), URL(fileURLWithPath: "/Movies/Interview.mov")])
        imports.update(ids[0], fraction: 0.42)
        try SnapshotSupport.render(
            VStack(alignment: .leading, spacing: 0) { ImportingClips(imports: imports) }
                .padding(10)
                .frame(width: 240, alignment: .leading)
                .background(Design.Surface.base.color)
                .preferredColorScheme(.dark),
            "importing-clips", size: CGSize(width: 240, height: 110)
        )
    }

    /// What a preset holds, as shown while the pointer rests on it: a
    /// recipe, and a stack with a renamed effect that is off.
    @Test func presetContents() throws {
        let recipe = try #require(LookRecipes.all.first { $0.name == "Infinite Tunnel" })
        var grade = Effect(kind: .color, name: "Warm")
        grade.enabled = false
        grade.controls[3].number = AnimatedValue(ComponentValue(values: [25]))
        var move = Effect(kind: .transform)
        move.controls[2].number.setAnimated(true, at: .zero)
        let url = URL(fileURLWithPath: "/dev/null")
        for (name, bundle) in [
            (recipe.name, recipe.bundle),
            ("Graded", EffectBundle(effects: [grade, move].map { EffectBundle.Effect(effect: $0) }, origin: .zero)),
        ] {
            let preset = EffectPreset(id: name, name: name, bundle: bundle, url: url)
            try SnapshotSupport.render(
                PresetContents(preset: preset).padding(20).preferredColorScheme(.dark),
                "preset-contents-\(name.lowercased().replacingOccurrences(of: " ", with: "-"))", size: CGSize(width: 300, height: 260)
            )
        }
    }

    /// The viewer while a clip is skimmed in the browser: the clip in place
    /// of the timeline, with its name and the time skimmed to.
    @Test func skimmingViewer() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "amv-snapshot-skim-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await writeMovie(to: url, segments: [(40, 24), (200, 24)])
        let clip = MediaClip(
            name: "Interview", kind: .video, url: url, duration: CMTime(value: 2, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        let skim = BrowserSkim()
        defer { skim.end() }
        skim.skim(BrowserSkim.Target(item: "clip", clip: clip, start: .zero, duration: clip.duration), at: 1.5)
        try await Task.sleep(for: .milliseconds(300)) // real time: lets the skim's frame arrive before the picture, which is for looking, not a check
        let viewer = ViewerPanel(
            playback: PlaybackModel(), hasContent: false, frameSize: CGSize(width: 1920, height: 1080),
            frameRate: 24, buildError: nil, trimPreview: TrimPreviewModel()
        )
        try SnapshotSupport.render(
            viewer.environment(skim).preferredColorScheme(.dark), "skimming-viewer", size: CGSize(width: 800, height: 520)
        )
    }

    /// The viewer of a timeline with no clips: what says so covers the
    /// picture, which stays under it for when clips come back.
    @Test func emptyViewer() throws {
        let viewer = ViewerPanel(
            playback: PlaybackModel(), hasContent: false, frameSize: CGSize(width: 1920, height: 1080),
            frameRate: 24, buildError: nil, trimPreview: TrimPreviewModel()
        )
        try SnapshotSupport.render(viewer.preferredColorScheme(.dark), "empty-viewer", size: CGSize(width: 800, height: 520))
    }

    /// The viewer's controls from a wide viewer to a narrow one, with the
    /// arrow and with the brush: collected into menus a step at a time, the
    /// time on its one line throughout.
    @Test func viewerControlsWidths() async throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        project.name = "Controls"
        for width in [820, 560, 420, 320, 240] {
            let rows = VStack(spacing: Design.Space.group) {
                ForEach([ViewerTool.arrow, .brush, .tape], id: \.self) { tool in
                    let playback = PlaybackModel(), state = ViewerCanvasState()
                    ViewerControls(
                        playback: playback, hasContent: true, frameRate: 24,
                        handles: ViewerHandlesSource(
                            project: .constant(project), timelineID: timelineID, selection: nil, effectsState: EffectsPanelState(),
                            playhead: PlayheadState(), state: state
                        ),
                        tape: (playback, true), onPlay: {}, onGo: { _ in true }
                    )
                    .onAppear { state.pick(tool) }
                    .padding(.horizontal, Design.Space.rail)
                    .padding(.vertical, Design.Space.close)
                    .rail(.raised)
                }
            }
            // The steps are measured again for the tool picked as it appears.
            try await SnapshotSupport.render(
                rows.preferredColorScheme(.dark), "viewer-controls-\(width)", size: CGSize(width: CGFloat(width), height: 170),
                settle: .seconds(2)
            )
        }
    }

    /// The viewer of a timeline whose frames are too large for the Mac's
    /// memory: the size it is drawn at beside the quality.
    @Test func viewerDrawnSmallerForMemory() async throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.timelines[0].frameSize = CGSize(width: 16_384, height: 16_384)
        for _ in 0..<4 {
            let shape = project.addShapeLayer(.ellipse, to: t, duration: CMTime(value: 1, timescale: 1))
            let placed = try #require(shape)
            _ = project.addEffect(EffectKind(package: "longShadow"), toClip: placed.clipID, in: t)
        }
        let composed = try await FrameMemory.$memory.withValue(16 * 1_073_741_824) {
            try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t, forPreview: true)
        }
        let playback = PlaybackModel()
        // Never played, so nothing that size is drawn.
        playback.prepare(
            AVPlayerItem(asset: composed.composition), with: composed,
            key: StructureKey(composition: CompositionKey(project: project)), frameRate: 24
        )
        #expect(playback.memoryScale < 1)
        let viewer = ViewerPanel(
            playback: playback, hasContent: true, frameSize: CGSize(width: 1920, height: 1080),
            frameRate: 24, buildError: nil, trimPreview: TrimPreviewModel()
        )
        try SnapshotSupport.render(viewer.preferredColorScheme(.dark), "viewer-smaller-for-memory", size: CGSize(width: 800, height: 520))
    }

    /// Two shape layers, the upper clip turned off (V): faded and without
    /// colour, where it was.
    @Test func disabledClip() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let ten = CMTime(value: 10, timescale: 1)
        let below = project.addShapeLayer(.ellipse, to: t, duration: ten)
        let above = project.addShapeLayer(.rectangle, to: t, duration: ten)
        _ = try #require(below)
        let off = try #require(above)
        project.editClip(off.clipID, in: t) { $0.enabled = false }
        UserDefaults.standard.set(420.0, forKey: Preferences.timelineHeight)
        defer { UserDefaults.standard.removeObject(forKey: Preferences.timelineHeight) }
        let editor = EditorView(
            project: .constant(project), history: ProjectHistory(project: project), analysis: AssetAnalysis(),
            replacement: MediaReplacementController(), packageURL: nil
        )
        try SnapshotSupport.render(editor, "disabled-clip", size: CGSize(width: 1500, height: 900))
    }

    /// Two shape layers, the upper one hidden: its header's eye struck
    /// through and its name dimmed, its clip faded; the lower one's eye
    /// open.
    @Test func hiddenLayer() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let ten = CMTime(value: 10, timescale: 1)
        let below = project.addShapeLayer(.ellipse, to: t, duration: ten)
        let above = project.addShapeLayer(.rectangle, to: t, duration: ten)
        _ = try #require(below)
        let hidden = try #require(above)
        project.setLayerHidden(true, hidden.layerID, in: t)
        UserDefaults.standard.set(420.0, forKey: Preferences.timelineHeight)
        defer { UserDefaults.standard.removeObject(forKey: Preferences.timelineHeight) }
        let editor = EditorView(
            project: .constant(project), history: ProjectHistory(project: project), analysis: AssetAnalysis(),
            replacement: MediaReplacementController(), packageURL: nil
        )
        try SnapshotSupport.render(editor, "hidden-layer", size: CGSize(width: 1500, height: 900))
    }

    /// Two videos with sound, the upper one's muted: its speaker badge is
    /// struck through.
    @Test func mutedClip() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        func video(_ name: String) -> MediaClip {
            MediaClip(
                name: name, kind: .video, url: nil, duration: CMTime(value: 10, timescale: 1),
                frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422", hasAudio: true
            )
        }
        let playing = project.importClip(video("Playing"), intoTimeline: t)
        let placed = project.importClip(video("Muted"), intoTimeline: t)
        _ = try #require(playing)
        let muted = try #require(placed)
        project.editClip(muted.clipID, in: t) { $0.soundMuted = true }
        UserDefaults.standard.set(420.0, forKey: Preferences.timelineHeight)
        defer { UserDefaults.standard.removeObject(forKey: Preferences.timelineHeight) }
        let editor = EditorView(
            project: .constant(project), history: ProjectHistory(project: project), analysis: AssetAnalysis(),
            replacement: MediaReplacementController(), packageURL: nil
        )
        try SnapshotSupport.render(editor, "muted-clip", size: CGSize(width: 1500, height: 900))
    }

    /// A video retimed by a speed ramp: the speed readout along its bar,
    /// each reading and its arrow on a dark shade over the thumbnails.
    @Test func retimedClip() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let video = MediaClip(
            name: "Ramped", kind: .video, url: nil, duration: CMTime(value: 10, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        let placed = project.importClip(video, intoTimeline: t)
        let ramped = try #require(placed)
        project.editClip(ramped.clipID, in: t) { clip in
            clip.time.speed = AnimatedValue(100, keyframes: [
                Keyframe(time: CMTime(value: 2, timescale: 1), value: 100),
                Keyframe(time: CMTime(value: 5, timescale: 1), value: 250),
                Keyframe(time: CMTime(value: 7, timescale: 1), value: 50),
            ])
        }
        UserDefaults.standard.set(420.0, forKey: Preferences.timelineHeight)
        defer { UserDefaults.standard.removeObject(forKey: Preferences.timelineHeight) }
        let editor = EditorView(
            project: .constant(project), history: ProjectHistory(project: project), analysis: AssetAnalysis(),
            replacement: MediaReplacementController(), packageURL: nil
        )
        try SnapshotSupport.render(editor, "retimed-clip", size: CGSize(width: 1500, height: 900))
    }
    /// Two videos over a song, each tied to the music: a green line with a
    /// point at its foot where each is tied, the first at its first frame,
    /// the second (selected, with a knob to drag) at a frame inside it,
    /// marked on the song too with its point at the top. The playhead is
    /// yellow.
    @Test func musicPoints() throws {
        let song = try SnapshotSupport.clickSong(named: "music-points-song")
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.clips = [song]
        project.putOnMusicLayer([song.id])
        func video(_ name: String) -> MediaClip {
            MediaClip(
                name: name, kind: .video, url: nil, duration: CMTime(value: 8, timescale: 1),
                frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
            )
        }
        let placedFirst = project.importClip(video("Intro"), intoTimeline: t)
        let placedSecond = project.importClip(video("Chorus"), intoTimeline: t)
        let first = try #require(placedFirst)
        let second = try #require(placedSecond)
        project.moveClip(first.clipID, in: t, layer: first.layerID, to: CMTime(value: 2, timescale: 1))
        project.moveClip(second.clipID, in: t, layer: second.layerID, to: CMTime(value: 14, timescale: 1))
        project.attachToMusic(first.clipID, in: t, at: CMTime(value: 2, timescale: 1))
        project.attachToMusic(second.clipID, in: t, at: CMTime(value: 17, timescale: 1))
        UserDefaults.standard.set(420.0, forKey: Preferences.timelineHeight)
        defer { UserDefaults.standard.removeObject(forKey: Preferences.timelineHeight) }
        let editor = EditorView(
            project: .constant(project), history: ProjectHistory(project: project), analysis: AssetAnalysis(),
            replacement: MediaReplacementController(), packageURL: nil,
            selection: TimelineSelection(timelineID: t, layerID: second.layerID, timelineClipID: second.clipID)
        )
        try SnapshotSupport.render(editor, "music-points", size: CGSize(width: 1500, height: 900))
    }

    /// The Python Console after a few lines: one typed and its value, text
    /// printed, and a traceback.
    @Test func scriptConsole() throws {
        let transcript = ScriptTranscript()
        transcript.append(.input("[c.name for c in amv.selection]"))
        transcript.append(.result("['Skate', 'Skate 2']"))
        transcript.append(.input("for c in amv.selection: print(c.start)"))
        transcript.append(ScriptOutput(stream: .stdout, text: "0\n5/2\n"))
        transcript.append(.input("amv.timeline.layer('Logo')"))
        transcript.append(.failure(ScriptFailure(
            exception: "LookupError", message: "\u{201C}Main\u{201D} has no layer called \u{201C}Logo\u{201D}", line: 1,
            traceback: "Traceback (most recent call last):\n  File \"<console>\", line 1, in <module>\nLookupError: \u{201C}Main\u{201D} has no layer called \u{201C}Logo\u{201D}\n"
        )))
        let console = ScriptConsole(transcript: transcript, runner: ScriptRunner(helper: PythonHelper(interpreter: { nil }), transcript: transcript))
        try SnapshotSupport.render(console, "script-console", size: CGSize(width: 620, height: 380))
    }

    /// The Python Console with what the app itself reports, each after
    /// "Error:" in the error tone: a script's changes not kept, and no
    /// Python to run a line. Around them, the note a script starts with
    /// and what it printed to stderr, in the primary tone like stdout.
    @Test func scriptConsoleProblems() throws {
        let transcript = ScriptTranscript()
        transcript.append(.note("Running \u{201C}Tidy Titles\u{201D}\n"))
        transcript.append(ScriptOutput(stream: .stderr, text: "2 clips have no name; skipped\n"))
        transcript.append(.problem("The project changed while \u{201C}Tidy Titles\u{201D} ran, so its changes weren't kept. Run it again."))
        transcript.append(.input("amv.selection"))
        transcript.append(.problem(ScriptHelperError.noPython.errorDescription ?? ""))
        let console = ScriptConsole(transcript: transcript, runner: ScriptRunner(helper: PythonHelper(interpreter: { nil }), transcript: transcript))
        try SnapshotSupport.render(console, "script-console-problems", size: CGSize(width: 620, height: 380))
    }

    /// The Expression's code in the Keyframe Designer: applied, with an
    /// error, and come from elsewhere, not allowed yet.
    @Test func expressionEditor() throws {
        let allowed = "swing = a * sin(t * tau * b)\nvalue + swing"
        CodeApproval.allowInSession(allowed)
        let approval = CodeApproval(file: FileManager.default.temporaryDirectory.appending(path: "amv-snapshot-\(UUID().uuidString).json"))
        approval.allow(allowed)
        let states = VStack(alignment: .leading, spacing: 24) {
            ExpressionEditor(code: allowed, failure: nil, approval: approval, notAllowedCount: 0, onApply: { _ in }, onAllowAll: {})
            ExpressionEditor(
                code: allowed, failure: "Line 2: NameError: name 'swng' is not defined (at 1.25 s)", approval: approval,
                notAllowedCount: 0, onApply: { _ in }, onAllowAll: {}
            )
            ExpressionEditor(code: "import os\nvalue", failure: nil, approval: approval, notAllowedCount: 12, onApply: { _ in }, onAllowAll: {})
        }
        .padding(16)
        .frame(width: 320)
        .background(Design.Surface.floating.color)
        .preferredColorScheme(.dark)
        try SnapshotSupport.render(states, "expression-editor", size: CGSize(width: 320, height: 700))
    }

    /// The note a refused command leaves over the editor, here for an
    /// effect added with no clip selected.
    @Test func refusalNotice() throws {
        let notice = RefusalNotice()
        notice.tell("Select a clip on the timeline to add Glow to.")
        let done = RefusalNotice()
        done.report("Mask snapped to the lines of the layers below. 82% of the outline is on them; the rest is as you drew it.")
        let view = VStack(spacing: Design.Space.group) {
            RefusalNoticeView(notice: notice, onlyInKeyWindow: false)
            RefusalNoticeView(notice: done, onlyInKeyWindow: false)
        }
            .padding(Design.Space.sheet)
            .frame(width: 520, height: 180, alignment: .top)
            .background(Design.Surface.base.color)
            .preferredColorScheme(.dark)
        try SnapshotSupport.render(view, "refusal-notice", size: CGSize(width: 520, height: 180))
    }

    /// A Subject Mask's section in the effects panel, three ways: its
    /// mattes being found, found with fixes made, and not found yet, when
    /// the Fix at Fix Point menu is off. One row: Paint in Viewer, the menu
    /// of fixes at the Fix Point, and the fixes counted in a menu.
    @Test func subjectMaskSection() throws {
        func section(_ status: String, working: Bool, canFix: Bool, fixes: Int, here: Int) -> SubjectMaskSection {
            // The found one has frames worth a look: ten, eight listed.
            let hard: [SubjectMaskSection.HardFrame] = !canFix ? [] : (0..<10).map { index in
                let time = CMTime(value: Int64(49 + index), timescale: 24)
                return SubjectMaskSection.HardFrame(
                    time: time, timecode: SubjectMaskSection.short(time.timecode(frameRate: 24)), outcome: index == 3 ? .unsure : .repaired
                )
            }
            return SubjectMaskSection(
                status: status, isWorking: working, canFix: canFix, fixCount: fixes, fixesHere: here, hardFrames: hard,
                onFix: { _ in }, onBrush: {}, onRemoveFixesHere: {}, onRemoveAllFixes: {}
            )
        }
        let view = VStack(alignment: .leading, spacing: 12) {
            section("Finding the subject in E12.mkv: 40%. Nothing is cut here until it is found.", working: true, canFix: false, fixes: 0, here: 0)
            section(
                "Found for this frame. With Show Handles on, click in the viewer to add an area to the subject; Option-click to remove one.",
                working: false, canFix: true, fixes: 3, here: 1
            )
            section("Not found for this frame yet. Nothing is cut here until it is.", working: false, canFix: false, fixes: 0, here: 0)
        }
        .frame(width: 340, alignment: .topLeading)
        .padding(.vertical, 8)
        .background(Design.Surface.base.color)
        .preferredColorScheme(.dark)
        try SnapshotSupport.render(view, "subject-mask-section", size: CGSize(width: 340, height: 420))
    }

    /// The card over the middle of the viewer while mattes are made: a scene
    /// in each of its two parts, the second of a long file name with more
    /// after it.
    @Test func subjectMaskProgressCard() throws {
        let view = VStack(spacing: 12) {
            SubjectMaskProgressCard(name: "E12.mkv", progress: 0.21, scenesLeft: 1)
            SubjectMaskProgressCard(name: "Shampoo commercial final cut v3 (2).mov", progress: 0.74, scenesLeft: 4)
        }
        .frame(width: 480, height: 220)
        .background(LinearGradient(colors: [.orange, .teal], startPoint: .topLeading, endPoint: .bottomTrailing))
        .preferredColorScheme(.dark)
        try SnapshotSupport.render(view, "subject-mask-progress", size: CGSize(width: 480, height: 220))
    }

    /// The viewer's notice while a clip's ProRes copy is made, and while
    /// it waits its turn, beside the timeline's violet strip over that
    /// clip, above the render strip.
    @Test func processingNotice() throws {
        let width: CGFloat = 480
        let viewport = TimelineViewport(durationSeconds: 12, frameRate: 24, width: width, requestedPixelsPerSecond: nil, requestedScrollX: 0)
        let span = ProcessingSpan(clipID: UUID(), range: CMTimeRange(start: CMTime(value: 4, timescale: 1), end: CMTime(value: 9, timescale: 1)), name: "Movie")
        let segments = [CMTimeRange(start: .zero, end: CMTime(value: 12, timescale: 1))]
        // A made-up frame: sky, ground and a figure, to blur.
        let made = CGContext(
            data: nil, width: 640, height: 346, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )
        let frameContext = try #require(made)
        frameContext.setFillColor(CGColor(red: 0.45, green: 0.65, blue: 0.95, alpha: 1))
        frameContext.fill(CGRect(x: 0, y: 0, width: 640, height: 346))
        frameContext.setFillColor(CGColor(red: 0.3, green: 0.55, blue: 0.3, alpha: 1))
        frameContext.fill(CGRect(x: 0, y: 0, width: 640, height: 120))
        frameContext.setFillColor(CGColor(red: 0.9, green: 0.75, blue: 0.6, alpha: 1))
        frameContext.fillEllipse(in: CGRect(x: 260, y: 160, width: 90, height: 110))
        frameContext.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.25, alpha: 1))
        frameContext.fill(CGRect(x: 240, y: 40, width: 130, height: 130))
        let blurred = frameContext.makeImage().flatMap(ProcessingPosters.blurred)
        let backdrop = try #require(blurred)
        let view = VStack(spacing: 12) {
            HStack(spacing: 12) {
                ProcessingNoticeCard(name: "Movie", progress: 0.42, backdrop: backdrop)
                ProcessingNoticeCard(name: "A very long file name from a camera card 0042.mkv", progress: nil)
            }
            .frame(height: 200)
            VStack(spacing: 1) {
                CopyStatusLine(viewport: viewport, spans: [span])
                Canvas { context, size in
                    for range in segments {
                        let rect = CGRect(x: viewport.x(atSeconds: range.start.seconds), y: 0, width: viewport.x(atSeconds: range.end.seconds), height: size.height)
                        context.fill(Path(rect), with: .color(Design.statusDone))
                    }
                }
                .frame(width: width, height: RenderStatusStrip.height)
            }
            .frame(height: 30, alignment: .bottom)
            .background(Design.Surface.sunken.color)
        }
        .padding(12)
        .background(Design.viewerSurround)
        .preferredColorScheme(.dark)
        try SnapshotSupport.render(view, "processing-notice", size: CGSize(width: 504, height: 270))
    }

    /// The timeline's pointers, drawn as images at twice their size: a
    /// snapshot has no pointer in it.
    @Test func timelinePointers() throws {
        let rows: [[TimelinePointer]] = [
            TimelineTool.allCases.map { .tool($0) },
            TimelineTool.allCases.map { .clip($0, isCarried: false) },
            TimelineTool.allCases.filter(\.dragsEdges).map { .sideways($0) } + [.transitionLength, .closedHand],
            TimelinePointer.TrimAction.allCases.map { .trim($0) },
        ]
        let view = VStack(spacing: 16) {
            ForEach(rows.indices, id: \.self) { row in
                HStack(spacing: 16) {
                    ForEach(rows[row], id: \.self) { pointer in
                        let image = pointer.cursor.image
                        Image(nsImage: image)
                            .resizable()
                            .frame(width: image.size.width * 2, height: image.size.height * 2)
                            .frame(width: 80, height: 70)
                            .background(Design.ClipTone.video.color)
                    }
                }
            }
        }
        .padding(12)
        .background(Design.Surface.sunken.color)
        .preferredColorScheme(.dark)
        try SnapshotSupport.render(view, "timeline-pointers", size: CGSize(width: 500, height: 356))
    }

    /// The Trim tool: a row with a cut picked for the keys to roll, one
    /// with the end of a clip picked and one with the start, and the
    /// viewer's two frames at a cut.
    @Test func trimTool() throws {
        let row = TrimRowFixture()
        let model = TrimPreviewModel()
        model.showCut(
            outgoing: TrimPreviewFrame(source: .file(URL(fileURLWithPath: "/dev/null")), time: .zero, label: CMTime(value: 47, timescale: 24)),
            incoming: TrimPreviewFrame(source: .file(URL(fileURLWithPath: "/dev/zero")), time: .zero, label: CMTime(value: 100, timescale: 24))
        )
        let view = VStack(alignment: .leading, spacing: 14) {
            ForEach([TrimEdit.roll(.leading), .ripple(.leading), .ripple(.trailing)], id: \.self) { edit in
                row.view(editPoint: EditPoint(layerID: row.layerID, clipID: row.b, edit: edit))
            }
            TrimPreviewOverlay(model: model, frameRate: 24, aspectRatio: 16.0 / 9)
        }
        .padding(20)
        .background(Design.Surface.base.color)
        .preferredColorScheme(.dark)
        try SnapshotSupport.render(view, "trim-tool", size: CGSize(width: 640, height: 440))
        model.clear()
    }
}
