import CoreMedia
import CryptoKit
import Foundation

/// The songs the person has beat matched, one JAMS file each in a folder
/// of their own, so a song matched in one project needn't be in another,
/// and its beats can be read without the project. A song is known by what
/// its file holds (`digest`), whatever it is called. See
/// docs/beat-library.md.
struct BeatLibrary: Sendable {
    static let fileExtension = "jams"

    /// The library Beat Match saves to and looks in. Set as the app
    /// launches; nil in tests, which would otherwise write to the person's.
    @MainActor static var current: BeatLibrary?

    /// `~/Music/Animation Meets Video/Beats/`, beside the recordings.
    static var defaultFolder: URL {
        FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0]
            .appending(path: "Animation Meets Video/Beats", directoryHint: .isDirectory)
    }

    var folder = Self.defaultFolder

    struct Song: Sendable {
        var digest: String
        var title: String
        /// Where the song was when its beats were saved.
        var audio: URL
        var saved: Date
        /// In the file's own time.
        var map: BeatMap
        var url: URL
    }

    /// What a song's file holds, hashed: the same for a copy under another
    /// name, another for the song encoded again, whose beats may have moved.
    static func digest(of url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hasher = SHA256()
        while try autoreleasepool(invoking: {
            guard let data = try file.read(upToCount: 4 << 20), !data.isEmpty else { return false }
            hasher.update(data: data)
            return true
        }) { try Task.checkCancellation() }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Reading

    /// Every song in the library; a file that can't be read, or that is
    /// another program's, is left out.
    func songs() -> [Song] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return files.filter { $0.pathExtension.lowercased() == Self.fileExtension }
            .sorted { $0.path < $1.path }
            .compactMap { try? Self.read($0) }
    }

    func song(digest: String) -> Song? { songs().first { $0.digest == digest } }

    /// The song in a file the app wrote, its beats as strictly checked as a
    /// project's.
    static func read(_ url: URL) throws -> Song {
        func invalid(_ what: String) -> Error { ProjectStoreError.invalidFile(what) }
        let data = try Data(contentsOf: url)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let digest = ((object?["file_metadata"] as? [String: Any])?["identifiers"] as? [String: Any])?["sha256"] as? String,
              let own = (object?["sandbox"] as? [String: Any])?[JAMSFile.Sandbox.CodingKeys.animationMeetsVideo.rawValue] as? [String: Any]
        else { throw invalid("The file has no beats saved by AnimationMeetsVideo.") }
        if let problem = JSONFile.versionMismatch(in: own, expecting: JAMSFile.Own.currentVersion, noun: "saved song") { throw invalid(problem) }
        let entry = try JSONFile.decode(
            JAMSFile.Own.self, from: JSONSerialization.data(withJSONObject: own), shape: JAMSFile.Own.shape, failure: invalid
        )
        guard entry.beatMap.isInRange else { throw invalid("The song's beats are numbered out of range.") }
        let title = (object?["file_metadata"] as? [String: Any])?["title"] as? String
        return Song(
            digest: digest, title: title ?? url.deletingPathExtension().lastPathComponent,
            audio: URL(fileURLWithPath: (entry.path as NSString).expandingTildeInPath),
            saved: (try? Date(entry.saved, strategy: .iso8601)) ?? .distantPast, map: entry.beatMap.map, url: url
        )
    }

    // MARK: Writing

    /// Saves a song's beats, over those it had. `map` is in the file's own
    /// time (`BeatMap.shifted`).
    @discardableResult
    func save(_ map: BeatMap, title: String, audio: URL, digest: String, duration: Double, at date: Date = Date()) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = SafeFileName.make(title, fallback: "Song")
        // Short of the 255 bytes a file's name may take, in any script.
        let destination = song(digest: digest)?.url
            ?? folder.appending(path: "\(String(decoding: name.utf8.prefix(180), as: UTF8.self)) \(digest.prefix(8)).\(Self.fileExtension)")
        let file = JAMSFile(map, title: title, audio: audio, digest: digest, duration: duration, at: date)
        try JSONFile.encode(file).write(to: destination, options: .atomic)
        return destination
    }
}

extension JAMSFile {
    init(_ map: BeatMap, title: String, audio: URL, digest: String, duration: Double, at date: Date) {
        // Nothing in JAMS may come before the file's start.
        let beats = map.confirmedBeats.filter { $0.time >= .zero }
        let segments = map.sections.compactMap { section -> Observation? in
            let start = max(0, section.start.seconds), end = section.end.seconds
            return end > start ? Observation(time: start, duration: end - start, value: .text(section.kind.rawValue)) : nil
        }
        let tempos = map.sections.compactMap { section -> Observation? in
            guard section.kind == .consistent, section.isConfirmed, let first = section.beats.first, let last = section.beats.last else { return nil }
            let start = max(0, section.start.seconds), span = last.time.seconds - first.time.seconds
            guard span > 0, section.end.seconds > start else { return nil }
            return Observation(
                time: start, duration: section.end.seconds - start,
                value: .number(60 * Double(section.beats.count - 1) / span), confidence: .number(1)
            )
        }
        self.init(
            metadata: Metadata(title: title, duration: duration, identifiers: ["sha256": digest]),
            annotations: [
                // Empty for a song with no beat, which is an answer too.
                Annotation(namespace: "beat", duration: duration, data: beats.map {
                    Observation(time: $0.time.seconds, value: .number(Double($0.position)))
                }),
                Annotation(namespace: "segment_open", duration: duration, data: segments),
                Annotation(namespace: "tempo", duration: duration, data: tempos),
            ],
            sandbox: Sandbox(animationMeetsVideo: Own(
                path: (audio.path as NSString).abbreviatingWithTildeInPath, saved: date.formatted(.iso8601),
                noBeat: map.hasNoBeat, beatMap: ProjectFile.BeatMapEntry(map)
            ))
        )
    }
}
