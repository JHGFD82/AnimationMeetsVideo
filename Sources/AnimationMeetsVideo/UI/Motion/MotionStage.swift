import AppKit
import CoreMedia
import QuartzCore
import SwiftUI

extension EnvironmentValues {
    /// Where the window's moves are shown; nil where there are none, as on
    /// the external display, and what would have moved is there at once.
    @Entry var motionStage: MotionStage?
}

/// Shows moves over an editor window: pictures of parts of it, turned,
/// grown or flown by Core Animation (docs/interface-motion.md). One for
/// each window, in its environment.
///
/// What moves is never the interface itself. The change is made at once,
/// under a picture of what was there before, and a picture of what it made
/// is moved into place over it. So clicks and keys go to the interface as
/// it already is, and a turn costs the same however much it shows: the
/// system's render server moves the pictures, with nothing of SwiftUI
/// drawn on the way.
///
/// Call it from an action (a click, a menu), never while SwiftUI updates:
/// taking a picture draws the window's views.
@MainActor
final class MotionStage {
    /// Whether moves are shown, asked at each; a test sets its own answer.
    var allowsMoves: () -> Bool = { Design.Motion.allowsMoves }

    /// How long a move may be there, in seconds, past the longest one: one
    /// whose change never showed mustn't leave a picture over the window.
    var longest: TimeInterval = 1.5

    /// Where a clip of the timeline shown is drawn, by its ID; set by the
    /// timeline (`TimelineView`), and nil for a clip it doesn't have.
    var clipPlace: ((UUID) -> ClipPlace?)?
    /// Where an area's clips are seen, set with it.
    var tracks: ((LayerKind) -> CGRect?)?
    /// About where a clip put at a time on a layer will be, or without one
    /// on a new layer under an area's others, set with them.
    var startPlace: ((CMTime, UUID?, LayerKind) -> ClipPlace?)?

    fileprivate weak var view: StageView?
    private(set) var moves: [StageMove] = []

    /// Whether a move can be shown now.
    var isReady: Bool { view?.window != nil && allowsMoves() }

    /// The whole window, in SwiftUI's global space.
    var window: CGRect { CGRect(origin: .zero, size: view?.window?.contentView?.bounds.size ?? .zero) }

    /// Where `other` shows in the window, in the same space; nil when none
    /// of it does, or it is in another window.
    func shownFrame(of other: NSView) -> CGRect? {
        guard let window = view?.window, other.window === window, let content = window.contentView else { return nil }
        // `visibleRect` alone goes past a view that doesn't clip.
        let shown = content.convert(other.visibleRect.intersection(other.bounds), from: other).intersection(content.bounds)
        return shown.width >= 1 && shown.height >= 1 ? Self.flipped(shown, in: content) : nil
    }

    /// The part of the window in `rect` (in SwiftUI's global space) as it is
    /// now, without the moves over it; nil where none of it is in the window.
    func picture(of rect: CGRect) -> StagePicture? {
        guard let view, let content = view.window?.contentView, let inContent = contentRect(rect, in: content) else { return nil }
        guard let rep = content.bitmapImageRepForCachingDisplay(in: inContent) else { return nil }
        // Put back before the run loop's turn ends, so it is never seen.
        let wasHidden = view.isHidden
        view.isHidden = true
        content.cacheDisplay(in: inContent, to: rep)
        view.isHidden = wasHidden
        return rep.cgImage.map { StagePicture(image: $0, frame: Self.flipped(inContent, in: content)) }
    }

    /// The part of the window in `rect` as it is now, like `picture(of:)`,
    /// but as layers that share what is already drawn (`LayerCopy`), for a
    /// part with no video or blur in it. The same for what it can't show.
    func copy(of rect: CGRect) -> StageCopy? {
        guard let view, let content = view.window?.contentView, let inContent = contentRect(rect, in: content),
              let root = content.layer
        else { return nil }
        // Scroll bars are the system's to draw, as blurs are.
        func scrollers(_ view: NSView) -> [NSView] { view is NSScroller ? [view] : view.subviews.flatMap(scrollers) }
        let left = ([view] + scrollers(content)).compactMap(\.layer)
        var copy: CALayer?
        Self.still { copy = LayerCopy.copy(of: root, in: content.convertToLayer(inContent), leavingOut: left, into: true) }
        return copy.map { StageCopy(layer: $0, frame: Self.flipped(inContent, in: content)) }
    }

    /// Starts a move shown only within `rect`, in SwiftUI's global space; nil
    /// when moves are off. It goes when it is ended, or by itself soon after
    /// it should have been.
    func begin(in rect: CGRect) -> StageMove? {
        guard isReady, let view, let layer = view.layer, let content = view.window?.contentView,
              let inContent = contentRect(rect, in: content)
        else { return nil }
        let frame = Self.flipped(inContent, in: content)
        let move = StageMove(frame: frame, scale: view.window?.backingScaleFactor ?? 2)
        Self.still {
            move.layer.frame = view.convert(inContent, from: content)
            layer.addSublayer(move.layer)
        }
        moves.append(move)
        move.onEnd = { [weak self, weak move] in
            guard let move else { return }
            self?.moves.removeAll { $0 === move }
        }
        Self.after(longest) { [weak move] in move?.end() }
        return move
    }

