import CoreGraphics
import CoreMedia
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Keeps the thumbnails read from video files in the person's Caches
/// folder, so a project opened again shows its filmstrips without decoding
/// each frame again: a frame of long-GOP footage takes the frames since
/// its keyframe, a small JPEG a fraction of a millisecond.
///
/// Each file has a folder named for its path, size and date
/// (`FileStamp.cacheDigest`), so a file changed or moved starts a new one,
/// and those least recently used go once all take more than `limit`. Any
/// of it can go at any time: a thumbnail that isn't here is made again.
final class ThumbnailStore: @unchecked Sendable {
    /// The number goes up when a thumbnail of the same file and time would
    /// come out as another picture, so old ones aren't shown.
    static let shared = ThumbnailStore(
        folder: URL.cachesDirectory.appending(path: "com.jhgfd.animationmeetsvideo/Thumbnails/v1", directoryHint: .isDirectory)
    )

    /// The most the thumbnails take: some twenty thousand and more.
    static let defaultLimit: Int64 = 200 << 20

    let folder: URL
    private let limit: Int64
    private let freeSpace: @Sendable (URL) -> Int64?
    private let lock = NSLock()
    /// The files' folders whose date of use is noted, once each run.
    private var used: Set<String> = []
    /// The bytes written since the folder was last gone through; nil before
    /// it first is.
    private var written: Int64?
    /// Whether the disk had no room to spare then.
    private var isShort = false

    init(
        folder: URL, limit: Int64 = ThumbnailStore.defaultLimit, freeSpace: @escaping @Sendable (URL) -> Int64? = CacheSpace.free(at:)
    ) {
        self.folder = folder
        self.limit = limit
        self.freeSpace = freeSpace
    }

    /// Where the thumbnail of `url` at `time`, `pixels` tall, is kept. Nil
    /// for a file that can't be looked at, and for one in the temporary
    /// folder, soon gone.
    nonisolated func place(of url: URL, time: CMTime, pixels: Int) async -> URL? {
        guard !url.path.hasPrefix(URL.temporaryDirectory.path), let digest = FileStamp.cacheDigest(for: url) else { return nil }
        return place(inFolder: digest, time: time, pixels: pixels)
    }

    func place(inFolder name: String, time: CMTime, pixels: Int) -> URL {
        folder.appending(path: name, directoryHint: .isDirectory).appending(path: "\(time.value)-\(time.timescale)-\(pixels).jpg")
    }

    /// The thumbnail kept at `place`, decoded.
    nonisolated func image(at place: URL) async -> CGImage? {
        guard let data = try? Data(contentsOf: place),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return nil }
        markUsed(place.deletingLastPathComponent())
        return image
    }

    /// Writes `image` to `place`, unless a JPEG would show it otherwise
    /// than it is (`isPlain`) or the disk is almost full.
    nonisolated func keep(_ image: CGImage, at place: URL) async {
        if lock.withLock({ written == nil }) { trim() }
        guard !lock.withLock({ isShort }), Self.isPlain(image), let data = Self.jpeg(of: image) else { return }
        let home = place.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            try data.write(to: place, options: .atomic)
        } catch {
            return
        }
        markUsed(home)
        // Gone through again each sixteenth of the limit.
        let isDue = lock.withLock {
            written = (written ?? 0) + Int64(data.count)
            return written ?? 0 > limit / 16
        }
        if isDue { trim() }
    }

    /// The folder's own date says when it was last used.
    private func markUsed(_ home: URL) {
        guard lock.withLock({ used.insert(home.lastPathComponent).inserted }) else { return }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: home.path)
    }

    /// Deletes the folders least recently used until the rest fit in the
    /// limit, or in half of it when the disk is almost full.
    func trim() {
        let short = freeSpace(folder.deletingLastPathComponent()).map { $0 < CacheSpace.reserve } ?? false
        lock.withLock {
            written = 0
            isShort = short
        }
        let files = FileManager.default
        guard let homes = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        var total: Int64 = 0
        var kept: [(url: URL, size: Int64, last: Date)] = []
        for home in homes {
            let pictures = (try? files.contentsOfDirectory(at: home, includingPropertiesForKeys: [.fileSizeKey])) ?? []
            let size = pictures.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
            let last = (try? home.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            total += size
            kept.append((home, size, last ?? .distantPast))
        }
        let room = short ? limit / 2 : limit
        for home in kept.sorted(by: { $0.last < $1.last }) where total > room {
            if (try? files.removeItem(at: home.url)) != nil { total -= home.size }
        }
    }

    // MARK: Pictures

    /// Whether a JPEG shows `image` as it is: eight bits a channel, and
    /// nothing see-through.
    static func isPlain(_ image: CGImage) -> Bool {
        guard image.bitsPerComponent == 8 else { return false }
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return true
        default: break
        }
        // A format with an alpha channel, as decoded frames can have, may
        // still be solid throughout. Its alpha alone, drawn out.
        let width = image.width, height = image.height
        var alpha = [UInt8](repeating: 0, count: width * height)
        let drawn = alpha.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(
                data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn && alpha.allSatisfy { $0 == 255 }
    }

    private static func jpeg(of image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
