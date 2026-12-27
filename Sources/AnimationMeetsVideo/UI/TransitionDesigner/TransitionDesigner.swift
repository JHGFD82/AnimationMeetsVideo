import CoreMedia
import SwiftUI

/// The Transition Designer (docs/transition-designer.md): a card along the
/// bottom of the editor, under the viewer it leaves working, for one
/// transition of a clip. Along the top, Play and a loop, which of the
/// clip's transitions it is on, and a loop of that; below, every kind
/// drawn from the two pictures it goes between (`TransitionKindGallery`),
/// its curve along the timeline (`TransitionCurveChart`), and its length, its place on the cut
/// and its kind's own settings. A kind that opens or zooms from somewhere
/// has that point to drag on the viewer's picture (`PointHandleOverlay`).
struct TransitionDesigner: View {
    let hud: KeyframeGraphHUDs
    let key: KeyframeDesignerKey
    let canvas: ViewerCanvasState
    /// Nil in a picture of the designer.
    var session: KeyframeDesignSession?
    /// What the kinds are drawn from, given in place of the timeline's
    /// own pictures.
    var pictures: TransitionPreview.Pair?
    var sceneTracks: () -> [UUID: ChangeScoreTrack] = { [:] }

    private static let kindsWidth: CGFloat = 236

    @State private var feed = TransitionFeed()
    @State private var centering = DesignerDrag()

    private var clip: TimelineClip? { hud.project.clipAndLayer(key.clipID, in: key.timelineID)?.clip }

    /// The end whose transition it is on: the one it was turned to, or the
    /// other once that is gone.
    private func edge(of clip: TimelineClip) -> TransitionEdge? { clip.designedTransition(picked: hud.transitionDesign?.edge) }

    var body: some View {
        let project = hud.project, clip = clip, edge = clip.flatMap { self.edge(of: $0) }
        VStack(spacing: 0) {
            if let clip, let edge, let transition = clip.transition(at: edge), let span = project.transitionSpan(at: edge, of: key.clipID, in: key.timelineID) {
                EffectDesignerBar(hud: hud, tone: .transitionDesigner, key: key, session: session, showsTime: false) { controls(clip, edge, span) }
                HStack(spacing: 0) {
                    TransitionKindGallery(hud: hud, key: key, edge: edge, transition: transition, feed: feed)
                        // Two of its pictures across: the rest is time's.
                        .frame(width: Self.kindsWidth)
                        .frame(maxHeight: .infinity)
                    Groove(axis: .vertical)
                    TransitionCurveChart(hud: hud, key: key, edge: edge)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Groove(axis: .vertical)
                    TransitionSettings(hud: hud, key: key, edge: edge, transition: transition, sceneTracks: sceneTracks)
                        .frame(width: 270)
                        .frame(maxHeight: .infinity)
                }
                .onChange(of: TransitionFeed.Place(key: key, edge: edge, span: span), initial: true) { _, place in
                    if let pictures { feed.show(pictures, at: place.edge) } else { feed.read(place, of: hud.project, copies: canvas.copies()) }
                }
                .onChange(of: transition, initial: true) { _, transition in feed.follow(transition) }
                .onChange(of: transition.kind.settings.contains(.center), initial: true) { _, hasCenter in
                    canvas.pointHandle = hasCenter ? centerHandle : nil
                }
            } else {
                EffectDesignerBar(hud: hud, tone: .transitionDesigner, key: key, session: session) { EmptyView() }
                Text("This transition is no longer on the clip.")
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textTertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onAppear { canvas.pointHandle = nil }
            }
        }
        .background(Design.Surface.base.color)
        .toolEdge(.transitionDesigner)
        .onDisappear {
            feed.stop()
            centering.drop(hud)
            canvas.pointHandle = nil
        }
    }

    // MARK: The bar

    @ViewBuilder private func controls(_ clip: TimelineClip, _ edge: TransitionEdge, _ span: TransitionSpan) -> some View {
        let edges = clip.transitions.filter { !$0.transition.kind.isAudio }
        if edges.count > 1 {
            PanelSegmentedPicker(
                name: "Transition",
                segments: edges.map { PanelSegment(value: $0.edge, glyph: .text($0.edge == .leading ? "At Start" : "At End"), name: "\($0.transition.kind.name) at the \($0.edge == .leading ? "start" : "end")") },
                selection: edge
            ) { hud.openTransitionDesigner(key, edge: $0) }
        } else {
            Text(span.cut != nil ? "Joining two clips" : edge == .leading ? "At the clip\u{2019}s start" : "At the clip\u{2019}s end")
                .foregroundStyle(Design.textSecondary)
        }
        Button("Loop Transition") {
            let beside = CMTime(seconds: TransitionCurveChart.beside, preferredTimescale: 600)
            hud.loop(from: CMTimeSubtract(span.start, beside), to: CMTimeAdd(span.end, beside), over: key, pastClip: true)
        }
        .help("Loop the transition with half a second before and after it")
    }

    // MARK: The center

    /// The center of the transition there when it is dragged, not when this
    /// was made.
    private var centerHandle: ViewerCanvasState.PointHandle {
        let hud = hud, key = key, centering = centering
        func shown(_ project: EditingProject) -> ClipTransition? {
            guard let clip = project.clipAndLayer(key.clipID, in: key.timelineID)?.clip,
                  let edge = clip.designedTransition(picked: hud.transitionDesign?.edge), let transition = clip.transition(at: edge)
            else { return nil }
            return transition.kind.settings.contains(.center) ? transition : nil
        }
        func change(to center: CGPoint) -> (inout EditingProject) -> Void {
            let picked = hud.transitionDesign?.edge
            return { project in
                project.editClip(key.clipID, in: key.timelineID) { clip in
                    guard let edge = clip.designedTransition(picked: picked), var transition = clip.transition(at: edge) else { return }
                    transition.options.center = center
                    transition.options = transition.options.clamped
                    clip.setTransition(transition, at: edge)
                }
            }
        }
        return ViewerCanvasState.PointHandle(
            name: "Center",
            at: { shown(centering.project ?? hud.project)?.options.center },
            drag: { centering.step(hud, key, change(to: $0)) },
            end: { centering.end(hud) },
            set: { hud.onEdit(change(to: $0)) }
        )
    }
}
