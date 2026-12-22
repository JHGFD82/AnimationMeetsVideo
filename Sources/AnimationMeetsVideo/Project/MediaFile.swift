import AVFoundation
import Foundation

/// What AVFoundation opens for a media file: the file itself, or for a
/// Matroska file or an animated picture, which AVFoundation can't read,
/// or an MP4 it can't seek in, its reference movie (see docs/matroska.md). Everything that reads footage opens it through here;
/// the clip's own URL stays the file's, for its identity, stamp and
/// replacement.
enum MediaFile {
    /// Asks for exact timing. Without it, a seek in a FLAC or MP3 file
    /// lands up to seconds from the time asked for while reporting that
    /// time, so playing from anywhere but the start is heard out of step
    /// with the playhead, and its duration may be an estimate.
    static var options: [String: Any] { [AVURLAssetPreferPreciseDurationAndTimingKey: true] }

    static func readableURL(for url: URL) -> URL {
        MatroskaMedia.referenceMovie(for: url) ?? url
    }

    /// Whether the file is a picture used as one: not an animated picture
    /// that has been made a movie.
    static func isStill(_ url: URL) -> Bool {
        MediaImporter.isImage(url) && MatroskaMedia.referenceMovie(for: url) == nil
    }

    static func asset(at url: URL) -> AVURLAsset {
        AVURLAsset(url: readableURL(for: url), options: options)
    }

    /// The size of an asset's pictures as shown, rotation applied, read
    /// from its file; nil for sound, and for a file that can't be read.
    /// `page` is a PDF's.
    static func pictureSize(of media: MediaClip, page: Int = 1) async -> CGSize? {
        guard media.kind.hasPictures, let url = media.url else { return nil }
        if media.kind == .image { return MediaImporter.stillSize(at: url, page: page) }
        guard let info = try? await MediaTrackCache.shared.info(for: readableURL(for: url)), info.video != nil else { return nil }
        let size = info.orientedSize
        return size.width > 0 && size.height > 0 ? size : nil
    }
}
