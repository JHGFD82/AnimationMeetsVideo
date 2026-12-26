import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

private func seconds(_ value: Double) -> CMTime {
    CMTime(seconds: value, preferredTimescale: 600)
}

/// Main with a 60 second song on a Music layer from 0:00, and a timeline
/// "Part", 10 seconds of footage, nested at 0:30 playing from its 2nd second.
private struct Fixture {
    var project = EditingProject.empty
    let song = MediaClip(name: "Song", kind: .audio, url: nil, duration: seconds(60), frameRate: 0, colorSpace: .rec709, codecName: "AAC", hasAudio: true)
    let shot = MediaClip(name: "Shot", kind: .video, url: nil, duration: seconds(20), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
    let songLayer: UUID
    let songClip: UUID
    let part: UUID
    let partClip: UUID

    var main: UUID { project.rootTimelineID }
    var view: MusicView { MusicView(timelineID: part) }

    init(nested: Bool = true) {
        project.addMedia(song)
        project.addMedia(shot)
        var clip = TimelineClip(source: .media(song.id), startOffset: .zero, trimStart: .zero, trimEnd: seconds(60))
        clip.streams = .audio
        let layer = TimelineLayer(customName: nil, kind: .music, clips: [clip])
        (songLayer, songClip) = (layer.id, clip.id)
        part = project.addTimeline(name: "Part", frameSize: CGSize(width: 1920, height: 1080), frameRate: 24, colorSpace: .rec709)
        let footage = TimelineClip(source: .media(shot.id), startOffset: .zero, trimStart: .zero, trimEnd: seconds(10))
        project.timelines[1].layers = [TimelineLayer(customName: nil, clips: [footage])]
        let nest = TimelineClip(source: .timeline(part), startOffset: seconds(30), trimStart: seconds(2), trimEnd: seconds(10))
        partClip = nest.id
        project.timelines[0].layers = (nested ? [TimelineLayer(customName: nil, clips: [nest])] : []) + [layer]
    }

    func mainSong(_ project: EditingProject) -> TimelineClip? { project.clipAndLayer(songClip, in: main)?.clip }
    func shownSong(_ project: EditingProject, in view: MusicView? = nil) -> TimelineClip? {
        let view = view ?? self.view
        return project[musicIn: view].clipAndLayer(songClip, in: view.timelineID)?.clip
    }
}

@Suite struct ProjectMusicTests {
    @Test func aNestedTimelineHasTheMusicPlayingOverIt() throws {
        let fixture = Fixture()
        let shown = try #require(fixture.shownSong(fixture.project))
        // Its 2nd second plays at 0:30, so the song began 28 seconds before it.
        #expect(shown.startOffset == seconds(-28))
        #expect(shown.sourceTime(atTimelineTime: seconds(2)) == seconds(30))
        let timeline = try #require(fixture.project[musicIn: fixture.view].timeline(id: fixture.part))
        #expect(timeline.duration == seconds(10))
        #expect(!timeline.tiesFootageToMusic)
    }

    @Test func aPatternShowsNoMusic() {
        let fixture = Fixture()
        var project = fixture.project
        project.updateTimeline(fixture.part) { $0.pattern = PatternSetup() }
        #expect(project[musicIn: fixture.view] == project)
        // Music a script puts in one still goes to Main.
        let layer = TimelineLayer(customName: nil, kind: .music, clips: [])
        project.timelines[1].layers.insert(layer, at: 0)
        let gathered = project.gatherMusic()
        #expect(gathered)
        #expect(project.timeline(id: fixture.part)?.layers.contains { $0.kind == .music } == false)
        #expect(project.timeline(id: fixture.main)?.layers.filter { $0.kind == .music }.count == 2)
    }

    @Test func readingAndWritingBackChangesNothing() {
        let fixture = Fixture()
        var project = fixture.project
        let shown = project[musicIn: fixture.view]
        project[musicIn: fixture.view] = shown
        #expect(project == fixture.project)
        #expect(project[musicIn: MusicView(timelineID: fixture.main)] == project)
    }

