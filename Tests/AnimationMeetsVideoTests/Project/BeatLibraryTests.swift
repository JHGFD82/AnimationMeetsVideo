import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The library of beat matched songs, one JAMS file each, and collecting
/// them from projects (docs/beat-library.md).
@Suite struct BeatLibraryTests {
    private static func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-beat-library-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static func time(_ value: Int64) -> CMTime { CMTime(value: value, timescale: 48_000) }

    /// Beats on odd samples, one snapped from where it was put and one kept
    /// off its onset.
    private static let map = BeatMap(sections: [
        BeatSection(kind: .none, start: .zero, end: time(48_001)),
        BeatSection(
            kind: .consistent, start: time(48_001), end: time(480_000), beatsPerMeasure: 3, isMeasureSet: true,
            steadiness: .intent, isConfirmed: true, beats: [
                MappedBeat(time: time(48_001), position: 1, isPinned: true, heardTime: time(48_100)),
                MappedBeat(time: time(72_003), position: 2),
                MappedBeat(time: time(96_007), position: 3, isPinned: true, snapsToOnset: false),
            ]
        ),
    ], usesSections: true)

    @Test func aSongComesBackAsItWasSaved() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = BeatLibrary(folder: folder.appending(path: "Beats"))
        let saved = Date(timeIntervalSince1970: 1_797_000_000)
        let url = try library.save(Self.map, title: "Lead / to: …", audio: URL(fileURLWithPath: "/Music/a.wav"), digest: "abcdef0123", duration: 10, at: saved)
        #expect(url.deletingLastPathComponent().lastPathComponent == "Beats")
        let song = try #require(library.song(digest: "abcdef0123"))
        #expect(song.map == Self.map)
        #expect(song.title == "Lead / to: …" && song.audio.path == "/Music/a.wav" && song.saved == saved)
        #expect(library.song(digest: "other") == nil)

