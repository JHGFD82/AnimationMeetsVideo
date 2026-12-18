import AVFoundation
import Foundation

/// Finds the songs beat matched in projects, for adding to another, and
/// keeps their beats in the library. Only the beats
/// are read from each project's file, not the project, so one of an older
/// format, which the app no longer opens, gives its songs too; nothing in
/// a project is changed. See docs/beat-library.md.
enum BeatCollection {
    struct Report: Equatable {
        var projects = 0
        /// Every song found whose file is there, once each, with the
        /// library's beats where it had some.
        var songs: [MatchedSong] = []
        var added: [String] = []
        /// Songs the library had already, left as they are there.
        var alreadyThere: Set<String> = []
        /// Songs whose file isn't where the project has it.
        var missing: Set<String> = []
        /// Songs whose file isn't the one the beats were matched to.
        var changed: Set<String> = []
        /// Projects, songs and files that couldn't be read or saved.
        var problems: [String] = []
    }

    struct MatchedSong: Equatable {
        var name: String
        var audio: URL
        /// The file's size when the project last had it.
        var byteCount: Int64?
        /// In the file's own time.
        var map: BeatMap
    }

    /// Collects from every project in `places`, packages or folders holding
    /// them. The project saved last is read first, so its beats are the
    /// ones taken for a song matched in several.
    static func collect(from places: [URL], into library: BeatLibrary) async -> Report {
        var report = Report()
        let kept = library.songs()
        var known = Set(kept.map(\.digest)), found: Set<String> = []
        let projects = packages(in: places).sorted { savedAt($0) > savedAt($1) }
        report.projects = projects.count
        for project in projects {
            let songs: [MatchedSong]
            do {
                let read = try Self.songs(in: project)
                songs = read.songs
                report.problems += read.unreadable.map { "\($0), in \(project.lastPathComponent)" }
            } catch {
                report.problems.append(project.lastPathComponent)
                continue
            }
            for song in songs {
                guard let stamp = FileStamp(url: song.audio) else {
                    report.missing.insert(song.name)
                    continue
                }
                if let size = song.byteCount, size != stamp.byteCount {
                    report.changed.insert(song.name)
                    continue
                }
                do {
                    let digest = try BeatLibrary.digest(of: song.audio)
                    if found.insert(digest).inserted {
                        var song = song
                        if let saved = kept.first(where: { $0.digest == digest }) { song.map = saved.map }
                        report.songs.append(song)
                    }
                    guard known.insert(digest).inserted else {
                        if !report.added.contains(song.name) { report.alreadyThere.insert(song.name) }
                        continue
                    }
                    let length = try? await MediaFile.asset(at: song.audio).load(.duration).seconds
                    let duration = length.flatMap { $0.isFinite ? $0 : nil } ?? song.map.sections.map(\.end.seconds).max() ?? 0
                    do {
                        try library.save(song.map, title: song.name, audio: song.audio, digest: digest, duration: duration, at: savedAt(project))
                        report.added.append(song.name)
                    } catch {
                        known.remove(digest)
                        throw error
                    }
                } catch {
                    report.problems.append("\(song.name), in \(project.lastPathComponent)")
                }
            }
        }
        // Found by way of one project, if not of another.
        let settled = report.alreadyThere.union(report.added)
        report.missing.subtract(settled)
        report.changed.subtract(settled)
        return report
    }

    /// Each song's file as media for a project, linked where it is, not
    /// copied, and the names of those that couldn't be read. A song the
    /// project had before comes back under its old ID, as importing does,
    /// but none of `taken`.
    static func media(
        for songs: [MatchedSong], packageURL: URL?, taken: Set<UUID>
    ) async -> (songs: [(clip: MediaClip, map: BeatMap)], unreadable: [String]) {
        var taken = taken, media: [(clip: MediaClip, map: BeatMap)] = [], unreadable: [String] = []
        for song in songs {
            do {
                try await MediaImporter.refuseMP3(at: song.audio)
                var clip = try await MediaImporter.importClip(at: song.audio, packageURL: packageURL)
                clip.name = song.name
                if let packageURL, let earlier = ProjectStore.reusableAssetID(for: song.audio, in: packageURL, excluding: taken) {
                    clip.id = earlier
                }
                taken.insert(clip.id)
                media.append((clip, song.map))
            } catch {
                unreadable.append("\(song.name) (\(ErrorAdvice.sentence(for: error)))")
            }
        }
        return (media, unreadable)
    }

    /// The songs with confirmed beats, or said to have none, in a project.
    static func songs(in package: URL) throws -> (songs: [MatchedSong], unreadable: [String]) {
        let data = try Data(contentsOf: package.appending(path: ProjectStore.projectFileName))
        guard let project = try JSONSerialization.jsonObject(with: data) as? [String: Any], let assets = project["assets"] as? [[String: Any]] else {
            throw ProjectStoreError.invalidFile("The project has no list of media.")
        }
        var songs: [MatchedSong] = [], unreadable: [String] = []
        for asset in assets {
            guard let saved = asset["beatMap"] as? [String: Any], let path = asset["path"] as? String else { continue }
            let audio = path.hasPrefix("/") ? URL(fileURLWithPath: path) : package.appending(path: path)
            var name = asset["name"] as? String ?? ""
            if name.isEmpty { name = audio.deletingPathExtension().lastPathComponent }
            do {
                let entry = try JSONFile.decode(
                    ProjectFile.BeatMapEntry.self, from: JSONSerialization.data(withJSONObject: saved), shape: ProjectFile.ShapeKit.beatMap,
                    failure: ProjectStoreError.invalidFile
                )
                guard entry.isInRange else { throw ProjectStoreError.invalidFile("The beats are numbered out of range.") }
                var map = entry.map
                guard map.isSettled else { continue }
                if let offset = asset["alignmentOffset"] as? String {
                    let time = try JSONDecoder().decode(ProjectFile.TimeEntry.self, from: JSONEncoder().encode(offset))
                    map = map.shifted(by: time.time)
                }
                let size = (asset["fileStamp"] as? [String: Any])?["byteCount"] as? NSNumber
                songs.append(MatchedSong(name: name, audio: audio, byteCount: size?.int64Value, map: map))
            } catch {
                unreadable.append(name)
            }
        }
        return (songs, unreadable)
    }

    /// The projects among `places` and in the folders among them, not
    /// looking inside a project for others.
    static func packages(in places: [URL]) -> [URL] {
        func isProject(_ url: URL) -> Bool {
            url.pathExtension.lowercased() == ProjectStore.packageExtension
                && FileManager.default.fileExists(atPath: url.appending(path: ProjectStore.projectFileName).path)
        }
        var found: [String: URL] = [:]
        for place in places {
            if isProject(place) {
                found[place.standardizedFileURL.path] = place
                continue
            }
            guard let files = FileManager.default.enumerator(at: place, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else { continue }
            for case let url as URL in files where isProject(url) {
                found[url.standardizedFileURL.path] = url
                files.skipDescendants()
            }
        }
        return Array(found.values)
    }

    private static func savedAt(_ package: URL) -> Date {
        FileStamp(url: package.appending(path: ProjectStore.projectFileName))?.modified.map(Date.init(timeIntervalSince1970:)) ?? .distantPast
    }
}
