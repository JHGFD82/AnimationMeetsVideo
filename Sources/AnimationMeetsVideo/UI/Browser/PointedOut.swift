import AppKit
import QuartzCore
import SwiftUI

/// The clip, scene or pattern the Assets tab points out: the one Show in
/// Assets went to, picked in the scene splitter, or a freeze frame just
/// made. Its thumbnail wiggles, so the list goes to it at once instead of
/// scrolling there, which drew every clip on the way. See docs/browser.md,
/// "Show in Assets".
@MainActor
@Observable
final class PointedOut {
    struct Pointing: Equatable {
        var item: AnyHashable
        var count: Int
        var at: Date
    }

    private(set) var current: Pointing?
    @ObservationIgnored private var count = 0

    /// How long after it was pointed out a thumbnail still wiggles as it is
    /// drawn: the list may have to go to it first.
    private static let lifetime: TimeInterval = 2

    func point(at item: AnyHashable) {
        count += 1
        current = Pointing(item: item, count: count, at: Date())
    }

    /// How `item` is pointed out now; nil if it isn't, or was long ago.
    func pointing(at item: AnyHashable) -> Pointing? {
        guard let current, current.item == item, Date().timeIntervalSince(current.at) < Self.lifetime else { return nil }
        return current
    }

    func ended(_ pointing: Pointing) {
        if current == pointing { current = nil }
    }
}

extension View {
    /// Wiggles this thumbnail when `item` is pointed out.
    func pointedOut(_ item: some Hashable) -> some View {
        overlay { PointedOutMark(item: AnyHashable(item)) }
    }
}

/// A view of its own, so that pointing a clip out draws no thumbnails again.
private struct PointedOutMark: View {
    let item: AnyHashable
    @Environment(PointedOut.self) private var pointedOut: PointedOut?