    @Test func editsInANestedTimelineReachMain() throws {
        let fixture = Fixture()
        var project = fixture.project
        // Later, then back as far as Main's start and no further.
        project[musicIn: fixture.view].moveClip(fixture.songClip, in: fixture.part, layer: fixture.songLayer, to: seconds(-27))
        #expect(fixture.mainSong(project)?.startOffset == seconds(1))
        project[musicIn: fixture.view].moveClip(fixture.songClip, in: fixture.part, layer: fixture.songLayer, to: seconds(-40))
        #expect(fixture.mainSong(project)?.startOffset == .zero)
        // Split at the nested timeline's 4th second: 0:32 in Main.
        project[musicIn: fixture.view].split(fixture.songClip, in: fixture.part, layer: fixture.songLayer, atTimelineTime: seconds(4))
        let pieces = try #require(project.timeline(id: fixture.main)?.layer(id: fixture.songLayer)?.clips)
        #expect(pieces.map(\.startOffset).sorted() == [.zero, seconds(32)])
        let own = project.timeline(id: fixture.part)?.layers.contains { $0.kind == .music }
        #expect(own == false)
        project[musicIn: fixture.view].deleteLayer(fixture.songLayer, in: fixture.part)
        let left = project.timeline(id: fixture.main)?.layers.contains { $0.kind == .music }
        #expect(left == false)
    }

    @Test func layerKeyframesAreShownInTheOpenTimelinesTime() {
        let fixture = Fixture()
        var project = fixture.project
        project.editVolume(of: fixture.songLayer, in: fixture.main) { volume in
            volume = AnimatedValue(0, keyframes: [Keyframe(time: seconds(31), value: -6)])
        }
        let before = project
        let shown = project[musicIn: fixture.view].timeline(id: fixture.part)?.layer(id: fixture.songLayer)
        #expect(shown?.volume.keyframes.map(\.time) == [seconds(3)])
        project[musicIn: fixture.view].editVolume(of: fixture.songLayer, in: fixture.part) { $0.set(-12, at: seconds(5)) }
        let stored = project.timeline(id: fixture.main)?.layer(id: fixture.songLayer)
        #expect(stored?.volume.keyframes.map(\.time) == [seconds(31), seconds(33)])
        #expect(project.timeline(id: fixture.part) == before.timeline(id: fixture.part))
    }

    @Test func musicAddedInANestedTimelineGoesToMain() throws {
        let fixture = Fixture()
        var project = fixture.project
        var clip = TimelineClip(source: .media(fixture.song.id), startOffset: seconds(3), trimStart: .zero, trimEnd: seconds(5))
        clip.streams = .audio
        let layer = TimelineLayer(customName: nil, kind: .music, clips: [clip])
        // Through the editor, or past it as a script does.
        var scripted = project
        project[musicIn: fixture.view].timelines[1].layers.insert(layer, at: 0)
        scripted.timelines[1].layers.insert(layer, at: 0)
        let gathered = scripted.gatherMusic()
        #expect(gathered)
        #expect(scripted == project)
        #expect(project.clipAndLayer(clip.id, in: fixture.main)?.clip.startOffset == seconds(31))
        #expect(project.timeline(id: fixture.part)?.layers.count == 1)
    }

    @Test func eachUseHasItsOwnPartOfTheSong() throws {
        let fixture = Fixture()
        var project = fixture.project
        let again = TimelineClip(source: .timeline(fixture.part), startOffset: seconds(10), trimStart: .zero, trimEnd: seconds(5))
        project.timelines[0].layers.insert(TimelineLayer(customName: nil, clips: [again]), at: 0)
        let uses = project.musicUses(of: fixture.part)
        #expect(uses.map(\.start) == [seconds(10), seconds(30)])
        #expect(fixture.shownSong(project)?.startOffset == seconds(-10))
        let later = MusicView(timelineID: fixture.part, path: MusicPath(root: fixture.main, clips: [fixture.partClip]))
        #expect(fixture.shownSong(project, in: later)?.startOffset == seconds(-28))
        let one = project[musicIn: fixture.view].editCount, stamped = project[musicIn: later].editCount
        #expect(one == 0 && stamped == 0)
        project.stampEdit(since: nil)
        #expect(project[musicIn: fixture.view].editCount != project[musicIn: later].editCount)
        #expect(project[musicIn: fixture.view].timelines[1].version != project[musicIn: later].timelines[1].version)
    }

