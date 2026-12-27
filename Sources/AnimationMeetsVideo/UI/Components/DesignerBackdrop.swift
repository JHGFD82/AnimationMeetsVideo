import SwiftUI

/// The art behind a designer's work area, which tells the designers apart
/// at a glance (docs/designer-backdrops.md). It goes over a `sunken`
/// surface, dimmed so that text on it still reads, at its own size and
/// from the bottom right corner: a larger window shows more of it, upward
/// and to the left, rather than a larger picture. Decoration, so gone
/// with Increase Contrast on.
struct DesignerBackdrop: View {
    let art: Art

    /// Each designer's art, by its file's name in Resources/Backdrops.
    enum Art: String, CaseIterable {
        case keyframeDesigner = "keyframe-designer"
        case textDesigner = "text-designer"
        case shapeDesigner = "shape-designer"
        case waveformDesigner = "waveform-designer"
        case colorDesigner = "color-designer"
        case maskDesigner = "mask-designer"
        case motionDesigner = "motion-designer"
        case transitionDesigner = "transition-designer"
        case patternDesigner = "pattern-designer"
    }

    /// How strongly the art shows. `DesignerBackdropTests` checks that
    /// `Design.textTertiary` keeps 4.5:1 on every part of it.
    static let strength = 0.3

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if contrast != .increased, let page = art.page {
            // Drawn by a canvas as large as the area rather than as an
            // image as large as the art, which would be kept whole.
            Canvas { context, size in
                context.withCGContext { context in
                    context.translateBy(x: 0, y: size.height)
                    context.scaleBy(x: 1, y: -1)
                    Self.draw(page, in: size, context: context)
                }
            }
            // On the finished picture, so overlapping shapes don't show
            // through each other.
            .opacity(Self.strength)
            .decorative()
        }
    }

    /// Draws the art's bottom right corner over `size`, with the rows from
    /// the bottom, as Core Graphics does.
    static func draw(_ page: CGPDFPage, in size: CGSize, context: CGContext) {
        let whole = DocumentPages.size(of: page)
        context.saveGState()
        context.translateBy(x: size.width - whole.width, y: 0)
        DocumentPages.draw(page, filling: whole, in: context)
        context.restoreGState()
    }
}

extension DesignerBackdrop.Art {
    /// The art, opened once; nil if its file can't be read, which is a
    /// mistake in the app.
    @MainActor var page: CGPDFPage? {
        if let known = Self.documents[self] { return known.page(at: 1) }
        guard let file = ResourceFolder.url("Backdrops")?.appending(path: rawValue + ".pdf"),
              let document = try? DocumentPages.open(file)
        else { return nil }
        Self.documents[self] = document
        return document.page(at: 1)
    }

    @MainActor private static var documents: [Self: CGPDFDocument] = [:]
}
