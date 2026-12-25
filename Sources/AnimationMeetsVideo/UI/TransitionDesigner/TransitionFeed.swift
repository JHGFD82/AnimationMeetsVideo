import CoreMedia
import Observation
import SwiftUI

/// The pictures the Transition Designer's kinds are shown on, and those
/// drawn from them: read again when the transition's place changes, and
/// drawn again when its settings do.
@MainActor @Observable
final class TransitionFeed {
    /// What the two pictures are of.
    struct Place: Equatable {
        var key: KeyframeDesignerKey
        var edge: TransitionEdge
        var span: TransitionSpan
    }

    private(set) var pair: TransitionPreview.Pair?
    /// The frame's width over its height.
    private(set) var shape: CGFloat = 16.0 / 9
    let stills = LatestWork<TransitionPreview.Request, [TransitionKind: TransitionPreview.Picture]> { TransitionPreview.stills($0) }
    let strip = LatestWork<TransitionPreview.StripRequest, TransitionPreview.Strip> { TransitionPreview.Strip($0) }

    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var edge = TransitionEdge.leading
    @ObservationIgnored private var transition: ClipTransition?
    @ObservationIgnored private var played: TransitionKind?

    /// Reads the pictures on both sides of the transition at `place`; the
    /// ones there stay until they are.
    func read(_ place: Place, of project: EditingProject, copies: ViewerCopyIndex?) {
        reading?.cancel()
        if let size = project.timeline(id: place.key.timelineID)?.frameSize, size.width > 0, size.height > 0 { shape = size.width / size.height }
        reading = Task { [weak self] in
            // A length being dragged or stepped asks for many.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let pair = await TransitionPreview.pair(at: place.edge, of: place.key.clipID, in: place.key.timelineID, of: project, copies: copies)
            guard !Task.isCancelled, let pair, let self else { return }
            show(pair, at: place.edge)
        }
    }

    func show(_ pair: TransitionPreview.Pair, at edge: TransitionEdge) {
        self.pair = pair
        self.edge = edge
        draw()
    }

    /// The transition there now, whose settings the kinds are drawn with.
    /// Its length and curve change none of them.
    func follow(_ transition: ClipTransition?) {
        guard transition?.kind != self.transition?.kind || transition?.options != self.transition?.options else { return }
        self.transition = transition
        draw()
    }

    /// Draws `kind` moving, or none.
    func play(_ kind: TransitionKind?) {
        played = kind
        drawStrip()
    }

    func stop() {
        reading?.cancel()
        reading = nil
    }

    private var request: TransitionPreview.Request? {
        guard let pair, let transition else { return nil }
        return TransitionPreview.Request(pair: pair, edge: edge, transition: transition)
    }

    private func draw() {
        guard let request else { return }
        stills.want(request)
        drawStrip()
    }

    private func drawStrip() {
        guard let request, let played else { return }
        strip.want(TransitionPreview.StripRequest(request: request, kind: played))
    }
}
