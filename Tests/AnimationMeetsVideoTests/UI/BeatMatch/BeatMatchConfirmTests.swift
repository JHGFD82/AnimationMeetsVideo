import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Confirming the beat match panel (`BeatMatchController.confirm`).
@MainActor
@Suite(.serialized) struct BeatMatchConfirmTests {
    /// The draft is made from the map the panel opened on: written over a
    /// map changed meanwhile (a script, another window, the file), it
    /// lost that change (code-review-notes.md, F25). It is written only
    /// over the map it was made from.
    @Test func theDraftIsWrittenOnlyOverTheMapItWasMadeFrom() throws {
        let song = try SnapshotSupport.clickSong(named: "beat-match-confirm")
        let session = BeatMatchSession(asset: song, url: try #require(song.url))
        defer { session.end() }
        session.chooseOneTempo()
        session.addBeat(at: 8, position: 1)
        let elsewhere = session.map
        session.addBeat(at: 16, position: 1)
        let draft = session.map
        #expect(draft != elsewhere && draft != session.original)

        var project = EditingProject.empty
        project.clips.append(song)
        // Unchanged since the panel opened: written.
        #expect(BeatMatchController.write(draft, over: session.original, assetID: song.id, in: &project))
        #expect(project.mediaClip(id: song.id)?.beatMap == draft)
        // Changed elsewhere meanwhile: left as it is, for the person to choose.
        let index = try #require(project.clips.firstIndex(id: song.id))
        project.clips[index].beatMap = elsewhere
        #expect(!BeatMatchController.write(draft, over: session.original, assetID: song.id, in: &project))
        #expect(project.mediaClip(id: song.id)?.beatMap == elsewhere)
    }

    /// A song confirmed in one project is offered in another, where its
    /// file is aligned differently, at the same moments of the file.
    @Test func aConfirmedSongIsOfferedInAnotherProject() async throws {
        var song = try SnapshotSupport.clickSong(named: "beat-match-library")
        song.hasAudio = true
        let library = BeatLibrary(folder: FileManager.default.temporaryDirectory.appending(path: "amv-beats-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: library.folder) }
        var matched = song
        matched.beatMap = .noBeat(duration: song.duration)
        matched.beatMap.sections[0].kind = .consistent
        matched.beatMap.sections[0].beats = [MappedBeat(time: CMTime(value: 48_000, timescale: 48_000), isPinned: true)]
        var project = EditingProject.empty
        project.clips = [matched]

        let controller = BeatMatchController()
        controller.library = library
        controller.onEdit = { $0(&project) }
        controller.onLibraryFailure = { name, error in Issue.record("\(name): \(error)") }
        controller.open(assetID: matched.id, in: project)
        // Known already or not, the song is kept.
        controller.confirm()
        try await waitUntil("the song to be saved") { library.songs().count == 1 }

        var elsewhere = song
        elsewhere.id = UUID()
        elsewhere.alignmentOffset = CMTime(value: 4_800, timescale: 48_000)
        let session = BeatMatchSession(asset: elsewhere, url: try #require(song.url), library: library)
        defer { session.end() }
        try await waitUntil("the saved song to be found") { session.savedSong != nil }
        #expect(session.step == .chooseMode && !session.canConfirm)
        session.useSavedBeats()
        #expect(session.canConfirm)
        #expect(session.map.confirmedBeats.map(\.time) == [CMTime(value: 43_200, timescale: 48_000)])
        session.undo()
        #expect(session.map.isEmpty)
    }

    /// A song marked as having no beat can be confirmed, and shows none,
    /// rather than the beats detected in it.
    @Test func aSongWithNoBeatShowsNone() throws {
        var song = try SnapshotSupport.clickSong(named: "beat-match-none")
        song.hasAudio = true
        let session = BeatMatchSession(asset: song, url: try #require(song.url))
        defer { session.end() }
        #expect(!session.canConfirm)
        session.chooseNoBeat()
        #expect(session.canConfirm && session.step == .mark && session.map.hasNoBeat)

        let detected = [song.id: try BeatTrack(timescale: 1, times: [1, 2, 3], beatsPerMinute: 60)]
        var project = EditingProject.empty
        project.clips = [song]
        project.putOnMusicLayer([song.id])
        let layer = try #require(project.timeline(id: project.rootTimelineID)?.layers.last)
        #expect(project.beatMarkers(in: layer, tracks: detected).count == 3)
        song.beatMap = session.map
        project.clips = [song]
        #expect(project.beatMarkers(in: layer, tracks: detected).isEmpty)
        #expect(!project.layerHasBeats(layer, tracks: detected))
        #expect(!project.beatsStillComing(in: layer, tracks: [:]))
        // Parts left unanalyzed aren't that.
        song.beatMap.sections[0].isConfirmed = false
        #expect(!song.beatMap.hasNoBeat)
    }
}
