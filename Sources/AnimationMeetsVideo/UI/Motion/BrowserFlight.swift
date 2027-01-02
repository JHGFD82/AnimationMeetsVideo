import AppKit
import QuartzCore
import SwiftUI

/// What flies for something added: a thumbnail of it that is made already,
/// or without one (sound, a timeline) a card of its clips' tone. Never the
/// window drawn again, which takes too long to come before the move.
struct FlightPicture {
    var image: CGImage?
    var tone: Color

    /// `strip`'s own first picture, as large as the strip is high.
    func start(in strip: CGRect) -> CGRect {
        let shape = image.map { CGFloat($0.width) / CGFloat(max(1, $0.height)) } ?? 16.0 / 9
        return CGRect(x: strip.minX, y: strip.minY, width: min(strip.width, strip.height * shape), height: strip.height)
    }
}

/// Flies what was added from the browser to its clip on the timeline
/// (docs/interface-motion.md, "Clips fly"): added from its menu or with E,
/// it lands away from the pointer, and maybe on a new layer.
@MainActor
enum BrowserFlight {
    /// Adds by `change`, always done and at once, which gives the clip it
    /// made, or the first of several. `item` is what was added as the
    /// browser lists it (`FilmstripMouseView.item`): with no strip of it in
    /// view, nothing flies.
    ///
    /// It sets off before the change, toward `heading`, about where the
    /// clip will be, in SwiftUI's global space: the edit and the redraw
    /// after it hold the main thread, and the system moves the card
    /// meanwhile. Once the timeline has the clip it is steered to it.
    static func fly(
        _ picture: @autoclosure () -> FlightPicture, from item: AnyHashable?, on stage: MotionStage?,
        toward heading: (MotionStage) -> CGRect?, change: () -> UUID?
    ) {
        guard let stage, stage.isReady, let item, let strip = StripPointer.shared.frame(of: item, on: stage),
              let move = stage.begin(in: stage.window)
        else { _ = change(); return }
        let picture = picture()
        let card = FlightCard(picture, from: move.local(picture.start(in: strip)), on: move)
        card.setOff(toward: heading(stage).map { move.local($0) })
        // Now, and not once this turn of the run loop ends, after the edit.
        CATransaction.flush()
        guard let clipID = change() else { return move.end() }
        // The timeline lays out the clip, then scrolls to it.
        MotionStage.afterUpdates(2) { [weak stage] in
            guard let landing = stage?.clipPlace?(clipID)?.landing else { return move.end() }
            card.land(at: move.local(landing))
        }
    }

    /// About where a clip at the start of a new top layer will be, in the
    /// part of its area clips are seen in (`MotionStage.tracks`).
    static func newLayer(in tracks: CGRect) -> CGRect {
        CGRect(
            x: tracks.minX, y: tracks.minY,
            width: min(ClipPlace.guess.width, tracks.width), height: min(ClipPlace.guess.height, tracks.height)
        )
    }
}

/// What was added, on its way to its clip.
@MainActor
final class FlightCard {
    private let card = CALayer()
    private let move: StageMove
    private let start: CGRect

    /// At `start`, in the move's layer.
    init(_ picture: FlightPicture, from start: CGRect, on move: StageMove) {
        self.move = move
        self.start = start
        MotionStage.still {
            card.contents = picture.image
            card.backgroundColor = NSColor(picture.tone).cgColor
            // Cut to the shape it takes on the way rather than squeezed.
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

    /// Off toward `place`, as far as that is known; only picked up without.
    func setOff(toward place: CGRect?) {
        let place = place ?? start.insetBy(dx: -start.width * 0.06, dy: -start.height * 0.06)
        move.run(Design.Motion.stageDuration) { glide(from: start, to: place) } then: {}
    }

    /// From wherever it has got to, to `end`, where it is taken away: seen
    /// through as it lands, since the clip is there already.
    func land(at end: CGRect) {
        guard !move.isEnded else { return }
        let now = (card.presentation() ?? card).frame
        func far(_ rect: CGRect) -> CGFloat { hypot(rect.midX - end.midX, rect.midY - end.midY) }
        let left = far(now) / max(1, far(start))
        move.run(Design.Motion.stageDuration * Double(left.clamped(between: 0.5, and: 1))) {
            glide(from: now, to: end)
            card.glide("opacity", from: 1.0, to: 0.0, during: 0.5...1)
        } then: { [move] in move.end() }
    }

    private func glide(from: CGRect, to: CGRect) {
        func middle(_ rect: CGRect) -> NSValue { NSValue(point: CGPoint(x: rect.midX, y: rect.midY)) }
        func size(_ rect: CGRect) -> NSValue { NSValue(rect: CGRect(origin: .zero, size: rect.size)) }
        card.glide("position", from: middle(from), to: middle(to))
        card.glide("bounds", from: size(from), to: size(to))
    }

    /// Stands at `part` of the way to `end`, still.
    func stand(at part: CGFloat, to end: CGRect) {
        func between(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * part }
        MotionStage.still {
            card.frame = CGRect(
                x: between(start.minX, end.minX), y: between(start.minY, end.minY),
                width: between(start.width, end.width), height: between(start.height, end.height)
            )
        }
    }
}