    @Test func aTimelineInsideANestedOneAddsTheOffsets() {
        let fixture = Fixture()
        var project = fixture.project
        let inner = project.addTimeline(name: "Inner", frameSize: CGSize(width: 1920, height: 1080), frameRate: 24, colorSpace: .rec709)
        let clip = TimelineClip(source: .timeline(inner), startOffset: seconds(5), trimStart: seconds(1), trimEnd: seconds(3))
        project.timelines[1].layers.append(TimelineLayer(customName: nil, clips: [clip]))
        #expect(project.musicUses(of: inner).map(\.start) == [seconds(33)])
        #expect(fixture.shownSong(project, in: MusicView(timelineID: inner))?.startOffset == seconds(-32))
    }

    @Test func aTimelineNothingPlaysHasTheMusicAsMainDoes() throws {
        let fixture = Fixture(nested: false)
        let timeline = try #require(fixture.project[musicIn: fixture.view].timeline(id: fixture.part))
        #expect(fixture.shownSong(fixture.project)?.startOffset == .zero)
        #expect(timeline.duration == seconds(60))
        #expect(timeline.tiesFootageToMusic)
        // Its own length, which nesting it goes by, is still its footage's.
        #expect(fixture.project.timeline(id: fixture.part)?.duration == seconds(10))
    }

    @Test func footageInAnAlternateCutFollowsTheSong() throws {
        let fixture = Fixture(nested: false)
        var project = fixture.project
        project.followMusic(from: project)
        #expect(project.timelines[1].layers[0].clips[0].music?.songClipID == fixture.songClip)
        let before = project
        project.moveClip(fixture.songClip, in: fixture.main, layer: fixture.songLayer, to: seconds(5))
        project.followMusic(from: before)
        #expect(project.timelines[1].layers[0].clips[0].startOffset == seconds(5))
        #expect(project.timelines[1].layers.count == 1)
    }

    @Test func aNestedTimelineIsCarriedByItsClip() {
        let fixture = Fixture()
        var project = fixture.project
        project.followMusic(from: project)
        let before = project
        project[musicIn: fixture.view].moveClip(fixture.songClip, in: fixture.part, layer: fixture.songLayer, to: seconds(-23))
        project.followMusic(from: before)
        #expect(project.clipAndLayer(fixture.partClip, in: fixture.main)?.clip.startOffset == seconds(35))
        #expect(project.timeline(id: fixture.part) == before.timeline(id: fixture.part))
        #expect(fixture.shownSong(project)?.startOffset == seconds(-28))
    }

    @Test func aTimelineHoldingMainHearsTheMusicThroughIt() throws {
        let fixture = Fixture()
        var project = fixture.project
        let reel = project.addTimeline(name: "Reel", frameSize: CGSize(width: 1920, height: 1080), frameRate: 24, colorSpace: .rec709)
        let clip = TimelineClip(source: .timeline(fixture.main), startOffset: seconds(5), trimStart: .zero, trimEnd: seconds(20))
        project.timelines[2].layers = [TimelineLayer(customName: nil, clips: [clip])]
        let timeline = try #require(project[musicIn: MusicView(timelineID: reel)].timeline(id: reel))
        let music = try #require(timeline.layer(id: fixture.songLayer))
        #expect(music.clips[0].startOffset == seconds(5))
        #expect(music.shared?.isHeard == false)
        #expect(timeline.duration == seconds(25))
    }

    @Test func effectsHearTheSameHoweverTheTimelineWasOpened() throws {
        let fixture = Fixture()
        let stored = try #require(fixture.project.timeline(id: fixture.part))
        let lens = fixture.project[musicIn: fixture.view]
        let shown = try #require(lens.timeline(id: fixture.part))
        #expect(fixture.project.followedLayer(fixture.songLayer, in: stored)?.clips[0].startOffset == seconds(-28))
        #expect(lens.withProjectMusic(shown) == fixture.project.withProjectMusic(stored))
        // Nested, its whole mix is only its own sound, as before.
        #expect(lens.heardMix(of: shown) == stored)
    }

