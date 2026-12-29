import AppKit
import AVFoundation
import CoreMedia
import ImageIO

/// Small pictures of a file's frames, for filmstrips, scene lists and
/// replacement checks. Made on request and kept in memory, and a video's
/// in the Caches folder for the next time too (`ThumbnailStore`; see
/// docs/browser.md, "Filmstrips"): a few at a time, so a long strip at one
/// second a thumbnail doesn't swamp the decoder, from one generator per
/// file and size.
@MainActor
enum FrameThumbnails {
    /// How many pictures are made at once.
    static let concurrency = 4

    /// Kept until there are too many or memory runs short
    /// (`PictureCache`), not thrown away at `NSCache`'s whim: about 128
    /// megabytes' worth, some two thousand filmstrip pictures across files.
    private static let cache = PictureCache(pixelLimit: 32_000_000)
    /// Stills as large as the viewer shows them, apart from the thumbnails,
    /// which a few of these would push out: some eight of them.
    private static let viewed = PictureCache(pixelLimit: 16_000_000)
    /// How tall those are, in pixels.
    private static let viewedHeight = 1080
    private static var generators: [String: AVAssetImageGenerator] = [:]
    /// Which generators were used, the least recently first.
    private static var generatorUses: [String] = []
    /// How many generators are kept. Each holds its file open, with what
    /// reads it, and every file ever shown had one for the session (F243
    /// in docs/code-review-notes.md).
    static let generatorLimit = 32
    /// The times pictures were made at, by the file's path and the size,
    /// in half points tall, to find the one nearest a time when that time
    /// has none. Asked on every move of a fast scrub.
    private static var madeTimes: [String: [Int: PictureTimes]] = [:]
    private static let limiter = Limiter(slots: concurrency)
    /// Counts `invalidate`s: a picture being made before one is of the
    /// file as it was, and isn't kept (code-review-notes.md, F128).
    /// Observed, so the pictures on screen are read again too.
    static var generation: Int { swaps.count }
    private static let swaps = Swaps()

    @MainActor @Observable
    final class Swaps {
        fileprivate(set) var count = 0
    }

    /// Forgets every picture and generator, for when a file was swapped
    /// under the same path.
    static func invalidate() {
        swaps.count += 1
        cache.removeAllObjects()
        viewed.removeAllObjects()
        letGoOfGenerators()
        madeTimes = [:]
    }

    /// Lets every generator go, to be made again when its file's next
    /// picture is; one making a picture finishes it.
    private static func letGoOfGenerators() {
        generators = [:]
        generatorUses = []
    }

    /// The picture `image(url:time:height:)` made, if it is still kept:
    /// until a couple of thousand others have been made since it was last
    /// asked for, or the system warns that memory is low.
    static func cached(url: URL, time: CMTime, height: CGFloat) -> NSImage? {
        cache.object(forKey: key(url: url, time: time, height: height))
    }

    /// The kept picture of the file nearest `time`, preferring the last
    /// one at or before it, as the thumbnail whose stretch holds `time`
    /// is. Nil when none of the file at that size is kept.
    static func nearestCached(url: URL, time: CMTime, height: CGFloat) -> NSImage? {
        if let exact = cached(url: url, time: time, height: height) { return exact }
        return madeTimes[url.path]?[halfPoints(height)]?.lastOrNext(from: time) { cached(url: url, time: $0, height: height) }
    }

    /// The kept picture of the file nearest `time`, before it or after,
    /// at any size, and the time it is of; the largest of those equally
    /// near. Nil when none of the file is kept.
    static func nearestKept(url: URL, time: CMTime) -> (image: NSImage, time: CMTime)? {
        var nearest: (image: NSImage, time: CMTime)?
        var distance = Double.infinity
        for size in (madeTimes[url.path] ?? [:]).keys.sorted(by: >) {
            let height = CGFloat(size) / 2
            guard let kept = madeTimes[url.path]?[size]?.nearest(to: time, { cached(url: url, time: $0, height: height) }) else { continue }
            let off = abs(kept.time.seconds - time.seconds)
            if off < distance { (nearest, distance) = ((kept.picture, kept.time), off) }
        }
        return nearest
    }

    /// The picture `viewedStill` made, if it is still kept.
    static func keptStill(_ url: URL) -> NSImage? { viewed.object(forKey: url.path as NSString) }

    /// A still as large as the viewer shows one, for the browser's skimming.
    static func viewedStill(_ url: URL) async -> NSImage? {
        if let kept = keptStill(url) { return kept }
        let started = generation
        guard await limiter.acquire() else { return nil }
        let made = await still(url: url, pixels: viewedHeight)
        await limiter.release()
        guard let made else { return nil }
        let image = NSImage(cgImage: made, size: NSSize(width: made.width, height: made.height))
        // Not one of the file as it was before an `invalidate`.
        if started == generation { viewed.setObject(image, forKey: url.path as NSString) }
        return image
    }

    private static func halfPoints(_ height: CGFloat) -> Int { Int((height * 2).rounded(.up)) }

