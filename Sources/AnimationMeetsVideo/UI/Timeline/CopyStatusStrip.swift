import SwiftUI

/// A thin violet strip along the bottom of the ruler, just above the
/// render strip, over the clips the viewer doesn't draw from their
/// footage's ProRes copy yet (`RenderScheduler.processing`). The viewer
/// covers such a clip with a notice; each part goes once the viewer reads
/// its copy.
struct CopyStatusStrip: View {
    let viewport: TimelineViewport
    @Environment(RenderScheduler.self) private var renderer: RenderScheduler?

    static let height: CGFloat = 3

    var body: some View {
        CopyStatusLine(viewport: viewport, spans: renderer?.processing ?? [])
    }
}

/// The strip from plain values, so a snapshot can draw it.
struct CopyStatusLine: View {
    let viewport: TimelineViewport
    let spans: [ProcessingSpan]

    var body: some View {
        Canvas { context, size in
            let visible = viewport.visibleSeconds
            for span in spans {
                let start = span.range.start.seconds, end = span.range.end.seconds
                guard end > visible.lowerBound, start < visible.upperBound else { continue }
                let minX = viewport.x(atSeconds: start), maxX = viewport.x(atSeconds: end)
                context.fill(Path(CGRect(x: minX, y: 0, width: max(1, maxX - minX), height: size.height)), with: .color(Design.statusProcessing))
            }
        }
        .frame(width: viewport.width, height: CopyStatusStrip.height)
        .allowsHitTesting(false)
        // The viewer's notice says it, over the clip at the playhead.
        .accessibilityHidden(true)
    }
}
