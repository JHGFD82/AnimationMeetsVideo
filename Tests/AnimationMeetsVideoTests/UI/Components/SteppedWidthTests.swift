import AppKit
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// Controls collected into fewer where they don't fit (`SteppedWidth`).
@MainActor
struct SteppedWidthTests {
    @MainActor @Observable
    final class Model {
        /// How wide the widest step is.
        var width: CGFloat = 50
        var shown: Int?
    }

    private struct Host: View {
        let model: Model
        /// What the width becomes as the view appears.
        var appearing: CGFloat?

        var body: some View {
            SteppedWidth(steps: [0, 1], key: model.width) { step, isMeasured in
                Color.clear
                    .frame(width: step == 0 ? model.width : 40, height: 10)
                    .onChange(of: step, initial: true) { _, step in if !isMeasured { model.shown = step } }
            }
            .onAppear { if let appearing { model.width = appearing } }
            .frame(width: 100, height: 20)
        }
    }

    private func opened(_ host: Host) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 100, height: 20), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: host)
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }

    /// The viewer's controls ran over its timecode with the brush picked as
    /// they appeared, while those for the arrow were being measured.
    @Test func aChangeWhileMeasuringIsMeasuredToo() async throws {
        let model = Model(), window = opened(Host(model: model, appearing: 300))
        try await waitUntil("the step that fits") { window.contentView?.layoutSubtreeIfNeeded(); return model.shown == 1 }
    }

    @Test func itFollowsTheContentsWidth() async throws {
        let model = Model(), window = opened(Host(model: model))
        func shows(_ step: Int) async throws {
            try await waitUntil("step \(step) at \(model.width)") { window.contentView?.layoutSubtreeIfNeeded(); return model.shown == step }
        }
        try await shows(0)
        model.width = 300
        try await shows(1)
        model.width = 80
        try await shows(0)
    }
}