    /// A still is the same picture at every time, so it is kept once.
    private static func key(url: URL, time: CMTime, height: CGFloat) -> NSString {
        let time = MediaFile.isStill(url) ? .zero : time
        return "\(url.path)|\(time.value)/\(time.timescale)|\(halfPoints(height))" as NSString
    }

    /// The frame at `time` in the file, at most `height` points tall (drawn
    /// at twice that in pixels). Nil when it can't be read, or when the
    /// calling task is cancelled before its turn, as a thumbnail scrolled
    /// out of view is.
    static func image(url: URL, time: CMTime, height: CGFloat = 45) async -> NSImage? {
        let pixels = halfPoints(height)
        let key = key(url: url, time: time, height: height)
        if let cached = cache.object(forKey: key) { return cached }

        // One kept on disk needs no decoder, so it doesn't wait for a turn.
        let asked = generation
        let isStill = MediaFile.isStill(url)
        let place = isStill ? nil : await ThumbnailStore.shared.place(of: url, time: time, pixels: pixels)
        if let place, !Task.isCancelled, let stored = await ThumbnailStore.shared.image(at: place) {
            return keep(stored, of: url, time: time, height: height, asOf: asked)
        }

        guard await limiter.acquire() else { return nil }
        // Another cell may have had it made while this one waited.
        if let cached = cache.object(forKey: key) {
            await limiter.release()
            return cached
        }
        let started = generation
        let made = isStill
            ? await still(url: url, pixels: pixels)
            : await render(HandedOver(value: generator(for: url, pixels: pixels)), time: MediaTrackCache.shared.readTime(time, in: url))
        await limiter.release()

        guard let made else { return nil }
        if let place, started == generation {
            let picture = HandedOver(value: made)
            Task.detached(priority: .utility) {
                // Not of a file that changed while it was read.
                guard await ThumbnailStore.shared.place(of: url, time: time, pixels: pixels) == place else { return }
                await ThumbnailStore.shared.keep(picture.value, at: place)
            }
        }
        return keep(made, of: url, time: time, height: height, asOf: started)
    }

    /// Keeps a picture in memory, unless it is of the file as it was before
    /// an `invalidate`: then it is shown to the one who asked, not kept.
    private static func keep(_ picture: CGImage, of url: URL, time: CMTime, height: CGFloat, asOf started: Int) -> NSImage {
        let image = NSImage(cgImage: picture, size: NSSize(width: picture.width, height: picture.height))
        guard started == generation else { return image }
        cache.setObject(image, forKey: key(url: url, time: time, height: height))
        madeTimes[url.path, default: [:]][halfPoints(height), default: PictureTimes()].insert(time)
        return image
    }

    /// Set up once and never changed, so requests can share it. Kept until
    /// `generatorLimit` others were used since, or memory runs short.
    private static func generator(for url: URL, pixels: Int) -> AVAssetImageGenerator {
        let key = "\(url.path)|\(pixels)"
        generatorUses.removeAll { $0 == key }
        generatorUses.append(key)
        if let existing = generators[key] { return existing }
        if !MemoryWatch.shared.watches(swaps) {
            MemoryWatch.shared.add(swaps) { MainActor.assumeIsolated { letGoOfGenerators() } }
        }
        while generatorUses.count > generatorLimit { generators[generatorUses.removeFirst()] = nil }
        let generator = AVAssetImageGenerator(asset: MediaFile.asset(at: url))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.maximumSize = CGSize(width: pixels * 16 / 9, height: pixels)
        generators[key] = generator
        return generator
    }

    /// A still's thumbnail, upright, from ImageIO without decoding the whole
    /// picture when the file holds a smaller one.
    private nonisolated static func still(url: URL, pixels: Int) async -> CGImage? {
        if DocumentPages.isDocument(url) {
            guard let page = (try? DocumentPages.open(url)).flatMap({ DocumentPages.page(1, of: $0) }),
                  let space = CGColorSpace(name: CGColorSpace.sRGB)
            else { return nil }
            let shown = DocumentPages.size(of: page)
            let scale = Double(pixels) / max(1, shown.height, shown.width * 9 / 16)
            let size = CGSize(width: max(1, (shown.width * scale).rounded()), height: max(1, (shown.height * scale).rounded()))
            return DocumentPages.image(of: page, size: size, in: space)
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels * 16 / 9,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private nonisolated static func render(_ generator: HandedOver<AVAssetImageGenerator>, time: CMTime) async -> CGImage? {
        try? await generator.value.image(at: time).image
    }

    /// Lets `slots` callers through at a time, in order. A caller whose task
    /// is cancelled while waiting is turned away.
    actor Limiter {
        private var free: Int
        private var waiting: [CheckedContinuation<Bool, Never>] = []

        init(slots: Int) { free = slots }

        func acquire() async -> Bool {
            if Task.isCancelled { return false }
            if free > 0 {
                free -= 1
                return true
            }
            let admitted = await withCheckedContinuation { waiting.append($0) }
            if Task.isCancelled {
                release()
                return false
            }
            return admitted
        }

        func release() {
            if waiting.isEmpty {
                free += 1
            } else {
                waiting.removeFirst().resume(returning: true)
            }
        }
    }
}
