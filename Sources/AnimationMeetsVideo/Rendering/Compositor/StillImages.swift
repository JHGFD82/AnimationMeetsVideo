import CoreGraphics
import CoreImage
import CoreVideo
import Foundation

/// A still's picture, decoded and ready to draw: upright, at most the size
/// it is kept at, in the encoding of the timeline it is drawn in (see
/// docs/graphic-layers.md, "Stills").
final class StillPicture: @unchecked Sendable {
    let buffer: CVPixelBuffer
    /// The page it is of, for a PDF.
    let page: Int
    var size: CGSize { CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer)) }

    init(buffer: CVPixelBuffer, page: Int = 1) {
        self.buffer = buffer
        self.page = page
    }

    /// The picture as the compositor reads a frame: its values as they
    /// are, without color management.
    var image: CIImage { CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()]) }
}

/// Stills decoded for drawing, kept between the many rebuilds of an editing
/// session. A picture is decoded once per file version, timeline color
/// space and size, while a composition is built, never while a frame is
/// drawn.
actor StillImages {
    static let shared = StillImages()

    /// The long side a still is never decoded past.
    static let maximumSide = 8192.0
    /// How much past the size that fits the frame a still is kept, so it can
    /// be scaled up that far before it softens.
    static let headroom = 2.0
    /// Roughly how many bytes of pictures are kept; the least recently used
    /// go first beyond it. A sixteenth of the Mac's memory, at most 1 GB.
    static let budget = Int(min(UInt64(1 << 30), ProcessInfo.processInfo.physicalMemory / 16))

    private struct Key: Hashable {
        var path: String
        var stamp: FileStamp?
        var colorSpace: ProjectColorSpace
        var size: CGSize
        var page = 1

        func hash(into hasher: inout Hasher) {
            hasher.combine(path)
            hasher.combine(stamp?.byteCount)
            hasher.combine(stamp?.modified)
            hasher.combine(colorSpace)
            hasher.combine(size.width)
            hasher.combine(size.height)
            hasher.combine(page)
        }
    }

    /// A version of a file, and the page asked for.
    private struct Source: Hashable {
        var path: String
        var stamp: FileStamp
        var page: Int

        func hash(into hasher: inout Hasher) {
            hasher.combine(path)
            hasher.combine(stamp.byteCount)
            hasher.combine(stamp.modified)
            hasher.combine(page)
        }
    }

    /// What a key needs that only the file says.
    private struct Shown {
        /// The picture's size as it is shown, before it is made to fit.
        var size: CGSize
        /// The page it is of: the last, when one past it was asked for.
        var page: Int
    }

    private var entries: [Key: StillPicture] = [:]
    /// Of each file opened, so that a kept picture is found without opening
    /// its file again: Core Image decodes all of a PNG to open it, some
    /// 50 ms for a freeze frame, each time a timeline is built.
    private var shown: [Source: Shown] = [:]
    /// Least recently used first.
    private var order: [Key] = []

    private let context: CIContext = {
        // Color managed, unlike the compositor's: this is where a still's
        // colors are turned into the timeline's encoding.
        let options: [CIContextOption: Any] = [.cacheIntermediates: false]
        return MetalDevice.shared.map { CIContext(mtlDevice: $0, options: options) } ?? CIContext(options: options)
    }()

    init() {
        MemoryWatch.shared.add(self, relieve: { [weak self] relief in
            Task {
                switch relief {
                case .empty: await self?.forgetAll()
                case .trim(let share): await self?.trim(toFit: Int(Double(Self.budget) * share))
                }
            }
        })
    }

    /// How many pictures are kept.
    var count: Int { entries.count }

    /// Lets go of every picture, to be decoded again by the next build that
    /// wants it. One a composition is drawing stays with the composition.
    func forgetAll() {
        entries = [:]
        order = []
        shown = [:]
    }

    /// The picture of the still at `url` for a timeline whose frame is
    /// `frameSize`, in `colorSpace`; for a PDF, of `page`. Nil when the
    /// file can't be read.
    func picture(at url: URL, page: Int = 1, frameSize: CGSize, colorSpace: ProjectColorSpace) -> StillPicture? {
        // Looked at before the file is opened: if it is replaced meanwhile,
        // the picture is kept as the version that is gone.
        let source = FileStamp(url: url).map { Source(path: url.path, stamp: $0, page: page) }
        if let source, let known = shown[source], let kept = kept(key(source, known, frameSize: frameSize, colorSpace: colorSpace)) { return kept }
        if DocumentPages.isDocument(url) { return pagePicture(at: url, page: page, from: source, frameSize: frameSize, colorSpace: colorSpace) }
        var options: [CIImageOption: Any] = [.applyOrientationProperty: true]
        // An HDR picture's gain map is applied only where it can be shown.
        if colorSpace.isHDR { options[.expandToHDR] = true }
        guard let source, let image = CIImage(contentsOf: url, options: options), !image.extent.isEmpty, !image.extent.isInfinite else {
            return nil
        }
        let known = Shown(size: image.extent.size, page: 1)
        shown[source] = known
        let key = key(source, known, frameSize: frameSize, colorSpace: colorSpace)
        if let kept = kept(key) { return kept }
        guard let picture = decode(image, to: key.size, in: colorSpace) else { return nil }
        return keep(picture, as: key)
    }

    private func key(_ source: Source, _ known: Shown, frameSize: CGSize, colorSpace: ProjectColorSpace) -> Key {
        Key(
            path: source.path, stamp: source.stamp, colorSpace: colorSpace, size: Self.keptSize(of: known.size, frameSize: frameSize),
            page: known.page
        )
    }

    /// The picture kept as `key`, now the most recently used.
    private func kept(_ key: Key) -> StillPicture? {
        guard let picture = entries[key] else { return nil }
        order.removeAll { $0 == key }
        order.append(key)
        return picture
    }

    private func keep(_ picture: StillPicture, as key: Key) -> StillPicture {
        entries[key] = picture
        order.append(key)
        trim(toFit: Int(Double(Self.budget) * MemoryWatch.shared.share))
        return picture
    }

    /// A page of a PDF, drawn at the size a large picture would be kept at,
    /// however small the page says it is, so it is as sharp in a 4K
    /// timeline as in an HD one.
    private func pagePicture(
        at url: URL, page number: Int, from source: Source?, frameSize: CGSize, colorSpace: ProjectColorSpace
    ) -> StillPicture? {
        guard let source, let page = (try? DocumentPages.open(url)).flatMap({ DocumentPages.page(number, of: $0) }) else { return nil }
        let points = DocumentPages.size(of: page)
        guard points.width > 0, points.height > 0 else { return nil }
        let grown = Self.maximumSide / max(points.width, points.height)
        let known = Shown(size: CGSize(width: points.width * grown, height: points.height * grown), page: page.pageNumber)
        shown[source] = known
        let key = key(source, known, frameSize: frameSize, colorSpace: colorSpace)
        if let kept = kept(key) { return kept }
        // Drawn in sRGB, for the conversion a picture's pixels go through.
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let image = DocumentPages.image(of: page, size: key.size, in: space),
              let picture = decode(CIImage(cgImage: image), to: key.size, in: colorSpace, page: page.pageNumber)
        else { return nil }
        return keep(picture, as: key)
    }

    /// Lets go of every picture read from the file at `url`, for when it
    /// was replaced or changed on disk.
    func forget(_ url: URL) {
        entries = entries.filter { $0.key.path != url.path }
        order.removeAll { $0.path == url.path }
        shown = shown.filter { $0.key.path != url.path }
    }

    /// The size a picture `size` big is kept at for a frame `frameSize`: at
    /// most `headroom` times the size that fits the frame, and never more
    /// than `maximumSide` on its long side. Never enlarged.
    static func keptSize(of size: CGSize, frameSize: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return size }
        let fit = frameSize.width > 0 && frameSize.height > 0
            ? min(frameSize.width / size.width, frameSize.height / size.height) * headroom : 1
        let scale = min(1, fit, maximumSide / max(size.width, size.height))
        return CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
    }

    private func decode(_ image: CIImage, to size: CGSize, in colorSpace: ProjectColorSpace, page: Int = 1) -> StillPicture? {
        var picture = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        if size != image.extent.size {
            picture = picture.applyingFilter("CILanczosScaleTransform", parameters: [
                kCIInputScaleKey: size.height / image.extent.height,
                kCIInputAspectRatioKey: (size.width / image.extent.width) / (size.height / image.extent.height),
            ])
        }
        let bounds = CGRect(origin: .zero, size: size)
        // Transparent, not clamped, where the scaled edge falls short.
        picture = picture.cropped(to: bounds).composited(over: CIImage(color: .clear).cropped(to: bounds))

        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
        CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_64RGBAHalf, attributes as CFDictionary, &buffer)
        guard let buffer, let space = colorSpace.cgColorSpace else { return nil }
        context.render(picture, to: buffer, bounds: bounds, colorSpace: space)
        return StillPicture(buffer: buffer, page: page)
    }

    private func trim(toFit limit: Int) {
        var bytes = entries.values.reduce(0) { $0 + CVPixelBufferGetDataSize($1.buffer) }
        while bytes > limit, order.count > 1 {
            let oldest = order.removeFirst()
            if let gone = entries.removeValue(forKey: oldest) { bytes -= CVPixelBufferGetDataSize(gone.buffer) }
        }
    }
}

extension ProjectColorSpace {
    /// The encoding a timeline in this space draws in.
    var cgColorSpace: CGColorSpace? {
        switch self {
        case .rec709: CGColorSpace(name: CGColorSpace.itur_709)
        case .rec2020PQ: CGColorSpace(name: CGColorSpace.itur_2100_PQ)
        case .rec2020HLG: CGColorSpace(name: CGColorSpace.itur_2100_HLG)
        }
    }
}
