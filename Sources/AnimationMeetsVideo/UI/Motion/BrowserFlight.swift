import AppKit
import QuartzCore

/// Flies the picture of what was added from the browser to its clip on the
/// timeline (docs/interface-motion.md, "Clips fly"): added from its menu or
/// with E, it lands on a new layer that may be anywhere.
@MainActor
enum BrowserFlight {
    /// Adds by `change`, always done and at once, which gives the clip it
    /// made, or the first of several. `item` is what was added as the
    /// browser lists it (`FilmstripMouseView.item`): with no strip of it in
    /// view, nothing flies.
    static func fly(from item: AnyHashable?, on stage: MotionStage?, change: () -> UUID?) {
        guard let stage, stage.isReady, let item, let start = StripPointer.shared.frame(of: item, on: stage),
              let picture = stage.picture(of: start)
        else { _ = change(); return }
        guard let clipID = change() else { return }
        // The timeline lays out the new layer, then scrolls to the clip.
        MotionStage.afterUpdates(2) { [weak stage] in
            guard let stage, let landing = stage.clipPlace?(clipID)?.landing, let move = stage.begin(in: stage.window) else { return }
            let card = FlightCard(picture, to: move.local(landing), on: move)
            move.run(Design.Motion.stageDuration) { card.glide() } then: { move.end() }
        }
    }
}

/// A strip's picture on its way to a clip.
@MainActor
final class FlightCard {
    private let card: CALayer
    private let start: CGRect
    private let end: CGRect

    init(_ picture: StagePicture, to end: CGRect, on move: StageMove) {
        card = move.face(picture)
        start = move.local(picture.frame)
        self.end = end
        MotionStage.still {
            // A strip is longer and lower than most clips: it is cut to the
            // clip's shape rather than squeezed into it.
            card.contentsGravity = .resizeAspectFill
            card.masksToBounds = true
            card.cornerRadius = Design.Radius.chip
            card.cornerCurve = .continuous
            card.borderWidth = 1
            card.borderColor = CGColor(gray: 1, alpha: 0.5)
            card.frame = start
            move.layer.addSublayer(card)
        }
    }

    /// From the strip to the clip in the time of the move it is called in,
    /// seen through as it lands, since the clip is there already.
    func glide() {
        func middle(_ rect: CGRect) -> NSValue { NSValue(point: CGPoint(x: rect.midX, y: rect.midY)) }
        func size(_ rect: CGRect) -> NSValue { NSValue(rect: CGRect(origin: .zero, size: rect.size)) }
        card.glide("position", from: middle(start), to: middle(end))
        card.glide("bounds", from: size(start), to: size(end))
        card.glide("opacity", from: 1.0, to: 0.0, during: 0.6...1)
    }

    /// Stands at `part` of the way, still.
    func stand(at part: CGFloat) {
        func between(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * part }
        MotionStage.still {
            card.frame = CGRect(
                x: between(start.minX, end.minX), y: between(start.minY, end.minY),
                width: between(start.width, end.width), height: between(start.height, end.height)
            )
        }
    }
}
