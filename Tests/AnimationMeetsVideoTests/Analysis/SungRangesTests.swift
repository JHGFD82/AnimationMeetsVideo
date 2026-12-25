import CoreMedia
import Foundation
import os
import Testing
@testable import AnimationMeetsVideo

/// Where a song is sung (`SungRanges`): what is kept of it, when it is
/// looked for, and where across a clip it is marked.
struct SungRangesTests {
    @Test func rangesAreSortedAndJoined() {
        #expect(SungRanges([5...6, 1...2, 2...3, 5.5...7]).ranges == [1...3, 5...7])
    }

    @Test func aMomentIsSungOnlyInsideARange() {
        let sung = SungRanges([1...3, 5...7])
        #expect(sung.isSung(from: 2.9, to: 3.1))
        #expect(sung.isSung(from: 0, to: 10))
        #expect(!sung.isSung(from: 3, to: 5))
        #expect(!sung.isSung(from: 0, to: 1))
        #expect(!sung.isSung(from: 7, to: 8))
        #expect(!SungRanges([]).isSung(from: 0, to: 1))
    }

    @Test func rangesAreReadBackAsWritten() throws {
        let sung = SungRanges([1.25...3, 5...7])
        #expect(try JSONDecoder().decode(SungRanges.self, from: JSONEncoder().encode(sung)) == sung)
    }

    // MARK: Across a clip

    private func expect(_ places: [ClosedRange<CGFloat>], _ wanted: [ClosedRange<CGFloat>], sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(places.count == wanted.count, "\(places)", sourceLocation: sourceLocation)
        for (place, want) in zip(places, wanted) {
            #expect(abs(place.lowerBound - want.lowerBound) < 0.5 && abs(place.upperBound - want.upperBound) < 0.5, "\(places)", sourceLocation: sourceLocation)
        }
    }

    /// Ten points a second from 2 s into the file, cut to what is shown.
    @Test func aClipShowsItsOwnPartOfTheSong() {
        let times = WaveformFileTimes.linear(start: 2, secondsPerPoint: 0.1)
        expect(times.places(of: [0...1, 1.5...3, 5...6, 11...20, 30...31], width: 100), [0...10, 30...40, 90...100])
        #expect(times.places(of: [0...1, 13...14], width: 100).isEmpty)
        #expect(times.places(of: [], width: 100).isEmpty)
    }

    @Test func aReversedClipShowsThemBackwards() {
        let times = WaveformFileTimes(anchors: [.init(x: 0, seconds: 10), .init(x: 1, seconds: 9.9)])
        expect(times.places(of: [1...2, 7...9], width: 100), [10...30, 80...90])
    }

    /// Three iterations of 2 s to 4 s: each is marked, and one sung over
    /// the loop point is one stretch.
    @Test func aLoopedClipShowsThemInEachIteration() {
        let times = WaveformFileTimes(anchors: [
            .init(x: 0, seconds: 2), .init(x: 20, seconds: 4), .init(x: 20, seconds: 2), .init(x: 40, seconds: 4),
            .init(x: 40, seconds: 2), .init(x: 60, seconds: 4),
        ])
        expect(times.places(of: [2.5...3], width: 60), [5...10, 25...30, 45...50])
        expect(times.places(of: [1...2.5, 3.5...9], width: 60), [0...5, 15...25, 35...45, 55...60])
    }

    /// Twice as fast from halfway: the same length of song takes half the room.
    @Test func aClipThatChangesSpeedShowsThemWhereTheyPlay() {
        let times = WaveformFileTimes(anchors: [.init(x: 0, seconds: 0), .init(x: 50, seconds: 5), .init(x: 100, seconds: 15)])
        expect(times.places(of: [1...2, 4...7, 11...13], width: 100), [10...20, 40...60, 80...90])
    }

    // MARK: Cache

    /// A song in a folder of its own, and what was asked to listen to it.
    private final class Listener: Sendable {
        let folder = FileManager.default.temporaryDirectory.appending(path: "sung-\(UUID().uuidString)", directoryHint: .isDirectory)
        let heard = OSAllocatedUnfairLock<[URL]>(initialState: [])

        func song(_ name: String = "song.wav") throws -> URL {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appending(path: name)
            try Data(name.utf8).write(to: url)
            return url
        }