    @Test func songsStayInMainWhenClipsAreNestedOrDuplicated() throws {
        let fixture = Fixture()
        var project = fixture.project
        let result = project.nestClips([fixture.songClip, fixture.partClip], in: fixture.main, named: "Nested 1")
        let nested = try #require(result)
        #expect(project.timeline(id: nested.timelineID)?.layers.count == 1)
        #expect(fixture.mainSong(project) != nil)
        let duplicated = project.duplicateTimeline(fixture.main)
        let copy = try #require(duplicated)
        let hasMusic = project.timeline(id: copy)?.layers.contains { $0.kind == .music }
        #expect(hasMusic == false)
        let shown = project[musicIn: MusicView(timelineID: copy)].timeline(id: copy)
        #expect(shown?.layer(id: fixture.songLayer) != nil)
    }

    @Test func theClipSelectedInMusicIsFoundInAnyTimeline() {
        let fixture = Fixture()
        let selection = TimelineSelection(timelineID: fixture.part, layerID: fixture.songLayer, timelineClipID: fixture.songClip)
        #expect(fixture.project.timelineClip(of: selection)?.id == fixture.songClip)
    }
}

/// Opening projects whose timelines had Music layers of their own.
@Suite struct MusicConversionTests {
    private func ownSong(_ fixture: Fixture, at start: Double, from trim: Double, lasting length: Double) -> TimelineLayer {
        var clip = TimelineClip(source: .media(fixture.song.id), startOffset: seconds(start), trimStart: seconds(trim), trimEnd: seconds(trim + length))
        clip.streams = .audio
        return TimelineLayer(customName: nil, kind: .music, clips: [clip])
    }

    @Test func aProjectWithMusicOnlyInMainIsLeftAlone() {
        let fixture = Fixture()
        var project = fixture.project
        let conversion = project.convertMusicToProject()
        #expect(conversion.isEmpty)
        #expect(project == fixture.project)
    }

    @Test func theSameSongAtTheSameMomentIsTakenOut() throws {
        let fixture = Fixture()
        var project = fixture.project
        let own = ownSong(fixture, at: 2, from: 30, lasting: 8)
        project.timelines[1].layers.append(own)
        var effect = Effect.make(.beatKeys, among: [])
        effect.keyframing = KeyframingSetup()
        effect.keyframing?.beatLayer = own.id
        project.timelines[1].layers[0].clips[0].effects = [effect]
        let conversion = project.convertMusicToProject()
        #expect(conversion == MusicConversion(matched: ["Part"]))
        #expect(project.timelines[1].layers.count == 1)
        // What followed it follows Main's.
        #expect(project.timelines[1].layers[0].clips[0].effects[0].keyframing?.beatLayer == fixture.songLayer)
    }

    @Test func otherMusicBecomesSound() {
        let fixture = Fixture()
        var project = fixture.project
        project.timelines[1].layers.append(ownSong(fixture, at: 2, from: 0, lasting: 8))
        let conversion = project.convertMusicToProject()
        #expect(conversion == MusicConversion(madeSound: ["Part"]))
        #expect(project.timelines[1].layers.map(\.kind) == [.video, .sound])
        #expect(project.timelines[0] == fixture.project.timelines[0])
    }

    @Test func aSongMainHasMutedIsNotAMatch() {
        let fixture = Fixture()
        var project = fixture.project
        project.editClip(fixture.songClip, in: fixture.main) { $0.soundMuted = true }
        project.timelines[1].layers.append(ownSong(fixture, at: 2, from: 30, lasting: 8))
        let conversion = project.convertMusicToProject()
        #expect(conversion == MusicConversion(madeSound: ["Part"]))
    }

    @Test func theFileFromBeforeIsKeptOnce() throws {
        let package = FileManager.default.temporaryDirectory.appending(path: "amv-before-\(UUID().uuidString).amv", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: package) }
        let file = package.appending(path: "project.json")
        try Data("one".utf8).write(to: file)
        let first = try ProjectStore.keepFileFromBeforeMusic(file, in: package)
        let again = try ProjectStore.keepFileFromBeforeMusic(file, in: package)
        #expect(first == again)
        try Data("two".utf8).write(to: file)
        let second = try ProjectStore.keepFileFromBeforeMusic(file, in: package)
        #expect(second != first)
        let kept = try String(contentsOf: first, encoding: .utf8)
        #expect(kept == "one")
    }