    /// Runs `work` once SwiftUI has shown what was just changed. A timer's
    /// turn comes after the run loop was about to wait, which is when it
    /// updates; a block on the main queue can come before.
    static func afterUpdate(_ work: @escaping @MainActor () -> Void) { after(0, work) }

    /// The same after that many updates, for a change SwiftUI goes on
    /// settling once it has shown it.
    static func afterUpdates(_ count: Int, _ work: @escaping @MainActor () -> Void) {
        afterUpdate { count > 1 ? afterUpdates(count - 1, work) : work() }
    }

    private static func after(_ seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) {
        let timer = Timer(timeInterval: seconds, repeats: false) { _ in MainActor.assumeIsolated { work() } }
        RunLoop.main.add(timer, forMode: .common)
    }

    /// Changes layers with none of Core Animation's own animations.
    static func still(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    /// `rect`, from the window's top left, in its content view, in whole
    /// points and no larger than it.
    private func contentRect(_ rect: CGRect, in content: NSView) -> CGRect? {
        guard !rect.isNull, !rect.isInfinite else { return nil }
        let shown = Self.flipped(rect, in: content).integral.intersection(content.bounds)
        return shown.width >= 1 && shown.height >= 1 ? shown : nil
    }

    /// Between SwiftUI's global space, from the top left, and `content`'s.
    private static func flipped(_ rect: CGRect, in content: NSView) -> CGRect {
        guard !content.isFlipped else { return rect }
        return CGRect(x: rect.minX, y: content.bounds.height - rect.maxY, width: rect.width, height: rect.height)
    }
}

/// A part of the window as it was.
struct StagePicture {
    let image: CGImage
    /// Where it was, in SwiftUI's global space: what was asked for, in whole
    /// points and cut to the window.
    let frame: CGRect
}

/// A part of the window as it was, in layers of its own.
struct StageCopy {
    /// As large as `frame`, for a layer that counts from the top, as a
    /// move's does.
    let layer: CALayer
    /// Where it was, as a `StagePicture`'s.
    let frame: CGRect
}

/// One move on the stage: a layer to put pictures in, cut to where the move
/// may draw.
@MainActor
final class StageMove {
    let layer = CALayer()
    /// Where it is, in SwiftUI's global space.
    let frame: CGRect
    private let scale: CGFloat
    private(set) var isEnded = false
    fileprivate var onEnd: () -> Void = {}

    fileprivate init(frame: CGRect, scale: CGFloat) {
        self.frame = frame
        self.scale = scale
        layer.masksToBounds = true
        layer.contentsScale = scale
    }

    /// A layer showing `picture`, `size` large.
    func face(_ picture: StagePicture) -> CALayer {
        let face = CALayer()
        face.contents = picture.image
        face.contentsScale = scale
        face.contentsGravity = .resize
        face.bounds = CGRect(origin: .zero, size: picture.frame.size)
        return face
    }

    /// Where `rect`, in SwiftUI's global space, is in the move's layer.
    func local(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: -frame.minX, dy: -frame.minY) }

    /// Runs `animations` together for `duration`, then `done` unless the
    /// move was ended meanwhile.
    func run(_ duration: TimeInterval, _ animations: () -> Void, then done: @escaping @MainActor () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setAnimationDuration(duration)
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isEnded else { return }
                done()
            }
        }
        animations()
        CATransaction.commit()
    }

    /// Takes the move off the window. Harmless once it is.
    func end() {
        guard !isEnded else { return }
        isEnded = true
        MotionStage.still { layer.removeFromSuperlayer() }
        onEnd()
    }
}

extension CALayer {
    /// Goes from one value of `keyPath` to another in the time of the move
    /// it runs in (`StageMove.run`), or the part of it in `during`, staying
    /// at the last.
    func glide(
        _ keyPath: String, from: Any, to: Any, during part: ClosedRange<Double> = 0...1,
        timing: CAMediaTimingFunction = Design.Motion.stageTiming
    ) {
        let whole = CATransaction.animationDuration()
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = whole * (part.upperBound - part.lowerBound)
        animation.timingFunction = timing
        // Times within a group are from its start, and it holds them to its
        // end: no animation has to be told the time it begins.
        animation.beginTime = whole * part.lowerBound
        animation.fillMode = .both
        let group = CAAnimationGroup()
        group.animations = [animation]
        group.duration = whole
        setValue(to, forKeyPath: keyPath)
        add(group, forKey: keyPath)
    }
}

/// Puts a window's stage over what it is applied to, which it takes up
/// whole. It takes no clicks, and VoiceOver doesn't see it.
struct MotionStageView: NSViewRepresentable {
    let stage: MotionStage

    func makeNSView(context: Context) -> StageView {
        let view = StageView()
        view.stage = stage
        stage.view = view
        return view
    }

    func updateNSView(_ view: StageView, context: Context) {
        view.stage = stage
        stage.view = view
    }
}

/// The view moves are drawn in: layers only.
final class StageView: NSView {
    fileprivate(set) weak var stage: MotionStage?

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }
}

extension View {
    /// Shows `stage`'s moves over this view, and hands it on to what is in it.
    func motionStage(_ stage: MotionStage) -> some View {
        environment(\.motionStage, stage)
            .overlay { MotionStageView(stage: stage).allowsHitTesting(false).accessibilityHidden(true) }
    }
}
