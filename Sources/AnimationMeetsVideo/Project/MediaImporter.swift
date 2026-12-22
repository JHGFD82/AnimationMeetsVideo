import AVFoundation
import CoreMedia
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum MediaImportError: LocalizedError, Equatable {
    case noTracks
    case unreadableImage
    /// Its sound is MP3, which the app doesn't take (`MediaImporter.refuseMP3`);
    /// `movie` when it has pictures too.
    case mp3(movie: Bool)
    /// An animated picture with more in it than a movie is made of
    /// (`AnimatedPicture`), and why.
    case animationTooLarge(String)
    /// An Illustrator file saved without a PDF in it.
    case illustratorWithoutPDF
    /// An EPS or PostScript file, which macOS no longer reads.
    case postScript
    /// A PDF that needs a password.
    case lockedPDF

    var errorDescription: String? {
        switch self {
        case .noTracks: "The file has no readable audio or video tracks."
        case .unreadableImage: "The picture in the file can't be read."
        case .mp3(movie: false): "MP3 isn't supported. Convert the file to AIFF first."
        case .animationTooLarge(let reason): reason
        case .illustratorWithoutPDF:
            "It was saved without a PDF in it. In Illustrator, save it again with Create PDF Compatible File on, or as SVG or PDF."
        case .postScript: "EPS and PostScript aren't supported. Save it as SVG or PDF instead."
        case .lockedPDF: "It needs a password to open. Save a copy without one."
        case .mp3(movie: true): "Its sound is MP3, which isn't supported. Convert its sound to AAC or PCM first."
        }
    }
}

