import AppKit
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// Scrolling the timeline by hand while a drag holds something
/// (`TimelineAutoScroll`).
@MainActor
@Suite struct TimelineAutoScrollTests {
    /// Tracks that scroll from 0 to 500, and what they were scrolled to.
    private final class Tracks {
        var x: CGFloat = 100
        var isButtonDown = false
        var placed = 0
    }

    private func scroller(_ tracks: Tracks) -> TimelineAutoScroll {
        let scroll = TimelineAutoScroll()
        scroll.scrollBy = { distance in
            let before = tracks.x
            tracks.x = min(500, max(0, tracks.x + distance))
            return tracks.x - before
        }
        scroll.trackSpan = { 0...1000 }
        scroll.isButtonDown = { tracks.isButtonDown }
        return scroll
    }

    @Test func aDragGoesAlongWithWhatIsScrolledUnderIt() {
        let tracks = Tracks()
        let scroll = scroller(tracks)
        scroll.begin()
        scroll.track(pointerX: 500) { tracks.placed += 1 }
        #expect(scroll.scrollByHand(60))
        #expect(scroll.scrolled == 60 && tracks.placed == 1)
        // Only as far as the tracks really go, and not placed again when
        // they don't.
        #expect(scroll.scrollByHand(-400))
        #expect(scroll.scrolled == -100 && tracks.x == 0)
        #expect(scroll.scrollByHand(-10))
        #expect(scroll.scrolled == -100 && tracks.placed == 2)
    }

    @Test func withNothingHeldTheTimelineScrollsItself() {
        let tracks = Tracks()
        let scroll = scroller(tracks)
        #expect(!scroll.scrollByHand(60))
        scroll.begin()
        scroll.track(pointerX: 500) {}
        scroll.end()
        #expect(!scroll.scrollByHand(60))
        #expect(tracks.x == 100)
    }

    /// Scrolled between the press and the drag's first move, the clip is
    /// under the pointer again once it moves.
    @Test func aDragStartsWithWhatWasScrolledSinceItsPress() {
        let tracks = Tracks()
        let scroll = scroller(tracks)
        scroll.pressed()
        tracks.isButtonDown = true
        #expect(scroll.scrollByHand(40))
        scroll.begin()
        #expect(scroll.scrolled == 40)
        // The next press begins again.
        scroll.end()
        #expect(scroll.scrollByHand(25))
        scroll.pressed()
        scroll.begin()
        #expect(scroll.scrolled == 0)
    }
}
