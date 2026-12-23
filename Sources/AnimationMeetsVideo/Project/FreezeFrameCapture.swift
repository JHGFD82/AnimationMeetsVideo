import AVFoundation
import CoreImage
import Foundation

enum FreezeFrameError: LocalizedError, Equatable {
    /// The asset has no file, or none with pictures.
    case noFootage
    case unreadableFrame
    case unwritable

    var errorDescription: String? {
        switch self {
        case .noFootage: "The clip's footage can't be found."
        case .unreadableFrame: "The frame at the playhead can't be read from the clip's footage."
        case .unwritable: "The freeze frame's picture can't be written."
        }
    }
}

/// Makes the still a freeze frame plays (docs/timeline.md, "Freeze
/// frames"): the frame of a video asset written to a PNG, kept with the
/// project, and imported. `EditingProject.insertFreezeFrame` puts it on
/// the timeline.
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
        let scratch = FileManager.default.temporaryDirectory
            .appending(path: "FreezeFrame-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let named = scratch.appending(path: fileName(for: media, at: sourceTime))
        try await write(media, at: sourceTime, to: named)
        let kept = try await keep(named, packageURL: packageURL, unsaved: unsaved)
        var still = try MediaImporter.importStill(at: kept)
        still.name = kept.deletingPathExtension().lastPathComponent
        return still
    }

    /// "interview Freeze 00.01.02.03.png": the asset's name and the
    /// moment frozen, at the footage's own rate (dots, since the Finder
    /// shows a colon in a file name as a slash).
    static func fileName(for media: MediaClip, at sourceTime: CMTime) -> String {
        let rate = media.frameRate > 0 ? media.frameRate : 30
        let stamp = sourceTime.timecode(frameRate: rate).replacingOccurrences(of: ":", with: ".")
        return "\(media.name) Freeze \(stamp).png"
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
        let space = colorSpace(of: media.colorSpace)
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