        @MainActor func cache(_ find: @escaping @Sendable (URL) async throws -> SungRanges) -> SungRangesCache {
            SungRangesCache(folder: folder.appending(path: "kept")) { url in
                self.heard.withLock { $0.append(url) }
                return try await find(url)
            }
        }

        deinit { try? FileManager.default.removeItem(at: folder) }
    }

    @MainActor @Test func aSongIsListenedToOnceAndKept() async throws {
        let listener = Listener(), song = try listener.song()
        let first = listener.cache { _ in SungRanges([1...2]) }
        #expect(first.ranges(for: song, starts: false) == nil)
        #expect(first.ranges(for: song) == nil && first.ranges(for: song) == nil)
        try await waitUntil("the song is listened to") { first.ranges(for: song) != nil }
        #expect(first.ranges(for: song)?.ranges == [1...2])

        // Another session, which reads what was kept.
        let second = listener.cache { _ in SungRanges([]) }
        _ = second.ranges(for: song)
        try await waitUntil("what was kept is read") { second.ranges(for: song) != nil }
        #expect(second.ranges(for: song)?.ranges == [1...2])
        #expect(listener.heard.withLock { $0 } == [song])

        // The file changed: what was kept isn't of it.
        try Data("another song".utf8).write(to: song)
        second.invalidateAll()
        _ = second.ranges(for: song)
        try await waitUntil("the new song is listened to") { second.ranges(for: song) != nil }
        #expect(second.ranges(for: song)?.isEmpty == true)
    }

    @MainActor @Test func aSongThatFailsIsNotTriedAgainAndHoldsUpNoOther() async throws {
        let listener = Listener(), bad = try listener.song("bad.wav"), good = try listener.song("good.wav")
        let cache = listener.cache { url in
            if url == bad { throw CocoaError(.fileReadCorruptFile) }
            return SungRanges([1...2])
        }
        _ = cache.ranges(for: bad)
        _ = cache.ranges(for: good)
        try await waitUntil("both are listened to") { cache.ranges(for: good) != nil && cache.failed == [bad] }
        #expect(cache.ranges(for: bad) == nil)
        #expect(cache.waiting.isEmpty)
        #expect(listener.heard.withLock { $0 }.count == 2)
    }

    /// A file swapped while it is listened to: what comes of the old one is
    /// dropped, and the new one listened to.
    @MainActor @Test func whatIsFoundOfASwappedFileIsDropped() async throws {
        let listener = Listener(), song = try listener.song()
        let gate = OSAllocatedUnfairLock<CheckedContinuation<Void, Never>?>(initialState: nil)
        let cache = listener.cache { _ in
            guard listener.heard.withLock({ $0.count }) == 1 else { return SungRanges([5...6]) }
            await withCheckedContinuation { continuation in gate.withLock { $0 = continuation } }
            return SungRanges([1...2])
        }
        _ = cache.ranges(for: song)
        try await waitUntil("the song is being listened to") { gate.withLock { $0 != nil } }
        cache.invalidateAll()
        try Data("another song".utf8).write(to: song)
        _ = cache.ranges(for: song)
        try await waitUntil("the new song is listened to") { cache.ranges(for: song) != nil }
        gate.withLock { $0 }?.resume()
        #expect(cache.ranges(for: song)?.ranges == [5...6])
    }

    /// A Mac on macOS 26 is never asked to listen.
    @MainActor @Test func nothingIsListenedToWhereSingingCantBeFound() {
        let cache = SungRangesCache(folder: .temporaryDirectory, canFind: false) { _ in SungRanges([]) }
        #expect(cache.ranges(for: URL(filePath: "/song.wav")) == nil)
        #expect(cache.waiting.isEmpty)
    }

    @MainActor @Test func theOptionSaysWhatHoldsMarksBack() {
        #expect(ViewOptionsPopover.singingStatus(canFind: false, isOn: true, waiting: 0, failed: 0) == "Needs macOS 27 or later.")
        #expect(ViewOptionsPopover.singingStatus(canFind: true, isOn: true, waiting: 2, failed: 1) == "Listening to 2 songs…")
        #expect(ViewOptionsPopover.singingStatus(canFind: true, isOn: true, waiting: 0, failed: 1) == "One song couldn’t be listened to.")
        #expect(ViewOptionsPopover.singingStatus(canFind: true, isOn: true, waiting: 0, failed: 0) == nil)
        #expect(ViewOptionsPopover.singingStatus(canFind: true, isOn: false, waiting: 2, failed: 1) == nil)
    }
}
