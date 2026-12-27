import AppKit
import SwiftUI

/// The well with the color of a gradient's picked stop. It is AppKit's own
/// rather than SwiftUI's so that a double-click on a stop can open the color
/// panel on it (`opens`), as a click on the well does. While the panel is
/// on it, the panel goes along to whichever stop is picked next.
struct GradientStopWell: NSViewRepresentable {
    let name: String
    let color: CGColor
    /// Goes up to open the color panel.
    let opens: Int
    let onChange: (CGColor) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(opens: opens) }

    func makeNSView(context: Context) -> NSColorWell {
        let well = NSColorWell(style: .default)
        well.supportsAlpha = true
        well.isContinuous = true
        well.target = context.coordinator
        well.action = #selector(Coordinator.changed(_:))
        updateNSView(well, context: context)
        return well
    }

    func updateNSView(_ well: NSColorWell, context: Context) {
        let coordinator = context.coordinator
        coordinator.onChange = onChange
        coordinator.shown = color
        well.isEnabled = context.environment.isEnabled
        well.setAccessibilityLabel(name)
        if !Coordinator.isSame(well.color.cgColor, color), let shown = NSColor(cgColor: color) {
            // Set on a well the panel is on, it sets the panel's too, which
            // may say so as if it had been picked there.
            coordinator.isSetting = true
            well.color = shown
            coordinator.isSetting = false
        }
        guard coordinator.opens != opens else { return }
        coordinator.opens = opens
        guard well.isEnabled else { return }
        // Not while SwiftUI is updating its views.
        DispatchQueue.main.async { [weak well] in
            guard let well, well.window != nil else { return }
            well.activate(true)
            NSColorPanel.shared.orderFront(nil)
        }
    }

    static func dismantleNSView(_ well: NSColorWell, coordinator: Coordinator) {
        well.target = nil
        well.deactivate()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSColorWell, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 38, height: proposal.height ?? 22)
    }

    @MainActor
    final class Coordinator: NSObject {
        var opens: Int
        var shown: CGColor?
        var isSetting = false
        var onChange: ((CGColor) -> Void)?

        init(opens: Int) { self.opens = opens }

        @objc func changed(_ well: NSColorWell) {
            let picked = well.color.cgColor
            guard !isSetting, !Self.isSame(picked, shown) else { return }
            onChange?(picked)
        }

        /// Whether two colors are the same but for rounding.
        static func isSame(_ a: CGColor, _ b: CGColor?) -> Bool {
            guard let b, let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let a = a.converted(to: space, intent: .defaultIntent, options: nil)?.components,
                  let b = b.converted(to: space, intent: .defaultIntent, options: nil)?.components, a.count == b.count
            else { return false }
            return zip(a, b).allSatisfy { abs($0 - $1) < 0.0005 }
        }
    }
}
