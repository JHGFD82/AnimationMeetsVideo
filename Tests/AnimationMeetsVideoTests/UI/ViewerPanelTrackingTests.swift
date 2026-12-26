import CoreMedia
import Foundation
import Observation
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// What the viewer panel's own body reads from the player. The time
/// changes 30 times a second while playing, so the panel must leave it to
/// the small views that show it, or every tick rebuilds the whole panel.
/// Its controls, a view of their own, leave it alone too.
@MainActor
@Suite struct ViewerPanelTrackingTests {
    private func panel(_ playback: PlaybackModel) -> ViewerPanel {
        ViewerPanel(
            playback: playback, hasContent: true, frameSize: CGSize(width: 1920, height: 1080),
            frameRate: 24, buildError: nil, trimPreview: TrimPreviewModel()
        )
    }

    private func controls(_ playback: PlaybackModel) -> ViewerControls {
        ViewerControls(playback: playback, hasContent: true, frameRate: 24, onPlay: {})
    }

    /// Evaluates a view's body (not its children's) and says whether
    /// `change` would make SwiftUI evaluate it again.
    private func bodyIsInvalidated(of view: (PlaybackModel) -> some View, by change: (PlaybackModel) -> Void) -> Bool {
        let playback = PlaybackModel()
        let shown = view(playback)
        let invalidated = Flag()
        withObservationTracking {
            _ = shown.body
        } onChange: {
            invalidated.isSet = true
        }
        change(playback)
        return invalidated.isSet
    }

    /// Set from the tracking callback, which runs synchronously on the
    /// change, here on the main thread.
    private final class Flag: @unchecked Sendable {
        var isSet = false
    }

    @Test func theTimeMovingLeavesThePanelAlone() {
        #expect(!bodyIsInvalidated(of: panel) { $0.seek(to: CMTime(value: 5, timescale: 1)) })
        #expect(!bodyIsInvalidated(of: controls) { $0.seek(to: CMTime(value: 5, timescale: 1)) })
    }

    /// The check above means something only if the controls do follow what
    /// they read themselves, such as the quality.
    @Test func whatTheControlsShowStillUpdatesThem() {
        let key = Preferences.previewQuality
        let remembered = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(remembered, forKey: key) }
        let invalidated = bodyIsInvalidated(of: controls) { playback in
            playback.quality = playback.quality == .auto ? .full : .auto
        }
        #expect(invalidated)
    }
}