    @Test func theOnlyMusicMovesToMainAsItWasHeardThere() throws {
        let fixture = Fixture()
        var project = fixture.project
        project.timelines[0].layers.removeAll { $0.kind == .music }
        // Heard in Main from the nested clip's start, 2 seconds in, to its
        // end, though the song runs on.
        project.timelines[1].layers.append(ownSong(fixture, at: 0, from: 0, lasting: 40))
        let conversion = project.convertMusicToProject()
        #expect(conversion == MusicConversion(moved: ["Part"]))
        let song = try #require(project.timelines[0].layers.last?.clips.first)
        #expect(song.startOffset == seconds(30))
        #expect(song.trimStart == seconds(2))
        #expect(song.trimEnd == seconds(10))
        #expect(project.timelines[1].layers.count == 1)
    }
}

/// The sound itself: through the player's build, as exported.
@Suite struct ProjectMusicSoundTests {
    @Test func theSongIsHeardOnceInEachTimeline() async throws {
        let tone = try AudioMixSupport.tone(frequency: 440, amplitude: 0.25, seconds: 4)
        defer { try? FileManager.default.removeItem(at: tone) }
        var (project, _, layerID) = try AudioMixSupport.project(playing: tone, seconds: 4)
        let main = project.rootTimelineID
        project.updateLayer(layerID, in: main) { $0.kind = .music }
        // Silent until 0:02, then full.
        project.editVolume(of: layerID, in: main) { volume in
            var silent = Keyframe(time: .zero, value: AudioLevel.silence)
            silent.hold = true
            volume = AnimatedValue(0, keyframes: [silent, Keyframe(time: seconds(2), value: 0)])
        }
        // A second of shape, nested from 0:02.5.
        let part = project.addTimeline(name: "Part", frameSize: CGSize(width: 320, height: 180), frameRate: 24, colorSpace: .rec709)
        let shape = TimelineClip(source: .graphic, startOffset: .zero, trimStart: .zero, trimEnd: seconds(1))
        project.updateTimeline(part) { $0.layers = [TimelineLayer(customName: nil, clips: [shape])] }
        let nest = TimelineClip(source: .timeline(part), startOffset: seconds(2.5), trimStart: .zero, trimEnd: seconds(1))
        project.updateTimeline(main) { $0.layers.insert(TimelineLayer(customName: nil, clips: [nest]), at: 0) }

        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-music-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let whole = folder.appending(path: "main.wav")
        try await AudioExport.exportMix(project: project, timelineID: main, loudness: .asMixed, to: whole)
        let inMain = try peaks(of: whole)
        #expect(inMain.count == 4)
        #expect(inMain[0] < 0.001)
        // Once, not again through the nested timeline.
        #expect(abs(inMain[3] - 0.25) < 0.01)

        let shown = project[musicIn: MusicView(timelineID: part)]
        let nested = folder.appending(path: "part.wav")
        try await AudioExport.exportMix(project: shown, timelineID: part, loudness: .asMixed, to: nested)
        let inPart = try peaks(of: nested)
        #expect(inPart.count == 1)
        // At the level its layer has at 0:02.5, not at the song's start.
        #expect(abs(inPart[0] - 0.25) < 0.01)

        let stems = try await AudioExport.exportStems(project: shown, timelineID: part, named: "Part", in: folder.appending(path: "stems"))
        #expect(stems.count == 1)
        let stem = try peaks(of: try #require(stems.first))
        #expect(stem.count == 1)
    }

    /// The loudest sample in each second, the last one rounded in.
    private func peaks(of url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let samples = try #require(buffer.floatChannelData)[0]
        let rate = Int(file.fileFormat.sampleRate), length = Int(buffer.frameLength)
        return (0..<Int((Double(length) / Double(rate)).rounded())).map { second in
            (second * rate..<min(length, (second + 1) * rate)).map { abs(samples[$0]) }.max() ?? 0
        }
    }
}
