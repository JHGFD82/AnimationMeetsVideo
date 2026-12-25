import CoreMedia
import SwiftUI

// The row of an effect with a tone graph: Levels' sliders (`LevelsGraph`),
// or a graph of tones (`ToneGraph`), across the whole panel, its keyframe
// lanes too, over the histogram of the picture that reaches the effect.
extension EffectsPanel {
    func toneGraphRow(_ effect: Effect, _ graph: EffectPackage.Graph, _ c: RowContext, effectDimmed: Bool) -> some View {
        let clip = c.clip
        return PlayheadReader(playhead: playhead) { _ in
            let time = c.sourceNow(animated: true)
            HistogramReader(request: histogramRequest(effect, c), read: { await readHistogram(effect, c, $0) }) { histogram in
                Group {
                    if graph.levels.isEmpty {
                        ToneGraph(effect: effect, time: time, isDimmed: effectDimmed, histogram: histogram) { kind, change in
                            editEffect(effect.id, in: clip) { $0.changeControl(kind, change) }
                        }
                    } else {
                        LevelsGraph(
                            effect: effect, levels: graph.levels, time: time, isDimmed: effectDimmed, histogram: histogram,
                            channel: Binding(get: { state.shownChannel(of: effect.id) }, set: { state.show(channel: $0, of: effect.id) })
                        ) { kind, change in
                            editEffect(effect.id, in: clip) { $0.changeListedControl(kind, change) }
                        }
                    }
                }
                .padding(.horizontal, Design.Space.step)
                .padding(.vertical, Design.Space.close)
            }
        }
        .modifier(AcrossLanes(id: effect.id))
    }

    /// What the picture that reaches an effect is made of, which is read
    /// again when any of it changes: the clip with what is above the
    /// effect, and for an adjustment the layers it may reach.
    struct HistogramRequest: Equatable {
        var clip: TimelineClip
        var below: [TimelineLayer]
        var time: CMTime
        var space: ProjectColorSpace
    }

    private func histogramRequest(_ effect: Effect, _ c: RowContext) -> HistogramRequest? {
        guard let at = c.clip.effects.firstIndex(id: effect.id) else { return nil }
        var clip = c.clip
        clip.effects = Array(clip.effects[..<at])
        clip.audioEffects = []
        return HistogramRequest(
            clip: clip, below: clip.source == .adjustment ? c.timeline.layers : [], time: c.frameTime(animated: true), space: c.timeline.colorSpace
        )
    }

    private func readHistogram(_ effect: Effect, _ c: RowContext, _ request: HistogramRequest) async -> ToneHistogram? {
        guard let picture = MaskPicture(before: effect.id, ofClip: c.clip.id, in: timelineID, of: project, copies: renderer?.viewerCopies.index),
              let image = await picture.image(at: request.time) else { return nil }
        return await Task.detached(priority: .userInitiated) { ToneHistogram(ColorSample(image), in: request.space) }.value
    }
}

/// Shows `content` with the histogram of a picture, read once `request` has
/// rested; the last one stays until the next is there.
private struct HistogramReader<Content: View>: View {
    let request: EffectsPanel.HistogramRequest?
    let read: @MainActor (EffectsPanel.HistogramRequest) async -> ToneHistogram?
    @ViewBuilder let content: (ToneHistogram?) -> Content

    @State private var histogram: ToneHistogram?

    var body: some View {
        content(histogram)
            .task(id: request) {
                guard let request else { return }
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
                let made = await read(request)
                if !Task.isCancelled { histogram = made }
            }
    }
}
