import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The person's corrections of where a song is sung (`SingingEdits.swift`).
struct SingingEditsTests {
    private let sung = SungRanges([2...6, 10...12])

    // MARK: Drags

    private func drag(from start: Double, to end: Double, reach: Double = 0.2, in sung: SungRanges? = nil) -> [ClosedRange<Double>] {
        let sung = sung ?? self.sung
        return SungStroke(at: start, near: [(start - reach)...(start + reach)], in: sung).result(of: sung, at: end).ranges
    }

    @Test func anEndIsMoved() {
        #expect(drag(from: 2.1, to: 3) == [3...6, 10...12])
        #expect(drag(from: 1.9, to: 1) == [1...6, 10...12])
        #expect(drag(from: 6, to: 8) == [2...8, 10...12])
        #expect(drag(from: 12, to: 11) == [2...6, 10...11])
    }

    /// The nearer of two ends within reach is taken.
    @Test func theNearestEndIsTaken() {
        let close = SungRanges([1...2, 2.2...3])
        #expect(drag(from: 2.05, to: 1.5, in: close) == [1...1.5, 2.2...3])
        #expect(drag(from: 2.15, to: 2.5, in: close) == [1...2, 2.5...3])
    }

    @Test func anEndDraggedPastTheOtherTakesTheStretchAway() {
        #expect(drag(from: 2, to: 7) == [10...12])
        #expect(drag(from: 6, to: 1) == [10...12])
    }

    @Test func anEndDraggedIntoAnotherStretchJoinsThem() {
        #expect(drag(from: 6, to: 11) == [2...12])
        #expect(drag(from: 10, to: 5) == [2...12])
    }

    @Test func aDragAcrossAGapMarksIt() {
        #expect(drag(from: 7, to: 9) == [2...6, 7...9, 10...12])
        #expect(drag(from: 9, to: 7) == [2...6, 7...9, 10...12])
        #expect(drag(from: 7, to: 11) == [2...6, 7...12])
        #expect(drag(from: 7, to: 7.01) == [2...6, 10...12])
    }

    @Test func aDragAcrossAStretchClearsIt() {
        #expect(drag(from: 3, to: 4) == [2...3, 4...6, 10...12])
        #expect(drag(from: 5, to: 11) == [2...5, 11...12])
        #expect(drag(from: 4, to: 0) == [4...6, 10...12])
        // A sliver isn't left behind.
        #expect(drag(from: 3, to: 5.99) == [2...3, 10...12])
    }

    // MARK: At the playhead

    @Test func singingStartsAndEndsAtThePlayhead() {
        #expect(sung.applying(.start, at: 3).ranges == [3...6, 10...12])
        #expect(sung.applying(.end, at: 3).ranges == [2...3, 10...12])
        // In a gap: a new stretch, up to the next, and the one before going on.
        #expect(sung.applying(.start, at: 7).ranges == [2...6, 7...8, 10...12])
        #expect(sung.applying(.start, at: 9.5).ranges == [2...6, 9.5...12])
        #expect(sung.applying(.end, at: 8).ranges == [2...8, 10...12])
        // Where it starts or ends already, or before any, nothing changes.
        #expect(sung.applying(.start, at: 2) == sung)
        #expect(sung.applying(.end, at: 10) == sung)
        #expect(sung.applying(.end, at: 1) == sung)
    }

    @Test func aBreakAndAStretchAreTakenOutAtThePlayhead() {
        #expect(sung.applying(.pause, at: 3).ranges == [2...3, 4...6, 10...12])
        #expect(sung.applying(.remove, at: 3).ranges == [10...12])
        #expect(sung.applying(.pause, at: 8) == sung)
        #expect(sung.applying(.remove, at: 8) == sung)
    }

    /// What a drag can mark, start and end mark at the playhead; and break
    /// and start clear what a drag can.
    @Test func theCommandsReachWhatDragsDo() {
        #expect(sung.applying(.start, at: 7).applying(.end, at: 9).ranges == [2...6, 7...9, 10...12])
        #expect(sung.applying(.start, at: 7).applying(.end, at: 7.5).ranges == [2...6, 7...7.5, 10...12])
        #expect(sung.applying(.pause, at: 3).applying(.start, at: 5).ranges == [2...3, 5...6, 10...12])
        #expect(sung.applying(.pause, at: 3).applying(.start, at: 3.5).ranges == [2...3, 3.5...6, 10...12])
    }

    /// Playing backwards, singing starts where the file's ends.
    @Test func aBackwardsClipsSingingStartsAtItsEnd() {
        #expect(sung.applying(.start, at: 4, backwards: true).ranges == [2...4, 10...12])
        #expect(sung.applying(.end, at: 4, backwards: true).ranges == [4...6, 10...12])
        #expect(sung.applying(.start, at: 9, backwards: true).ranges == [2...6, 8...9, 10...12])
    }

    // MARK: On the song

    private func song(offset: Double = 0) -> MediaClip {
        MediaClip(
            name: "Song", kind: .audio, url: URL(filePath: "/nonexistent/singing-edits.wav"), duration: CMTime(value: 60, timescale: 1),
            frameRate: 0, colorSpace: .rec709, codecName: "WAV", alignmentOffset: CMTime(seconds: offset, preferredTimescale: 600)
        )
    }

    /// Kept in the song's original time, so an aligned replacement keeps
    /// them, and cut to the song.
    @Test func correctionsAreKeptInOriginalTime() {
        var clip = song(offset: 1)
        clip.correctSinging(SungRanges([0...3, 58...70]))
        #expect(clip.sungEdits?.map { $0.start.seconds } == [0, 57])
        #expect(clip.sungEdits?.map { $0.end.seconds } == [2, 59])
        #expect(clip.correctedSinging?.ranges == [1...3, 58...60])
        clip.alignmentOffset = .zero
        #expect(clip.correctedSinging?.ranges == [0...2, 57...59])
    }

    /// The person's word stands over what is heard, "not sung" included,
    /// until it is taken back.
    @MainActor @Test func correctionsStandOverWhatIsHeard() throws {
        var project = EditingProject.empty
        let clip = song(), cache = SungRangesCache(folder: .temporaryDirectory) { _ in SungRanges([]) }
        project.addMedia(clip)
        cache.store(SungRanges([5...6]), for: try #require(clip.url))
        func singing() -> SungRanges? { project.mediaClip(id: clip.id).flatMap { cache.singing(in: $0, starts: false) } }
        #expect(singing()?.ranges == [5...6])
        project.correctSinging(SungRanges([1...2]), ofAsset: clip.id)
        #expect(singing()?.ranges == [1...2])
        project.correctSinging(SungRanges([]), ofAsset: clip.id)
        #expect(singing()?.isEmpty == true)
        project.correctSinging(nil, ofAsset: clip.id)
        #expect(singing()?.ranges == [5...6])
    }
}
