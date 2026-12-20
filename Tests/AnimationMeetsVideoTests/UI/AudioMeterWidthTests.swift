import AppKit
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// The meter's column is as wide as its bars need: a longer loudness
/// reading widened the meter, and shook the bars as it changed.
@MainActor
struct AudioMeterWidthTests {
    private func width(reading loudness: Double?) -> CGFloat {
        NSHostingView(rootView: AudioMeterView(playback: PlaybackModel(), loudness: loudness)).fittingSize.width
    }

    @Test func theReadingNeverChangesTheMetersWidth() {
        let resting = width(reading: nil)
        #expect(resting <= AudioMeterView.columnWidth)
        for loudness in [-14.5, -14, -9.5, 0, -100.5, -Double.infinity] {
            #expect(width(reading: loudness) == resting)
        }
    }
}
