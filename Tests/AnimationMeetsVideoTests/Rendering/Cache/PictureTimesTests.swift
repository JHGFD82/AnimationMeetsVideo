import CoreMedia
import Testing
@testable import AnimationMeetsVideo

/// Finding the kept picture nearest a time.
struct PictureTimesTests {
    private func time(_ tenths: Int64) -> CMTime { CMTime(value: tenths, timescale: 10) }

    private func times(_ tenths: Int64...) -> PictureTimes {
        var times = PictureTimes()
        for value in tenths { times.insert(time(value)) }
        return times
    }

    /// The picture of a time is its tenths, unless it is `gone`.
    private func picture(without gone: Set<Int64> = []) -> (CMTime) -> Int64? {
        { gone.contains($0.value) ? nil : $0.value }
    }

    @Test func timesAreKeptInOrderAndOnce() {
        var kept = times(30, 10, 20, 10, 30)
        #expect(kept.times.map(\.value) == [10, 20, 30])
        // The same moment counted in other units.
        kept.insert(CMTime(value: 1200, timescale: 600))
        #expect(kept.times.count == 3)
    }

    @Test func theLastAtOrBeforeComesFirst() {
        var kept = times(10, 20, 30)
        #expect(kept.lastOrNext(from: time(29), picture()) == 20)
        #expect(kept.lastOrNext(from: time(30), picture()) == 30)
        #expect(kept.lastOrNext(from: time(5), picture()) == 10)
        #expect(kept.lastOrNext(from: time(25), picture(without: [20])) == 10)
        #expect(kept.times.map(\.value) == [10, 30])
        #expect(kept.lastOrNext(from: time(25), picture(without: [10])) == 30)
        #expect(kept.lastOrNext(from: time(25), picture(without: [30])) == nil)
        #expect(kept.times.isEmpty)
    }

    @Test func theNearestIsLookedForBothWays() {
        var kept = times(10, 20, 30, 40)
        #expect(kept.nearest(to: time(26), picture())?.picture == 30)
        #expect(kept.nearest(to: time(24), picture())?.time == time(20))
        #expect(kept.nearest(to: time(0), picture())?.picture == 10)
        #expect(kept.nearest(to: time(99), picture())?.picture == 40)
        // Those gone are passed over, outward, and forgotten.
        #expect(kept.nearest(to: time(26), picture(without: [20, 30]))?.picture == 40)
        #expect(kept.times.map(\.value) == [10, 40])
        #expect(kept.nearest(to: time(26), picture(without: [10, 40])) == nil)
        #expect(kept.times.isEmpty)
    }
}
