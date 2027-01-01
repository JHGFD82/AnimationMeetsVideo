import AVFoundation
import CoreImage
import Foundation

enum FreezeFrameError: LocalizedError, Equatable {
    /// The asset has no file, or none with pictures.
    case noFootage
    case unreadableFrame
    /// What the timeline shows can't be drawn.
    case undrawable
    case unwritable

    var errorDescription: String? {
        switch self {
        case .noFootage: "The clip's footage can't be found."
        case .unreadableFrame: "The frame at the playhead can't be read from the clip's footage."
        case .undrawable: "What the timeline shows at the playhead can't be drawn."
        case .unwritable: "The freeze frame's picture can't be written."
        }
    }
}

/// Makes the still a freeze frame plays (docs/timeline.md, "Freeze
/// frames"): the frame of a video asset, or what a timeline shows, written
/// to a PNG, kept with the project, and imported. `EditingProject.addFreezeFrame` puts it
/// among the assets.
enum FreezeFrameCapture {
    /// Where a freeze frame is kept for a project not saved yet, as
    /// recordings are (`AudioRecorder.recordingsFolder`).
    static var unsavedFolder: URL {
        FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
            .appending(path: "Animation Meets Video/Freeze Frames", directoryHint: .isDirectory)
    }

    /// The frame of `media` at `sourceTime` (original time), as a still
    /// kept in the project's `Media/` folder, or for a project not saved
    /// yet (nil) in `unsaved`, and read as an asset to add.
    static func capture(
        _ media: MediaClip, at sourceTime: CMTime, packageURL: URL?, unsaved: URL = unsavedFolder
    ) async throws -> MediaClip {
        try await keepStill(named: fileName(for: media, at: sourceTime), packageURL: packageURL, unsaved: unsaved) { url in
            try await write(media, at: sourceTime, to: url)
        }
    }

