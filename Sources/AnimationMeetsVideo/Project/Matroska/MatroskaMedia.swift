import Foundation
import Synchronization

/// The reference movies of a project's Matroska files (see
/// docs/matroska.md): made when a file is imported, the project is opened
/// or saved, and kept in the package's `Cache/References/`, since a movie
/// is only an index that can always be made again. A project not yet saved
/// keeps them in a temporary folder until it is.
///
/// Each file's movie is noted here once made, so that everything that
/// opens the file opens its movie instead (`MediaFile`).
///
/// An MP4 or QuickTime file that misstates its keyframes is opened through
/// a movie too (`OpenKeyframeMovie`), made and kept the same way, and an
/// animated picture through one that holds its frames (`AnimatedPicture`).
enum MatroskaMedia {
    static let folderName = "References"

    /// Where `packageURL`'s reference movies go; for nil, a project not yet
    /// saved, a temporary folder.
    static func folder(in packageURL: URL?) -> URL {
        guard let packageURL else { return unsavedFolder }
        return packageURL
            .appending(path: ProjectStore.cacheFolderName, directoryHint: .isDirectory)
            .appending(path: folderName, directoryHint: .isDirectory)
    }

    static var unsavedFolder: URL {
        FileManager.default.temporaryDirectory
            .appending(path: "com.jhgfd.animationmeetsvideo/\(folderName)", directoryHint: .isDirectory)
    }

    /// The movie made for each file that needs one, by the file's path.
    private static let movies = Mutex<[String: URL]>([:])

    /// Whether the file is Matroska (or WebM), by its first bytes rather
    /// than its name.
    static func isMatroska(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 4)) == Data([0x1A, 0x45, 0xDF, 0xA3])
    }

    /// Whether the file is opened through a movie made for it: Matroska, or
    /// an animated picture, or an MP4 or QuickTime file that misstates its
    /// keyframes. Asked only of files used as footage, since a project may
    /// hold an animated picture as a still. Looked into
    /// once for each state of the file.
    static func needsMovie(_ url: URL) -> Bool {
        if isMatroska(url) || AnimatedPicture.isAnimated(url) { return true }
        guard let state = FileStamp.cacheDigest(for: url) else { return false }
        if let known = misstated.withLock({ $0[state] }) { return known }
        let needed = !MediaImporter.isImage(url) && OpenKeyframeMovie.isNeeded(for: url)
        misstated.withLock { $0[state] = needed }
        return needed
    }

    /// What `needsMovie` found of files that aren't Matroska, by the digest
    /// of their path, size and date.
    private static let misstated = Mutex<[String: Bool]>([:])

    /// The reference movie made for the file at `url`, or nil when
    /// none was. A file that changed since its movie was made gets a new
    /// one, in the same folder, since the old one points at bytes that
    /// have moved. When that can't be made, or the file is gone, there is
    /// none: a movie of other bytes plays wrong pictures or none, and opens
    /// as if the file were there (F34, F75). It is tried again when next
    /// asked for.
    static func referenceMovie(for url: URL) -> URL? {
        guard let movie = movies.withLock({ $0[key(url)] }) else { return nil }
        guard let name = movieName(for: url) else { return nil }
        if movie.lastPathComponent == name, FileManager.default.fileExists(atPath: movie.path) { return movie }
        // Replaced by one that is read as it is.
        guard needsMovie(url) else {
            movies.withLock { $0[key(url)] = nil }
            return nil
        }
        return try? prepare(url, in: movie.deletingLastPathComponent())
    }

    /// Makes the movie of a file that came back after the project was
    /// opened without it, when it needs one: opening makes none for a file
    /// that isn't there (F76). Returns whether the file can be read through
    /// it; a Matroska file or an animated picture
    /// can't without one.
    static func prepareReturned(_ url: URL, packageURL: URL?) -> Bool {
        guard needsMovie(url), referenceMovie(for: url) == nil else { return true }
        return (try? prepare(url, in: folder(in: packageURL))) != nil || !(isMatroska(url) || AnimatedPicture.isAnimated(url))
    }

    /// Makes the reference movie for the file at `url` in `folder`
    /// unless it is there already, notes it as the file's, and returns it.
    /// `progress` is told how far the making has got, 0...1.
    @discardableResult
    static func prepare(_ url: URL, in folder: URL, progress: @escaping (Double) -> Void = { _ in }) throws -> URL {
        guard let name = movieName(for: url) else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSURLErrorKey: url])
        }
        let movie = folder.appending(path: name)
        if !FileManager.default.fileExists(atPath: movie.path) {
            if folder.standardizedFileURL == unsavedFolder.standardizedFileURL {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            } else {
                // `<package>/Cache/References` (`folder(in:)`): a package
                // moved meanwhile isn't made again where it was (F123).
                let package = folder.deletingLastPathComponent().deletingLastPathComponent()
                try ProjectStore.makeFolder(folder, inPackage: package)
            }
            // Written beside it and moved into place, so a movie half made
            // is never used.
            let partial = folder.appending(path: "\(UUID().uuidString).partial.mov")
            defer { try? FileManager.default.removeItem(at: partial) }
            if isMatroska(url) {
                // Reading the file is most of the time for a file not yet in
                // memory; writing the movie the rest.
                let index = try MatroskaIndex.read(url) { progress($0 * readShare) }
                try MatroskaReferenceMovie.write(index: index, source: url, to: partial) {
                    progress(readShare + $0 * (1 - readShare))
                }
            } else if AnimatedPicture.isAnimated(url) {
                try AnimatedPicture.write(url, to: partial, progress: progress)
            } else {
                try OpenKeyframeMovie.write(for: url, to: partial)
            }
            do {
                try FileManager.default.moveItem(at: partial, to: movie)
            } catch where FileManager.default.fileExists(atPath: movie.path) {
                // Made at the same time by another import of the same file.
            }
        }
        movies.withLock { $0[key(url)] = movie }
        return movie
    }

    /// How much of `prepare`'s progress is reading the file (3.4 s of 4.6 s
    /// for a 16.6 GB, 82-minute film).
    private static let readShare = 0.75

    /// Bumped when what a movie says about its file changes, so movies
    /// made before are made again (and the old ones removed with the
    /// package's unused movies). 2: an open GOP's keyframes are partial
    /// sync samples (F162). 3: they are described in a sample group instead
    /// (F214). 4: an animated picture's last frame is there twice.
    static let movieVersion = 4

    /// The movie's file name: a hash of the file's path, size and
    /// modification date, so a moved or changed file gets a new movie, and
    /// `movieVersion`.
    static func movieName(for url: URL) -> String? {
        FileStamp.cacheDigest(for: url).map { "\($0)-\(movieVersion).mov" }
    }

    /// Deletes the package's reference movies other than those named in
    /// `keeping`, left by files since moved, changed or removed.
    static func removeUnused(in packageURL: URL, keeping: Set<String>) {
        let folder = folder(in: packageURL)
        // Never through a link out of the package: a project arriving with
        // its cache folder linked to Documents had Documents emptied.
        guard ProjectStore.isInside(folder, package: packageURL),
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path)
        else { return }
        for name in names where !keeping.contains(name) && !name.hasSuffix(".partial.mov") {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }

    private static func key(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }
}
