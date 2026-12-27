import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Bringing files into a project's library, the same way whether they
/// were chosen with Import… or dragged in from the Finder: copied into
/// the package's `Media/` folder first when the project copies imports.
@MainActor
enum MediaImportFlow {
    /// What can be imported: movies, sound and still images, SVG drawings
    /// among them (which come in as shape layers, `vectorFiles`).
    /// PDF pages come in as stills; `.apng` and `.mka` are no types macOS
    /// knows unless some app installed declares them, and EPS is let
    /// through to be refused with what to save instead.
    static let contentTypes: [UTType] = [.movie, .audio, .image, .pdf]
        + ["apng", "mka", "eps"].compactMap { UTType(filenameExtension: $0) }

    /// The SVG files among `urls`. They don't go into the library: ImageIO
    /// can't read them, and they are drawn as outlines, so each becomes a
    /// shape layer drawing it (see docs/graphic-layers.md, "SVG").
    static func vectorFiles(_ urls: [URL]) -> [URL] {
        urls.filter { $0.isFileURL && SVGReader.isSVG($0) }
    }

    /// Reads each SVG file in `urls`, off the main actor, in order: the
    /// drawings read, and one message naming those that couldn't be, or
    /// nil when all were.
    static func readVectors(_ urls: [URL]) async -> (arts: [VectorArt], message: String?) {
        let results = await Task.detached(priority: .userInitiated) {
            urls.map { url in Result { try SVGReader.read(url) } }
        }.value
        var arts: [VectorArt] = [], failures: [String] = []
        for (url, result) in zip(urls, results) {
            switch result {
            case .success(let art): arts.append(art)
            case .failure(let error): failures.append("\(url.lastPathComponent): \(ErrorAdvice.sentence(for: error))")
            }
        }
        return (arts, failureMessage(failures))
    }

    /// The files among `urls` that can be imported.
    static func importable(_ urls: [URL]) -> [URL] {
        urls.filter { url in
            guard url.isFileURL, let type = UTType(filenameExtension: url.pathExtension) else { return false }
            return contentTypes.contains { type.conforms(to: $0) }
        }
    }

    /// Which of `urls` to copy into the package: none when this import
    /// references them in place, otherwise all, after asking about any
    /// that would use real disk space. Nil to cancel the import.
    static func filesToCopy(_ urls: [URL], copy: Bool, packageURL: URL?) -> Set<URL>? {
        guard copy, let packageURL else { return [] }
        let clones = urls.filter { ProjectStore.copyIsClone(of: $0, into: packageURL) }
        let heavy = urls.filter { !clones.contains($0) }
        guard !heavy.isEmpty else { return Set(urls) }
        let total = heavy.reduce(Int64(0)) { $0 + ProjectStore.fileSize(of: $1) }
        switch MediaCopyPrompt.ask(fileCount: heavy.count, byteCount: total) {
        case .copy: return Set(urls)
        case .referenceInPlace: return Set(clones)
        case nil: return nil
        }
    }

    /// Imports `urls` into the library, adding each to `project` as it is
    /// read, and returns those added, in order. A file that can't be read
    /// is skipped, and once all are tried those skipped are reported to
    /// `onError` together (`failureMessage`), so one alert names them all
    /// rather than each replacing the last. Each file is listed in
    /// `imports` until it is in, so the Assets tab can show it coming.
    ///
    /// A file imported before (and since removed, or never saved) comes
    /// back under its old ID, so its analysis is reused, and its earlier
    /// copy in `Media/` is used instead of copying again.
    ///
    /// MP3 isn't taken (`MediaImporter.refuseMP3`): `convertingMP3` is asked
    /// once about all the MP3s among `urls`, and when it agrees each is
    /// converted to AIFF (`convertMP3s`) and that imported in its place. A
    /// movie whose sound is MP3 is refused, as a file that can't be read.
    static func importFiles(
        _ urls: [URL], copying: Set<URL>, packageURL: URL?, project: Binding<EditingProject>,
        imports: MediaImports? = nil, convertingMP3: @MainActor ([URL]) -> Bool = MP3ImportPrompt.ask,
        onError: (String) -> Void
    ) async -> [MediaClip] {
        var failures: [String] = []
        // SVG files are made into shape layers by the caller, not imported.
        let media = urls.filter { !SVGReader.isSVG($0) }
        let (urls, copying) = await convertMP3s(
            in: media, copying: copying, packageURL: packageURL, asking: convertingMP3, failures: &failures
        )
        var claimedIDs = Set(project.wrappedValue.clips.map(\.id))
        var usedPaths = Set(project.wrappedValue.clips.compactMap { $0.url?.standardizedFileURL.resolvingSymlinksInPath().path })
        var imported: [MediaClip] = []
        let importIDs = imports?.begin(urls) ?? []
        var package = packageURL
        for (position, url) in urls.enumerated() {
            let importID = importIDs.isEmpty ? nil : importIDs[position]
            defer { if let importID { imports?.end(importID) } }
            // Where the package is now: one moved before the move was
            // noticed had the copy made at the old place, and the clip
            // then named a file outside the package (code-review-notes.md,
            // F123). Following it relocates the project's media too.
            let now = ProjectSession.packageNow(package)
            if now != package {
                package = now
                usedPaths = Set(project.wrappedValue.clips.compactMap { $0.url?.standardizedFileURL.resolvingSymlinksInPath().path })
            }
            let packageURL = package
            var madeCopy: URL?
            do {
                var source = url
                if copying.contains(url), let packageURL {
                    if let existing = ProjectStore.existingCopy(of: url, in: packageURL, excluding: usedPaths) {
                        source = existing
                    } else {
                        let copy = try await PackageCoordinator.shared.run(on: [packageURL]) {
                            try ProjectStore.copyIntoPackage(url, packageURL: packageURL)
                        }
                        // A file already in the package is used where it is,
                        // and is the person's: only a copy this import made
                        // is removed if it fails. Taking it for a copy
                        // deleted the file itself on any import error.
                        if copy.standardizedFileURL != url.standardizedFileURL { madeCopy = copy }
                        source = copy
                    }
                }
                var progress: @Sendable (Double) -> Void = { _ in }
                if let importID, let imports { progress = imports.reporter(for: importID) }
                var clip = try await MediaImporter.importClip(at: source, packageURL: packageURL, progress: progress)
                // A copy may be numbered to avoid a name already in Media/.
                clip.name = url.deletingPathExtension().lastPathComponent
                if let packageURL, let earlier = ProjectStore.reusableAssetID(for: source, in: packageURL, excluding: claimedIDs) {
                    clip.id = earlier
                }
                claimedIDs.insert(clip.id)
                usedPaths.insert(source.standardizedFileURL.resolvingSymlinksInPath().path)
                project.wrappedValue.addMedia(clip)
                imported.append(clip)
            } catch {
                if let madeCopy { try? FileManager.default.removeItem(at: madeCopy) }
                failures.append("\(url.lastPathComponent): \(ErrorAdvice.sentence(for: error))")
            }
        }
        if let message = failureMessage(failures) { onError(message) }
        return imported
    }

