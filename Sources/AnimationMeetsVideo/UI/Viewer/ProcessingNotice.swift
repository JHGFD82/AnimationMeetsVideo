import CoreMedia
import SwiftUI

/// Over the viewer, on the clip's first frame blurred and darkened
/// (`ProcessingPosters`; black until it is read), while the viewer shows a
/// clip it doesn't draw from its footage's ProRes copy yet
/// (`RenderScheduler.processing`): until the copy is made and the viewer
/// built with it, the clip is read from the original, which scrubs slowly
/// and can leave another clip's frame on screen, so the picture is hidden
/// rather than shown wrong. Where the pointer skims the timeline, while it
/// does, else at the playhead: skimming over a clip just placed showed
/// other clips' frames with the playhead parked elsewhere, and no notice.
/// Not while playing, when the original plays in order and copying waits.
/// A view of its own, since it follows the playhead (see `ViewerPanel`).
struct ProcessingNotice: View {
    let playback: PlaybackModel
    @Environment(RenderScheduler.self) private var renderer: RenderScheduler?

    /// The span the notice covers the viewer for: the last at the time the
    /// viewer shows, `skim` while skimming, else `playhead`.
    nonisolated static func span(in processing: [ProcessingSpan], playhead: CMTime, skim: CMTime?) -> ProcessingSpan? {
        FootageProcessing.spans(processing, at: skim ?? playhead).last
    }

    var body: some View {
        if let renderer, !renderer.processing.isEmpty, !playback.isPlaying,
           let span = Self.span(in: renderer.processing, playhead: playback.currentTime, skim: playback.skimTime) {
            let note = renderer.viewerCopies.progressNote
            ProcessingNoticeCard(
                // Made, and the viewer is built again with it.
                name: span.name, progress: span.isCopied ? 1 : note?.name == span.name ? note?.progress : nil,
                backdrop: renderer.processingPosters.image(for: span)
            )
            .onChange(of: span.poster, initial: true) { renderer.noticeShown(span) }
        }
    }
}

/// The notice from plain values, so a snapshot can draw it.
struct ProcessingNoticeCard: View {
    let name: String
    /// How far its copy is, 0...1; nil while it waits its turn.
    let progress: Double?
    /// The clip's first frame, blurred and darkened; black without it.
    var backdrop: CGImage?

    private var percent: Int? { progress.map { Int((min(max($0, 0), 1) * 100).rounded()) } }

    private var detail: String {
        if let percent { "Making its ProRes copy for the viewer: \(percent)%" } else { "Waiting to make its ProRes copy for the viewer" }
    }

    var body: some View {
        ZStack {
            VStack(spacing: Design.Space.close) {
                // Drawn, not a ProgressView, whose ring stays dark on black.
                Group {
                    if let progress {
                        ZStack {
                            Circle().stroke(Color.white.opacity(0.25), lineWidth: 3)
                            Circle()
                                .trim(from: 0, to: min(max(progress, 0), 1))
                                .stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                    } else {
                        Image(systemName: "hourglass")
                            .font(.system(size: 16))
                            .foregroundStyle(Color.white.opacity(0.85))
                    }
                }
                .frame(width: 20, height: 20)
                Text("Still processing \(SubjectMaskProgressChip.shortened(name, to: 40))")
                    .font(Design.Typeface.bodyEmphasis)
                    .foregroundStyle(Color.white)
                Text(detail)
                    .font(Design.Typeface.label)
                    .foregroundStyle(Color.white.opacity(0.7))
                Text("It shows here once that is done.")
                    .font(Design.Typeface.label)
                    .foregroundStyle(Color.white.opacity(0.7))
            }
            .multilineTextAlignment(.center)
            .shadow(color: .black.opacity(0.6), radius: 4)
            .padding(Design.Space.group)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            // Filling the viewer, behind the words so it doesn't size
            // them: blurred, its cropped edges don't matter.
            Color.black.overlay {
                if let backdrop {
                    Image(decorative: backdrop, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                }
            }
            .clipped()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Still processing \(name)")
        .accessibilityValue(detail + ". It shows in the viewer once that is done.")
    }
}