    var body: some View {
        if let pointing = pointedOut?.pointing(at: item) {
            Wiggle(pointing: pointing) { pointedOut?.ended(pointing) }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// Lifts what is drawn under it off the list once and wiggles it, four times
/// its size, over the whole window: a picture of it, as Core Animation, so
/// the main thread draws it once and not each frame. It was a small turn in
/// its place before, easy to miss in a list of thumbnails. With Reduce
/// Motion, its rim lights up instead.
struct Wiggle: NSViewRepresentable {
    let pointing: PointedOut.Pointing
    let onEnd: () -> Void

    /// In seconds.
    nonisolated static let duration = 1.05
    /// How long it takes from one side to the other.
    nonisolated static let swing = 0.06
    /// How large it is held.
    nonisolated static let scale: CGFloat = 4
    /// Room left to the window's edges, as it is drawn largest.
    nonisolated static let margin: CGFloat = 12

    /// The furthest it turns, in radians: less for a wide filmstrip, whose
    /// ends would sweep over half the window.
    nonisolated static func angle(width: CGFloat) -> CGFloat { min(0.14, 11 / max(width / 2, 1)) }

    /// Its turns, from side to side, dying down over the last third.
    nonisolated static func turns(angle: CGFloat) -> [CGFloat] {
        let count = Int((duration / swing).rounded())
        return (0...count).map { index in
            let along = CGFloat(index) / CGFloat(count)
            let strength = min(1, (1 - along) * 3)
            return index == 0 ? 0 : (index.isMultiple(of: 2) ? angle : -angle) * strength
        }
    }

    /// How large, and with its middle where, `rect` is held in a window of
    /// `size`: moved in from the window's edges, and no larger than fits.
    nonisolated static func lifted(_ rect: CGRect, in size: CGSize) -> (scale: CGFloat, middle: CGPoint) {
        let room = CGSize(width: size.width - 2 * margin, height: size.height - 2 * margin)
        let scale = max(1, min(Self.scale, room.width / max(rect.width, 1), room.height / max(rect.height, 1)))
        func held(_ middle: CGFloat, _ length: CGFloat, in whole: CGFloat) -> CGFloat {
            let half = length * scale / 2 + margin
            return half * 2 > whole ? whole / 2 : middle.clamped(between: half, and: whole - half)
        }
        return (scale, CGPoint(x: held(rect.midX, rect.width, in: size.width), y: held(rect.midY, rect.height, in: size.height)))
    }

    func makeNSView(context: Context) -> WiggleView { WiggleView() }

    func updateNSView(_ view: WiggleView, context: Context) {
        view.onEnd = onEnd
        view.run(pointing.count)
    }

    static func dismantleNSView(_ view: WiggleView, coordinator: ()) { view.stop() }

    final class WiggleView: NSView {
        var onEnd: () -> Void = {}
        private var run = 0
        private var waits = false
        private let rim = ConfirmFlash.FlashView()
        /// Its picture while it is off the list: over everything in the
        /// window, in the content's own layer, since the list clips what is
        /// drawn in it. A layer rather than a view: it takes no clicks, and
        /// is there at once, where a view's comes with the window's next
        /// drawing and an animation given to it before is over at once.
        private(set) var lifted: CALayer?
        private var retaking: Task<Void, Never>?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.masksToBounds = false
            addSubview(rim)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        /// Clicks go to the clip under it.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        /// Whether it is moving now.
        var isWiggling: Bool { lifted?.animation(forKey: "wiggle") != nil }

        func run(_ count: Int) {
            guard count != run else { return }
            run = count
            waits = true
            beginIfReady()
        }

        /// Gone from the list: so is its picture.
        func stop() {
            retaking?.cancel()
            lifted?.removeFromSuperlayer()
            lifted = nil
        }

        override func layout() {
            super.layout()
            beginIfReady()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { stop() } else { beginIfReady() }
        }

        private func beginIfReady() {
            guard waits, window != nil, bounds.width > 1, bounds.height > 1 else { return }
            waits = false
            let count = run
            if Design.Motion.isReduced {
                rim.frame = bounds
                rim.configure(color: NSColor(Design.accent), cornerRadius: Design.Radius.chip, lineWidth: 2)
                CATransaction.begin()
                CATransaction.setCompletionBlock { [weak self] in self?.ended(count) }
                rim.flash(duration: Wiggle.duration)
                CATransaction.commit()
                return
            }
            // On the next turn: this is called as the list is laid out, when
            // the thumbnail under it may not be drawn yet.
            retaking?.cancel()
            retaking = Task { [weak self] in
                await Task.yield()
                guard let self, self.lift(count) else { return }
                self.wiggle(count)
                // Its frames may still be read from the disk.
                for _ in 0..<6 {
                    try? await Task.sleep(for: .milliseconds(80))
                    guard !Task.isCancelled, self.isWiggling else { return }
                    self.takePicture()
                }
            }
        }

        /// Puts its picture over the window, in its place; false when there
        /// is none, which ends it.
        private func lift(_ count: Int) -> Bool {
            guard count == run else { return false }
            if let ground = window?.contentView?.layer {
                let picture = lifted ?? CALayer()
                picture.zPosition = 1000
                picture.shadowOpacity = 0.6
                picture.shadowRadius = 5
                picture.shadowOffset = .zero
                ground.addSublayer(picture)
                lifted = picture
                if takePicture() { return true }
            }
            ended(count)
            return false
        }

        private func wiggle(_ count: Int) {
            guard count == run, let lifted, let content = window?.contentView else { return }
            let rect = content.convertToLayer(convert(bounds, to: content)), held = Wiggle.lifted(rect, in: content.bounds.size)
            let turn = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            turn.values = Wiggle.turns(angle: Wiggle.angle(width: bounds.width))
            turn.calculationMode = .cubic
            let times: [NSNumber] = [0, 0.16, 0.8, 1]
            let ease = CAMediaTimingFunction(name: .easeInEaseOut)
            let grow = CAKeyframeAnimation(keyPath: "transform.scale")
            grow.values = [1, held.scale, held.scale, 1]
            let move = CAKeyframeAnimation(keyPath: "position")
            let home = CGPoint(x: rect.midX, y: rect.midY)
            move.values = [home, held.middle, held.middle, home]
            for lift in [grow, move] {
                lift.keyTimes = times
                lift.timingFunctions = [ease, ease, ease]
            }
            let wiggle = CAAnimationGroup()
            wiggle.animations = [turn, grow, move]
            wiggle.duration = Wiggle.duration
            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self] in self?.ended(count) }
            lifted.add(wiggle, forKey: "wiggle")
            CATransaction.commit()
        }

        /// Shows the thumbnail as it is drawn now; false when it can't be.
        @discardableResult
        private func takePicture() -> Bool {
            guard let lifted, let content = window?.contentView else { return false }
            let source = enclosingScrollView?.documentView ?? content, rect = convert(bounds, to: source)
            guard let rep = source.bitmapImageRepForCachingDisplay(in: rect) else { return false }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            // Not of itself, where the list doesn't scroll.
            lifted.isHidden = true
            source.cacheDisplay(in: rect, to: rep)
            lifted.isHidden = false
            let place = content.convertToLayer(convert(bounds, to: content))
            // Its frame isn't its own while it is turned.
            lifted.bounds = CGRect(origin: .zero, size: bounds.size)
            lifted.position = CGPoint(x: place.midX, y: place.midY)
            lifted.contents = rep.cgImage
            lifted.contentsScale = window?.backingScaleFactor ?? 2
            return true
        }

        private func ended(_ count: Int) {
            // Pointed out again meanwhile: that one ends it.
            guard count == run else { return }
            stop()
            onEnd()
        }
    }
}
