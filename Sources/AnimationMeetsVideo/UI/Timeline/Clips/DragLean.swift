import Foundation

/// How a drag the system draws leans (`ClipLean`), from where its pointer
/// has been. SwiftUI says how fast its own drags go and animates between
/// one lean and the next; here both are worked out.
@MainActor
final class DragLean {
    /// How it leans now, in whole degrees.
    private(set) var degrees = 0.0
    private let changed: (Double) -> Void

    /// On its way to `target`, before it is rounded.
    private var exact = 0.0
    private var target = 0.0
    private var velocity = 0.0
    private var last: (x: CGFloat, time: TimeInterval)?
    private var timer: Timer?

    /// How long the pointer is still before the clip stands up.
    private static let rest: TimeInterval = 0.08
    /// Events closer together than this say too little of the speed.
    private static let least: TimeInterval = 0.004

    /// `changed` is called with each new lean.
    init(changed: @escaping (Double) -> Void) { self.changed = changed }

    /// The pointer is at `x` at `time`, in seconds.
    func moved(toX x: CGFloat, at time: TimeInterval) {
        guard let last else { return self.last = (x, time) }
        let passed = time - last.time
        guard passed >= Self.least else { return }
        let speed = passed < Self.rest ? Double(x - last.x) / passed : 0
        velocity += (speed - velocity) * 0.5
        self.last = (x, time)
        target = ClipLean.isOn() ? ClipLean.degrees(velocity: velocity) : 0
        if target != exact, timer == nil { follow() }
    }

    /// A sixtieth of a second's way on at `time`. False once it stands
    /// upright and is to stay so.
    @discardableResult
    func step(at time: TimeInterval) -> Bool {
        if let last, time - last.time > Self.rest { (velocity, target) = (0, 0) }
        exact += (target - exact) * 0.3
        if abs(target - exact) < 0.25 { exact = target }
        show(exact.rounded())
        return exact != 0 || target != 0
    }

    /// The drag is over.
    func end() {
        timer?.invalidate()
        timer = nil
        (exact, target, velocity, last) = (0, 0, 0, nil)
        show(0)
    }

    private func show(_ new: Double) {
        guard new != degrees else { return }
        degrees = new
        changed(new)
    }

    private func follow() {
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] timer in
            let goesOn = MainActor.assumeIsolated { self?.tick() ?? false }
            if !goesOn { timer.invalidate() }
        }
        // A drag's events run the loop in a mode of their own.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() -> Bool {
        guard timer != nil, step(at: ProcessInfo.processInfo.systemUptime) else {
            timer = nil
            return false
        }
        return true
    }
}