enum MediaImporter {
    /// Reads the file at `url`. A Matroska file is read through its
    /// reference movie, made first in `packageURL`'s cache, or for a project
    /// not yet saved (nil), in a temporary folder (see docs/matroska.md), and
    /// so is an MP4 that misstates its keyframes (`OpenKeyframeMovie`).
    /// `progress` is told how far that has got, 0...1, from any thread;
    /// other files take a moment and don't report.
    ///
    /// An animated picture is read as a video, through a movie of its
    /// frames (`AnimatedPicture`), unless `asStill`: one a project already
    /// holds as a still stays one.
    static func importClip(
        at url: URL, packageURL: URL?, asStill: Bool = false, progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> MediaClip {
        let isAnimated = !asStill && AnimatedPicture.isAnimated(url)
        if isImage(url), !isAnimated { return try importStill(at: url) }
        let readable: URL
        if MatroskaMedia.isMatroska(url) {
            readable = try MatroskaMedia.prepare(url, in: MatroskaMedia.folder(in: packageURL), progress: progress)
        } else if isAnimated {
            readable = try await onItsOwnThread {
                try MatroskaMedia.prepare(url, in: MatroskaMedia.folder(in: packageURL), progress: progress)
            }
        } else if MatroskaMedia.needsMovie(url) {
            // Readable without its movie, if not everywhere: one that can't
            // be made refuses no file.
            readable = (try? MatroskaMedia.prepare(url, in: MatroskaMedia.folder(in: packageURL))) ?? url
        } else {
            readable = url
        }
        let asset = AVURLAsset(url: readable, options: MediaFile.options)
        let duration = try await asset.load(.duration)
        let tracks = try await asset.load(.tracks)

        let videoTracks = tracks.filter { $0.mediaType == .video }
        let audioTracks = tracks.filter { $0.mediaType == .audio }

        guard let referenceTrack = videoTracks.first ?? audioTracks.first else {
            throw MediaImportError.noTracks
        }

        let kind: MediaKind = videoTracks.isEmpty ? .audio : .video

        var codecName = "Unknown"
        var colorSpace: ProjectColorSpace = .rec709
        if let formatDescription = try await referenceTrack.load(.formatDescriptions).first {
            codecName = Self.codecName(for: formatDescription)
            if kind == .video {
                colorSpace = Self.colorSpace(for: formatDescription)
            }
        }

        var frameRate: Double = 0
        if let videoTrack = videoTracks.first {
            frameRate = Double(try await videoTrack.load(.nominalFrameRate))
        }

        // The movie's codec is the app's choice, not the file's, and it
        // runs on a little past the animation (`AnimatedPicture.tail`).
        var length = duration
        if isAnimated, let type = AnimatedPicture.typeName(of: url), let frames = AnimatedPicture.frames(of: url) {
            codecName = type
            length = frames.duration
            frameRate = frames.frameRate
        }

        return MediaClip(
            name: url.deletingPathExtension().lastPathComponent,
            kind: kind,
            url: url,
            duration: length,
            frameRate: frameRate,
            colorSpace: colorSpace,
            codecName: codecName,
            hasAudio: !audioTracks.isEmpty,
            acceptedStamp: FileStamp(url: url)
        )
    }

    /// Runs `work`, which waits on a movie being written, off Swift's
    /// threads, which it would hold.
    private static func onItsOwnThread<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(with: Result { try work() }) }
        }
    }

    /// Throws `MediaImportError.mp3` when any of the sound in the file at
    /// `url` is MP3. The app doesn't take MP3: no silence can be written
    /// in it to drain a retimed clip's time-pitch stage, so it is drained
    /// with its own file, and slowed or sped far up its reads were seen to
    /// end early or stall (F146, F147 in code-review-notes.md). Importing
    /// one asks whether to convert it to AIFF (`MediaImportFlow`). A file
    /// that can't be read, a picture or a Matroska file (which holds no
    /// MP3 the app reads) isn't refused here.
    static func refuseMP3(at url: URL) async throws {
        guard !isImage(url), !MatroskaMedia.isMatroska(url) else { return }
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.load(.tracks) else { return }
        var mp3 = false
        for track in tracks where track.mediaType == .audio {
            let descriptions = (try? await track.load(.formatDescriptions)) ?? []
            if descriptions.contains(where: { CMFormatDescriptionGetMediaSubType($0) == kAudioFormatMPEGLayer3 }) { mp3 = true }
        }
        guard mp3 else { return }
        throw MediaImportError.mp3(movie: tracks.contains { $0.mediaType == .video })
    }

    /// Whether the file is a picture, by its type: from its extension, or
    /// without one, from the file. A movie whose type also counts as an
    /// image (none common does) is read as a movie. A PDF's page counts,
    /// and an animated PNG by its own extension, which macOS doesn't know.
    static func isImage(_ url: URL) -> Bool {
        if DocumentPages.isDocument(url) || isAPNG(url) { return true }
        let named = url.pathExtension.isEmpty ? nil : UTType(filenameExtension: url.pathExtension)
        guard let type = named ?? (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType else { return false }
        return type.conforms(to: .image) && !type.conforms(to: .movie)
    }

    static func isAPNG(_ url: URL) -> Bool { url.pathExtension.lowercased() == "apng" }

    /// A still, read with ImageIO without decoding its pixels: its type
    /// names the codec, and a picture with a gain map or an HDR profile is
    /// HDR (see docs/graphic-layers.md).
    static func importStill(at url: URL) throws -> MediaClip {
        if DocumentPages.isDocument(url) {
            _ = try DocumentPages.open(url)
            return MediaClip(
                name: url.deletingPathExtension().lastPathComponent, kind: .image, url: url, duration: MediaClip.stillLength,
                frameRate: 0, colorSpace: .rec709, codecName: "PDF", acceptedStamp: FileStamp(url: url)
            )
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0
        else {
            throw MediaImportError.unreadableImage
        }
        let type = CGImageSourceGetType(source).flatMap { UTType($0 as String) }
        return MediaClip(
            name: url.deletingPathExtension().lastPathComponent,
            kind: .image,
            url: url,
            duration: MediaClip.stillLength,
            frameRate: 0,
            colorSpace: stillColorSpace(source),
            codecName: type?.preferredFilenameExtension?.uppercased() ?? "Image",
            acceptedStamp: FileStamp(url: url)
        )
    }

    /// A still's size in pixels as it is shown, its orientation applied;
    /// for a PDF, `page`'s in points.
    static func stillSize(at url: URL, page: Int = 1) -> CGSize? {
        if DocumentPages.isDocument(url) {
            return (try? DocumentPages.open(url)).flatMap { DocumentPages.page(page, of: $0) }.map(DocumentPages.size)
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        // Orientations 5 to 8 turn the picture a quarter.
        let turned = (properties[kCGImagePropertyOrientation] as? Int).map { $0 >= 5 } ?? false
        return turned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    private static func stillColorSpace(_ source: CGImageSource) -> ProjectColorSpace {
        for kind in [kCGImageAuxiliaryDataTypeISOGainMap, kCGImageAuxiliaryDataTypeHDRGainMap]
        where CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kind) != nil {
            return .rec2020PQ
        }
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary),
              let space = image.colorSpace, CGColorSpaceUsesITUR_2100TF(space)
        else {
            return .rec709
        }
        let name = space.name.map { $0 as String } ?? ""
        return name.contains("HLG") ? .rec2020HLG : .rec2020PQ
    }

    static func codecName(for formatDescription: CMFormatDescription) -> String {
        let subType = CMFormatDescriptionGetMediaSubType(formatDescription)
        switch subType {
        case kCMVideoCodecType_AppleProRes4444: return "ProRes 4444"
        case kCMVideoCodecType_AppleProRes422: return "ProRes 422"
        case kCMVideoCodecType_AppleProRes422HQ: return "ProRes 422 HQ"
        case kCMVideoCodecType_AppleProRes422LT: return "ProRes 422 LT"
        case kCMVideoCodecType_AppleProRes422Proxy: return "ProRes 422 Proxy"
        case kCMVideoCodecType_HEVC: return "HEVC"
        case kCMVideoCodecType_H264: return "H.264"
        case kAudioFormatLinearPCM: return "PCM"
        case kAudioFormatMPEG4AAC: return "AAC"
        case kAudioFormatOpus: return "Opus"
        default: return fourCharString(subType)
        }
    }

    private static func colorSpace(for formatDescription: CMFormatDescription) -> ProjectColorSpace {
        guard let transferFunction = CMFormatDescriptionGetExtension(
            formatDescription,
            extensionKey: kCMFormatDescriptionExtension_TransferFunction
        ) as? String else {
            return .rec709
        }

        switch transferFunction {
        case String(kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ):
            return .rec2020PQ
        case String(kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG):
            return .rec2020HLG
        default:
            return .rec709
        }
    }

    private static func fourCharString(_ code: FourCharCode) -> String {
        let bytes = [
            UInt8((code >> 24) & 0xff),
            UInt8((code >> 16) & 0xff),
            UInt8((code >> 8) & 0xff),
            UInt8(code & 0xff)
        ]
        return String(bytes: bytes, encoding: .ascii) ?? "Unknown"
    }
}