    /// The picture `write` makes, kept with the project under `name` and
    /// read as an asset to add.
    private static func keepStill(
        named name: String, packageURL: URL?, unsaved: URL, write: (URL) async throws -> Void
    ) async throws -> MediaClip {
        let scratch = FileManager.default.temporaryDirectory
            .appending(path: "FreezeFrame-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let named = scratch.appending(path: name)
        try await write(named)
        let kept = try await keep(named, packageURL: packageURL, unsaved: unsaved)
        var still = try MediaImporter.importStill(at: kept)
        still.name = kept.deletingPathExtension().lastPathComponent
        return still
    }

    /// What `source` shows in `project`, as `capture(_:at:)` keeps a
    /// video's frame. `copies` are the viewer's ProRes copies.
    static func capture(
        _ source: FreezeFrameSource, in project: EditingProject, copies: ViewerCopyIndex? = nil, packageURL: URL?, unsaved: URL = unsavedFolder
    ) async throws -> MediaClip {
        switch source {
        case .footage(let target):
            guard let media = project.mediaClip(id: target.assetID) else { throw FreezeFrameError.noFootage }
            return try await capture(media, at: target.shownTime, packageURL: packageURL, unsaved: unsaved)
        case .timeline(let id, let time, let overNothing):
            guard let timeline = project.timeline(id: id) else { throw FreezeFrameError.undrawable }
            // A pattern as a clip of it would be, over nothing.
            let shown = project.showing(id)
            return try await keepStill(
                named: fileName(timeline.name, at: time, rate: timeline.frameRate), packageURL: packageURL, unsaved: unsaved
            ) { url in
                try await write(shown.timelineID, of: shown.project, at: time, copies: copies, keepsTransparency: overNothing || timeline.isPattern, to: url)
            }
        case .shape(let clipID, let id, let time):
            guard let timeline = project.timeline(id: id), let alone = project.showingAlone(clipID, in: id),
                  let clip = project.clipAndLayer(clipID, in: id)?.clip
            else { throw FreezeFrameError.undrawable }
            let name = project.resolvedInfo(for: clip)?.name ?? "Shape"
            return try await keepStill(
                named: fileName(name, at: time, rate: timeline.frameRate), packageURL: packageURL, unsaved: unsaved
            ) { url in
                try await write(id, of: alone, at: time, copies: copies, keepsTransparency: true, to: url)
            }
        }
    }

    /// Writes what a timeline shows at `time` to a PNG at `url`, drawn by the
    /// compositor as exports have it, at the timeline's frame
    /// size and in its encoding.
    static func write(
        _ timelineID: UUID, of project: EditingProject, at time: CMTime, copies: ViewerCopyIndex?, keepsTransparency: Bool, to url: URL
    ) async throws {
        guard let timeline = project.timeline(id: timelineID) else { throw FreezeFrameError.undrawable }
        func build(forPreview: Bool) async throws -> ComposedTimeline {
            try await CompositionExporter.buildComposedTimeline(
                for: project, timelineID: timelineID, forPreview: forPreview, viewerCopies: copies, keepsTransparency: keepsTransparency
            )
        }
        let composed: ComposedTimeline
        do {
            // As an export has it: more exact than the viewer's 8 bits.
            composed = try await build(forPreview: false)
        } catch is CompositionError {
            // A file or font missing somewhere on it stops an export, and
            // the viewer draws the rest.
            composed = try await build(forPreview: true)
        }
        guard composed.hasPictures, let drawing = composed.videoComposition(scaledBy: 1) else { throw FreezeFrameError.undrawable }
        let generator = AVAssetImageGenerator(asset: composed.composition)
        generator.videoComposition = drawing
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.dynamicRangePolicy = timeline.colorSpace.isHDR ? .matchSource : .forceSDR
        let frame: CGImage
        do {
            frame = try await generator.image(at: time).image
        } catch {
            throw FreezeFrameError.undrawable
        }
        try writePNG(frame, in: colorSpace(of: timeline.colorSpace), to: url)
    }

    /// "interview Freeze 00.01.02.03.png": the asset's name and the
    /// moment frozen, at the footage's own rate (dots, since the Finder
    /// shows a colon in a file name as a slash).
    static func fileName(for media: MediaClip, at sourceTime: CMTime) -> String {
        fileName(media.name, at: sourceTime, rate: media.frameRate > 0 ? media.frameRate : 30)
    }

    private static func fileName(_ name: String, at time: CMTime, rate: Double) -> String {
        let stamp = time.timecode(frameRate: rate).replacingOccurrences(of: ":", with: ".")
        // A timeline's name or a title's can have what a file's can't.
        return "\(name.replacingOccurrences(of: "/", with: "-").prefix(80)) Freeze \(stamp).png"
    }

    /// Writes the frame of `media` shown at `sourceTime` to a PNG at `url`.
    ///
    /// The frame is the one the timeline shows there: read with no
    /// tolerance, at the asset's file time (`fileTime(forSourceTime:)`) and a
    /// tick late as builds are (`MediaTrackCache.readTime`),
    /// turned upright as the compositor turns footage. It is written at
    /// 16 bits a channel in the footage's own color space, tagged so: a
    /// still is converted into its timeline's encoding when decoded
    /// (`StillImages`), so the freeze comes back as the values the footage
    /// had, and an HDR clip's freeze is read as an HDR still
    /// (`MediaImporter.importStill`). Transparency is kept.
    static func write(_ media: MediaClip, at sourceTime: CMTime, to url: URL) async throws {
        guard media.kind == .video, let file = media.url else { throw FreezeFrameError.noFootage }
        let generator = AVAssetImageGenerator(asset: MediaFile.asset(at: file))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.dynamicRangePolicy = media.colorSpace.isHDR ? .matchSource : .forceSDR
        let frame: CGImage
        do {
            frame = try await generator.image(at: MediaTrackCache.shared.readTime(media.fileTime(forSourceTime: sourceTime), in: file)).image
        } catch {
            throw FreezeFrameError.unreadableFrame
        }
        try writePNG(frame, in: colorSpace(of: media.colorSpace), to: url)
    }

    private static func writePNG(_ frame: CGImage, in space: CGColorSpace, to url: URL) throws {
        let context = CIContext(options: [.cacheIntermediates: false])
        do {
            try context.writePNGRepresentation(
                of: CIImage(cgImage: encoded(frame, in: space)), to: url, format: .RGBA16, colorSpace: space
            )
        } catch {
            throw FreezeFrameError.unwritable
        }
    }

    /// `frame` with its values read as being in `space`, unchanged, when
    /// the generator tagged them with one of CoreMedia's own spaces.
    ///
    /// The generator hands back the footage's encoded values, which are
    /// what the compositor draws (it works without color management, see
    /// docs/rendering.md), but tags SDR ones `kCGColorSpaceCoreMedia709`,
    /// whose curve isn't CoreGraphics' Rec. 709: converted from it, a
    /// frame at 40 was written lighter and drawn at 64 where the footage
    /// drew 45. Any other tag is a real conversion, and is left to
    /// CoreImage.
    static func encoded(_ frame: CGImage, in space: CGColorSpace) -> CGImage {
        guard let name = frame.colorSpace?.name as String?, name.hasPrefix("kCGColorSpaceCoreMedia") else { return frame }
        return frame.copy(colorSpace: space) ?? frame
    }

    /// The color space a freeze of footage in `space` is written in.
    static func colorSpace(of space: ProjectColorSpace) -> CGColorSpace {
        let name: CFString = switch space {
        case .rec709: CGColorSpace.itur_709
        case .rec2020PQ: CGColorSpace.itur_2100_PQ
        case .rec2020HLG: CGColorSpace.itur_2100_HLG
        }
        return CGColorSpace(name: name) ?? CGColorSpaceCreateDeviceRGB()
    }

    /// Moves `file` to where it is kept: the package's `Media/` folder,
    /// under a name not taken there, or `unsaved` for a project not saved.
    static func keep(_ file: URL, packageURL: URL?, unsaved: URL) async throws -> URL {
        guard let packageURL else {
            try FileManager.default.createDirectory(at: unsaved, withIntermediateDirectories: true)
            let destination = ProjectStore.uniqueDestination(for: file.lastPathComponent, in: unsaved)
            try FileManager.default.moveItem(at: file, to: destination)
            return destination
        }
        return try await PackageCoordinator.shared.run(on: [packageURL]) {
            try ProjectStore.copyIntoPackage(file, packageURL: packageURL)
        }
    }
}
