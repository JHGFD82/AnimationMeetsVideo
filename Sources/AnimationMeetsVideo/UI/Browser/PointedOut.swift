import AppKit
import QuartzCore
import SwiftUI

/// The clip, scene or pattern the Assets tab points out: the one Show in
/// Assets went to, or picked in the scene splitter. Its thumbnail wiggles
/// where it is, so the list goes to it at once instead of scrolling there,
/// which drew every clip on the way. See docs/browser.md, "Show in Assets".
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

/// Wiggles what is drawn under it once, as Core Animation: a picture of it
/// turns a little to each side, over a plain cover, so the main thread draws
/// it once and not each frame. With Reduce Motion, its rim lights up instead.
struct Wiggle: NSViewRepresentable {
    let pointing: PointedOut.Pointing
    let onEnd: () -> Void

    /// In seconds.
    nonisolated static let duration = 0.55

    /// The furthest it turns, in radians: so far that the ends of a wide
    /// filmstrip move no more than those of one thumbnail.
    nonisolated static func angle(width: CGFloat) -> CGFloat { min(0.08, 3.5 / max(width / 2, 1)) }

    func makeNSView(context: Context) -> WiggleView { WiggleView() }

    func updateNSView(_ view: WiggleView, context: Context) {
        view.onEnd = onEnd
        view.run(pointing.count)
    }

    final class WiggleView: NSView {
        var onEnd: () -> Void = {}
        private var run = 0
        private var waits = false
        private let cover = CALayer(), picture = CALayer()
        private let rim = ConfirmFlash.FlashView()
        private var retaking: Task<Void, Never>?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.masksToBounds = false
            cover.backgroundColor = NSColor(Design.Surface.sunken.color).cgColor
            picture.shadowOpacity = 0.5
            picture.shadowRadius = 4
            picture.shadowOffset = .zero
            for layer in [cover, picture] {
                layer.isHidden = true
                self.layer?.addSublayer(layer)
            }
            addSubview(rim)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        /// Clicks go to the clip under it.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        /// Whether it is moving now.
        var isWiggling: Bool { picture.animation(forKey: "wiggle") != nil }

        func run(_ count: Int) {
            guard count != run else { return }
            run = count
            waits = true
            beginIfReady()
        }

        override func layout() {
            super.layout()
            beginIfReady()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { retaking?.cancel() } else { beginIfReady() }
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
                self?.wiggle(count)
                // Its frames may still be read from the disk.
                for _ in 0..<3 {
                    try? await Task.sleep(for: .milliseconds(100))
                    guard !Task.isCancelled, let self, self.isWiggling else { return }
                    self.takePicture()
                }
            }
        }

        private func wiggle(_ count: Int) {
            guard window != nil, count == run, takePicture() else { return ended(count) }
            let angle = Wiggle.angle(width: bounds.width)
            let turn = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            turn.values = [0, -angle, angle, -angle * 0.8, angle * 0.5, 0]
            let lift = CAKeyframeAnimation(keyPath: "transform.scale")
            let raised = 1 + min(0.06, 8 / max(bounds.width, 1))
            lift.values = [1, raised, raised, 1]
            lift.keyTimes = [0, 0.2, 0.75, 1]
            let wiggle = CAAnimationGroup()
            wiggle.animations = [turn, lift]
            wiggle.duration = Wiggle.duration
            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self] in self?.ended(count) }
            picture.add(wiggle, forKey: "wiggle")
            CATransaction.commit()
        }

        /// Shows the thumbnail as it is drawn now; false when it can't be.
        @discardableResult
        private func takePicture() -> Bool {
            guard let source = enclosingScrollView?.documentView ?? window?.contentView else { return false }
            let rect = convert(bounds, to: source)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            // Not of itself.
            cover.isHidden = true
            picture.isHidden = true
            guard let rep = source.bitmapImageRepForCachingDisplay(in: rect) else { return false }
            source.cacheDisplay(in: rect, to: rep)
            cover.frame = bounds
            // Its frame isn't its own while it is turned.
            picture.bounds = CGRect(origin: .zero, size: bounds.size)
            picture.position = CGPoint(x: bounds.midX, y: bounds.midY)
            picture.contents = rep.cgImage
            picture.contentsScale = window?.backingScaleFactor ?? 2
            cover.isHidden = false
            picture.isHidden = false
            return true
        }

        private func ended(_ count: Int) {
            // Pointed out again meanwhile: that one ends it.
            guard count == run else { return }
            retaking?.cancel()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            cover.isHidden = true
            picture.isHidden = true
            picture.contents = nil
            CATransaction.commit()
            onEnd()
        }
    }
}
