import CoreGraphics
import Foundation
import Synchronization

/// PDF files, and Illustrator files that hold a PDF, whose pages are drawn
/// as stills (see docs/graphic-layers.md, "PDF and Illustrator files").
enum DocumentPages {
    /// Whether the file is one whose pages are drawn, or refused, here: by
    /// its extension, since ImageIO takes an Illustrator file for a
    /// picture it then can't read.
    static func isDocument(_ url: URL) -> Bool {
        extensions.contains(url.pathExtension.lowercased())
    }

    /// PostScript is among them only to say what to save instead.
    static let extensions = ["pdf", "ai", "eps", "ps"]

    /// The document in the file. Throws what to save instead for one that
    /// isn't a PDF, or needs a password.
    static func open(_ url: URL) throws -> CGPDFDocument {
        guard let document = CGPDFDocument(url as CFURL), document.numberOfPages > 0 else {
            switch url.pathExtension.lowercased() {
            case "ai": throw MediaImportError.illustratorWithoutPDF
            case "eps", "ps": throw MediaImportError.postScript
            default: throw MediaImportError.unreadableImage
            }
        }
        guard document.isUnlocked || document.unlockWithPassword("") else { throw MediaImportError.lockedPDF }
        return document
    }

    /// How many pages the file has; nil for one that isn't a document or
    /// can't be read. Looked into once for each state of the file, as the
    /// inspector asks while it is drawn.
    static func pageCount(of url: URL) -> Int? {
        guard isDocument(url), let state = FileStamp.cacheDigest(for: url) else { return nil }
        if let known = counts.withLock({ $0[state] }) { return known }
        let count = (try? open(url))?.numberOfPages
        counts.withLock { $0[state] = count }
        return count
    }

    private static let counts = Mutex<[String: Int]>([:])

    /// The page numbered `number` from 1, or the nearest the file has.
    static func page(_ number: Int, of document: CGPDFDocument) -> CGPDFPage? {
        document.page(at: min(max(1, number), document.numberOfPages))
    }

    /// The page's size as shown, in points: its crop box, turned as the
    /// page says.
    static func size(of page: CGPDFPage) -> CGSize {
        let box = page.getBoxRect(.cropBox).size
        return page.rotationAngle % 180 == 0 ? box : CGSize(width: box.height, height: box.width)
    }

    /// Draws the page filling `size`, over whatever `context` holds: a page
    /// paints no paper of its own. Drawn with its rows from the bottom, as
    /// Core Graphics does.
    static func draw(_ page: CGPDFPage, filling size: CGSize, in context: CGContext) {
        let shown = Self.size(of: page)
        guard shown.width > 0, shown.height > 0 else { return }
        let box = page.getBoxRect(.cropBox)
        context.saveGState()
        context.scaleBy(x: size.width / shown.width, y: size.height / shown.height)
        // The page turns clockwise.
        switch ((page.rotationAngle % 360) + 360) % 360 {
        case 90: context.concatenate(CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: shown.height))
        case 180: context.concatenate(CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: shown.width, ty: shown.height))
        case 270: context.concatenate(CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: shown.width, ty: 0))
        default: break
        }
        context.translateBy(x: -box.minX, y: -box.minY)
        context.clip(to: box)
        context.drawPDFPage(page)
        context.restoreGState()
    }

    /// The page as a picture `size` big, in `space`, over transparency.
    static func image(of page: CGPDFPage, size: CGSize, in space: CGColorSpace) -> CGImage? {
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
        guard let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 16, bytesPerRow: 0, space: space, bitmapInfo: info
        ) else { return nil }
        context.interpolationQuality = .high
        draw(page, filling: size, in: context)
        return context.makeImage()
    }
}
