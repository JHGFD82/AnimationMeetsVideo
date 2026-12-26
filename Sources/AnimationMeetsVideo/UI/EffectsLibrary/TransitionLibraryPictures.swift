import Observation

/// The library's pictures of the kinds of transition, drawn from two sample
/// pictures (`TransitionSamples`) by what draws the Transition Designer's.
/// Every window shares them: they are the same in any project, and drawn
/// once, the first time the library's transitions are shown.
@MainActor @Observable
final class TransitionLibraryPictures {
    static let shared = TransitionLibraryPictures()

    let feed = TransitionFeed()
    @ObservationIgnored private var isAsked = false

    func draw() {
        guard !isAsked else { return }
        isAsked = true
        feed.follow(ClipTransition(kind: .crossDissolve, duration: ClipTransition.defaultDuration))
        Task {
            let pair = await Task.detached(priority: .userInitiated) { TransitionSamples.pair() }.value
            feed.show(pair, at: .leading)
        }
    }

    func still(_ kind: TransitionKind) -> TransitionPreview.Picture? { feed.stills.output?[kind] }

    /// `kind` moving, once asked for with `feed.play` and drawn.
    func strip(_ kind: TransitionKind) -> TransitionPreview.Strip? { feed.strip.output.flatMap { $0.kind == kind ? $0 : nil } }
}
