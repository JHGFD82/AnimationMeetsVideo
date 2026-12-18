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
}