    /// `urls` with each MP3 among them (`MediaImporter.refuseMP3`) replaced
    /// by an AIFF of it, when `asking` agrees to convert them, or left out;
    /// and `copying` with each AIFF made in the package. One copied into the
    /// project is converted straight into its `Media/` folder, otherwise
    /// beside the MP3. A movie whose sound is MP3, and an MP3 that couldn't
    /// be converted, are left out and added to `failures`.
    private static func convertMP3s(
        in urls: [URL], copying: Set<URL>, packageURL: URL?, asking: @MainActor ([URL]) -> Bool, failures: inout [String]
    ) async -> (urls: [URL], copying: Set<URL>) {
        var refused: [URL: MediaImportError] = [:]
        for url in urls {
            do {
                try await MediaImporter.refuseMP3(at: url)
            } catch let error as MediaImportError {
                refused[url] = error
            } catch {}
        }
        guard !refused.isEmpty else { return (urls, copying) }
        let mp3s = urls.filter { refused[$0] == .mp3(movie: false) }
        var copying = copying
        var converted: [URL: URL] = [:]
        if !mp3s.isEmpty, asking(mp3s) {
            for mp3 in mp3s {
                do {
                    if copying.contains(mp3), let package = ProjectSession.packageNow(packageURL) {
                        let media = package.appending(path: ProjectStore.mediaFolderName, directoryHint: .isDirectory)
                        let aiff = try await PackageCoordinator.shared.run(on: [package]) {
                            try await MP3Conversion.aiff(from: mp3, into: media)
                        }
                        copying.insert(aiff)
                        converted[mp3] = aiff
                    } else {
                        converted[mp3] = try await MP3Conversion.aiff(from: mp3, into: mp3.deletingLastPathComponent())
                    }
                } catch {
                    failures.append("\(mp3.lastPathComponent): it couldn't be converted to AIFF. \(ErrorAdvice.sentence(for: error))")
                }
            }
        }
        for url in urls where refused[url] == .mp3(movie: true) {
            failures.append("\(url.lastPathComponent): \(ErrorAdvice.sentence(for: MediaImportError.mp3(movie: true)))")
        }
        return (urls.compactMap { refused[$0] == nil ? $0 : converted[$0] }, copying)
    }

    /// The files that couldn't be imported, each "name: why", as one
    /// message; nil for none.
    static func failureMessage(_ failures: [String]) -> String? {
        switch failures.count {
        case 0: nil
        case 1: failures[0]
        default: "\(failures.count) files couldn't be imported.\n\n" + failures.joined(separator: "\n")
        }
    }

    /// Imports files dragged in from the Finder, copying them when the
    /// project copies imports (after asking, as Import… does, about any
    /// that would use real disk space). Nil when nothing could be imported
    /// or the copy was cancelled.
    static func importDropped(
        _ urls: [URL], packageURL: URL?, project: Binding<EditingProject>,
        imports: MediaImports? = nil, onError: (String) -> Void
    ) async -> [MediaClip]? {
        let files = importable(urls).filter { !SVGReader.isSVG($0) }
        guard !files.isEmpty,
              let copying = filesToCopy(files, copy: project.wrappedValue.copiesMediaOnImport, packageURL: packageURL)
        else { return nil }
        let imported = await importFiles(
            files, copying: copying, packageURL: packageURL, project: project, imports: imports, onError: onError
        )
        return imported.isEmpty ? nil : imported
    }
}