        // Saved again under another name, it is the same song still.
        try library.save(.noBeat(duration: Self.time(480_000)), title: "Renamed", audio: URL(fileURLWithPath: "/Music/b.wav"), digest: "abcdef0123", duration: 10)
        #expect(library.songs().count == 1)
        #expect(library.song(digest: "abcdef0123")?.map.hasNoBeat == true)
    }

    /// What other software reads: every observation has the four fields the
    /// specification requires, null confidence included.
    @Test func theFileIsJAMS() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try BeatLibrary(folder: folder).save(Self.map, title: "Song", audio: folder, digest: "d1", duration: 10)
        // Kept for a check by the jams package (docs/beat-library.md).
        if let keep = ProcessInfo.processInfo.environment["JAMS_OUT"] {
            try? FileManager.default.removeItem(atPath: keep)
            try FileManager.default.copyItem(atPath: url.path, toPath: keep)
        }
        let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let annotations = try #require(object["annotations"] as? [[String: Any]])
        #expect(annotations.map { $0["namespace"] as? String } == ["beat", "segment_open", "tempo"])
        let data = try annotations.map { try #require($0["data"] as? [[String: Any]]) }
        for observation in data.joined() { #expect(Set(observation.keys) == ["time", "duration", "value", "confidence"]) }
        #expect(data[0].map { $0["value"] as? Double } == [1, 2, 3])
        #expect(data[0].first?["confidence"] is NSNull)
        #expect(data[1].map { $0["value"] as? String } == ["none", "consistent"])
        let tempo = try #require(data[2].first?["value"] as? Double)
        #expect(abs(tempo - 60 * 2 / (48_006.0 / 48_000)) < 1e-9)
    }

    /// Beats a project wouldn't open with aren't taken from the library.
    @Test func aFileOutOfShapeIsLeftOut() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = BeatLibrary(folder: folder)
        let url = try library.save(Self.map, title: "Song", audio: folder, digest: "d1", duration: 10)
        let text = try String(contentsOf: url, encoding: .utf8)
        for (from, to) in [("\"position\" : 3", "\"position\" : 9223372036854775807"), ("\"steadiness\" : \"intent\"", "\"steadiness\" : \"loose\"")] {
            #expect(text.contains(from))
            try text.replacingOccurrences(of: from, with: to).write(to: url, atomically: true, encoding: .utf8)
            #expect(library.songs().isEmpty, "\(to)")
        }
        try Data(#"{"file_metadata":{},"annotations":[]}"#.utf8).write(to: url)
        #expect(library.songs().isEmpty)
    }

    // MARK: Collecting

    private static func package(_ name: String, in folder: URL, format: Int = ProjectFile.currentVersion, savedAt: Double, assets: [[String: Any]]) throws {
        let package = folder.appending(path: "\(name).amv", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: package.appending(path: "Media"), withIntermediateDirectories: true)
        let file = package.appending(path: ProjectStore.projectFileName)
        try JSONSerialization.data(withJSONObject: ["formatVersion": format, "assets": assets]).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: savedAt)], ofItemAtPath: file.path)
    }

    private static func asset(_ name: String, _ audio: URL, _ map: BeatMap, offset: String? = nil, size: Int? = nil) throws -> [String: Any] {
        var asset: [String: Any] = [
            "name": name, "path": audio.path,
            "beatMap": try JSONSerialization.jsonObject(with: JSONEncoder().encode(ProjectFile.BeatMapEntry(map))),
        ]
        asset["alignmentOffset"] = offset
        if let size { asset["fileStamp"] = ["byteCount": size] }
        return asset
    }

    @Test func songsAreCollectedFromProjects() async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        func song(_ name: String) throws -> URL {
            let url = folder.appending(path: "\(name).wav")
            try Data(name.utf8).write(to: url)
            return url
        }
        let one = try song("one"), two = try song("two"), three = try song("three"), known = try song("known")
        var older = Self.map
        older.sections[1].beats.removeLast()
        var unfilled = Self.map
        unfilled.sections[1].isConfirmed = false
        let projects = folder.appending(path: "Projects")
        // Of a format the app no longer opens, and saved first.
        try Self.package("Old", in: projects, format: 1, savedAt: 1000, assets: [
            Self.asset("One", one, older), Self.asset("Two", two, Self.map, offset: "4800/48000s"),
        ])
        try Self.package("New", in: projects.appending(path: "Deeper"), savedAt: 2000, assets: [
            Self.asset("One again", one, Self.map), Self.asset("Known", known, older),
            Self.asset("Unfilled", three, unfilled),
            Self.asset("Gone", folder.appending(path: "gone.wav"), Self.map),
            Self.asset("Swapped", three, Self.map, size: 999),
        ])
        let library = BeatLibrary(folder: folder.appending(path: "Beats"))
        try library.save(Self.map, title: "Known", audio: known, digest: BeatLibrary.digest(of: known), duration: 10)
        let before = try Data(contentsOf: projects.appending(path: "Old.amv/project.json"))

        var report = await BeatCollection.collect(from: [projects], into: library)
        // One of each, and those the library had too: they are added to a
        // project all the same.
        #expect(report.songs.map(\.name) == ["One again", "Known", "Two"])
        #expect(report.songs.allSatisfy { $0.map.confirmedBeats.count == 3 })
        report.songs = []
        #expect(report == BeatCollection.Report(            projects: 2, added: ["One again", "Two"], alreadyThere: ["One", "Known"], missing: ["Gone"], changed: ["Swapped"]
        ))
        #expect(library.songs().count == 3)
        // The project saved last is the one believed, and the library's own
        // song is left as it was.
        #expect(try library.song(digest: BeatLibrary.digest(of: one))?.map == Self.map)
        #expect(try library.song(digest: BeatLibrary.digest(of: known))?.map == Self.map)
        // In the file's own time: an offset's beats are later in the file.
        let moved = try #require(try library.song(digest: BeatLibrary.digest(of: two))?.map)
        #expect(moved.sections[1].beats.map(\.time) == [52_801, 76_803, 100_807].map(Self.time))
        #expect(try Data(contentsOf: projects.appending(path: "Old.amv/project.json")) == before)
        // Asked again, there is nothing new.
        #expect(await BeatCollection.collect(from: [projects], into: library).added.isEmpty)
    }

    /// The menu's command, from a project on disk to beats on the timeline:
    /// the song is linked where it is, on a Music layer, its beats chosen
    /// to show, and adding it again changes nothing.
    @MainActor @Test func songsAreAddedToTheOpenProject() async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let audio = folder.appending(path: "clicks.wav")
        try BeatSignals.writeBursts(at: [1, 2, 3], seconds: 10, aac: false, to: audio)
        let other = folder.appending(path: "other.wav")
        try BeatSignals.writeBursts(at: [1, 2], seconds: 5, aac: false, to: other)
        try Self.package("Old", in: folder, savedAt: 1000, assets: [
            Self.asset("Clicks", audio, Self.map), Self.asset("Other", other, Self.map),
        ])
        let name = "amv-add-songs-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let library = BeatLibrary(folder: folder.appending(path: "Beats"))
        let session = ProjectSession()

        let first = await AddSongsPanel.add(from: [folder], library: library, to: session, defaults: defaults)
        #expect(first.added == ["Clicks", "Other"] && first.report.problems.isEmpty)
        let main = try #require(session.project.timeline(id: session.project.rootTimelineID))
        let layer = try #require(main.layers.first { $0.kind == .music })
        #expect(layer.clips.count == 2 && main.layers.filter { $0.kind == .music }.count == 1)
        #expect(layer.clips[1].startOffset == layer.clips[0].endOffset)
        #expect(session.project.clips.map(\.url?.path) == [audio.path, other.path])
        // Nothing detected: these lines are the confirmed beats.
        #expect(session.project.beatMarkers(in: layer, tracks: [:]).count == 6)
        let stored = try #require(defaults.string(forKey: Preferences.beatMarkerLayers))
        #expect(BeatMarkerChoices(rawValue: stored)?.layer(for: main.id) == layer.id)

        let before = session.project
        let again = await AddSongsPanel.add(from: [folder], library: library, to: session, defaults: defaults)
        #expect(again.added.isEmpty && again.present == ["Clicks", "Other"] && session.project == before)
    }

    /// Songs the project has already keep what the person did to them.
    @Test func aSongAlreadyInTheProjectIsUsedAsItIs() throws {
        func song(_ name: String) -> MediaClip {
            MediaClip(
                name: name, kind: .audio, url: URL(fileURLWithPath: "/Music/\(name).wav"), duration: Self.time(480_000),
                frameRate: 0, colorSpace: .rec709, codecName: "Test", hasAudio: true
            )
        }
        var matched = song("matched"), unplaced = song("unplaced")
        matched.beatMap = .noBeat(duration: matched.duration)
        unplaced.alignmentOffset = Self.time(1_000)
        var project = EditingProject.empty
        project.clips = [matched, unplaced]
        project.putOnMusicLayer([matched.id])

        let result = project.addBeatMatchedSongs([(song("matched"), Self.map), (song("unplaced"), Self.map), (song("new"), Self.map)])
        #expect(result.added == ["unplaced", "new"])
        #expect(project.clips.count == 3)
        #expect(project.clips[0].beatMap.hasNoBeat)
        // Beats are in the original's time, a moment earlier than the file's.
        #expect(project.clips[1].beatMap.confirmedBeats.first?.time == Self.time(47_001))
        let main = try #require(project.timeline(id: project.rootTimelineID))
        let music = main.layers.filter { $0.kind == .music }
        #expect(music.count == 1 && result.layerID == music[0].id)
        #expect(music[0].clips.map(\.startOffset) == [0, 480_000, 960_000].map(Self.time))
    }
}
