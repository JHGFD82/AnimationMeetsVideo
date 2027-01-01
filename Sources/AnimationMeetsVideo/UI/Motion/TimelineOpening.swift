import QuartzCore
import SwiftUI

/// Opens a nested timeline out of the clip it was gone into from, and
/// closes it back into that clip (docs/interface-motion.md, "Timelines
/// open"). One for each editor surface, told where its timeline is.
@MainActor
final class TimelineOpening {
    /// The timeline's panel, in the window.
    var frame = CGRect.null
    private var move: StageMove?

    /// Whether a timeline is opening or closing.
    var isZooming: Bool { move.map { !$0.isEnded } ?? false }

    /// Goes into the timeline `clipID` plays, by `change`, which is always
    /// done, and at once. `isShown` says afterwards whether it was let in.
    func enter(_ clipID: UUID?, on stage: MotionStage?, isShown: @escaping @MainActor () -> Bool, change: () -> Void) {
        move?.end()
        guard let stage, stage.isReady, let clip = clipID.flatMap({ stage.clipPlace?($0)?.shown }),
              let before = stage.picture(of: frame), let move = stage.begin(in: before.frame)
        else { return change() }
        self.move = move
        let cover = move.face(before)
        MotionStage.still {
            cover.frame = move.layer.bounds
            move.layer.addSublayer(cover)
        }
        change()
        // The timeline is scrolled to where it was left in an update after
        // the one that shows it.
        MotionStage.afterUpdates(2) { [weak self, weak stage] in
            guard !move.isEnded else { return }
            guard let self, isShown(), let after = stage?.picture(of: self.frame) else { return move.end() }
            let shape = ZoomShape(clip: move.local(clip), timeline: move.local(after.frame))
            let card = ZoomCard(shape, picture: after, on: move)
            move.run(Design.Motion.stageDuration) {
                card.glide(from: 0, to: 1, fading: 0...0.35)
                // Toward the clip, as the eye goes, and away.
                cover.glide(
                    "transform", from: NSValue(caTransform3D: CATransform3DIdentity),
                    to: NSValue(caTransform3D: shape.approach(in: cover.bounds))
                )
                cover.glide("opacity", from: 1.0, to: 0.0, during: 0.35...1)
            } then: {
                move.end()
            }
        }
    }

    /// Goes back out to a timeline by `change`, always done, closing the one
    /// left into the first of `clips` that is in view there, or else toward
    /// the first. With none the change is only there.
    func leave(into clips: [UUID], on stage: MotionStage?, change: () -> Void) {
        move?.end()
        guard let stage, stage.isReady, !clips.isEmpty, let before = stage.picture(of: frame),
              // Anywhere in the window: a pattern's panel is smaller than
              // the timeline its clip is in.
              let move = stage.begin(in: stage.window)
        else { return change() }
        self.move = move
        let cover = move.face(before)
        MotionStage.still {
            cover.frame = move.local(before.frame)
            move.layer.addSublayer(cover)
        }
        change()
        MotionStage.afterUpdates(2) { [weak stage] in
            guard !move.isEnded else { return }
            let places = clips.compactMap { stage?.clipPlace?($0) }
            guard let clip = places.lazy.compactMap(\.shown).first ?? places.first?.landing else { return move.end() }
            let card = ZoomCard(ZoomShape(clip: move.local(clip), timeline: move.local(before.frame)), picture: before, on: move)
            MotionStage.still { cover.removeFromSuperlayer() }
            move.run(Design.Motion.stageDuration) {
                card.glide(from: 1, to: 0, fading: 0.55...1)
            } then: {
                move.end()
            }
        }
    }
}

/// The shapes a timeline takes between its clip and its panel, both in the
/// move's layer, at `part` of the way: 0 the clip, 1 the panel. With no
/// drawing in it.
struct ZoomShape: Equatable {
    var clip: CGRect
    var timeline: CGRect

    /// How far the timeline left is drawn toward the clip at most.
    private static let reach: CGFloat = 1.25

    func frame(at part: CGFloat) -> CGRect {
        func between(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * part }
        return CGRect(
            x: between(clip.minX, timeline.minX), y: between(clip.minY, timeline.minY),
            width: between(clip.width, timeline.width), height: between(clip.height, timeline.height)
        )
    }

    /// How large the timeline's picture is, from its top left corner: always
    /// enough to fill the frame, at its own proportions.
    func scale(at part: CGFloat) -> CGFloat {
        guard timeline.width > 0, timeline.height > 0 else { return 1 }
        let least = min(1, max(clip.width / timeline.width, clip.height / timeline.height))
        return least + (1 - least) * part
    }

    /// Draws a layer of `bounds`, over the same place, closer to the clip,
    /// which stays where it is.
    func approach(in bounds: CGRect) -> CATransform3D {
        let scale = min(Self.reach, timeline.width / max(clip.width, 1))
        let away = CGPoint(x: clip.midX - bounds.midX, y: clip.midY - bounds.midY)
        return CATransform3DScale(CATransform3DMakeTranslation(away.x * (1 - scale), away.y * (1 - scale), 0), scale, scale, 1)
    }
}

/// A timeline's picture in a frame that goes between its clip and its
/// panel.
@MainActor
final class ZoomCard {
    private let shape: ZoomShape
    private let card = CALayer()
    private let picture: CALayer

    init(_ shape: ZoomShape, picture: StagePicture, on move: StageMove) {
        self.shape = shape
        self.picture = move.face(picture)
        MotionStage.still {
            card.masksToBounds = true
            card.anchorPoint = .zero
            card.cornerCurve = .continuous
            self.picture.anchorPoint = .zero
            self.picture.position = .zero
            card.addSublayer(self.picture)
            move.layer.addSublayer(card)
        }
    }

    private func position(_ part: CGFloat) -> NSValue { NSValue(point: shape.frame(at: part).origin) }
    private func bounds(_ part: CGFloat) -> NSValue { NSValue(rect: CGRect(origin: .zero, size: shape.frame(at: part).size)) }
    private func radius(_ part: CGFloat) -> CGFloat { Design.Radius.chip * (1 - part) }

    /// Goes from one part of the way to another in the time of the move it
    /// is called in, seen only from, or until, its clip end of `fading`.
    func glide(from: CGFloat, to: CGFloat, fading: ClosedRange<Double>) {
        card.glide("position", from: position(from), to: position(to))
        card.glide("bounds", from: bounds(from), to: bounds(to))
        card.glide("cornerRadius", from: radius(from), to: radius(to))
        card.glide("opacity", from: from == 0 ? 0.0 : 1.0, to: to == 0 ? 0.0 : 1.0, during: fading)
        picture.glide("transform.scale", from: shape.scale(at: from), to: shape.scale(at: to))
    }

    /// Stands `part` of the way, still.
    func stand(at part: CGFloat) {
        MotionStage.still {
            card.frame = shape.frame(at: part)
            card.cornerRadius = radius(part)
            picture.setValue(shape.scale(at: part), forKeyPath: "transform.scale")
        }
    }
}

extension Timeline {
    /// The clips playing the timeline `id`, `first` before the others when it
    /// is one of them.
    func clips(playing id: UUID, first: UUID?) -> [UUID] {
        let clips = layers.flatMap(\.clips).filter { $0.source == .timeline(id) }.map(\.id)
        guard let first, clips.contains(first) else { return clips }
        return [first] + clips.filter { $0 != first }
    }
}
