import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

@Suite struct ClipKeywordsTests {
    private static func s(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }
    private static func r(_ start: Double, _ end: Double) -> CMTimeRange { CMTimeRange(start: s(start), end: s(end)) }

    private static func clip(seconds: Double = 20) -> MediaClip {
        MediaClip(name: "Skate.mov", kind: .video, url: nil, duration: s(seconds), frameRate: 24, colorSpace: .rec709, codecName: "T")
    }

    private func spans(_ clip: MediaClip, _ name: String) -> [[Double]]? {
        clip.keyword(named: name)?.ranges?.map { [$0.start.seconds, $0.end.seconds] }
    }

    @Test func namesAreTidiedSplitAtCommasAndComparedWithoutCase() {
        #expect(Keywords.tidy("  night   shot ") == "night shot")
        #expect(Keywords.tidy("   ") == nil)
        #expect(Keywords.parse("Beach, beach ,, night") == ["Beach", "night"])
        #expect(Keywords.key("Café") == Keywords.key("cafe"))
        #expect(Keywords.tidy(String(repeating: "a", count: 80))?.count == Keywords.maximumLength)
    }

    @Test func wholeClipKeywordsKeepTheirFirstSpellingInNameOrder() {
        var clip = Self.clip()
        clip.addKeyword("night")
        clip.addKeyword("Beach")
        clip.addKeyword("BEACH")
        #expect(clip.keywords == [ClipKeyword(name: "Beach", ranges: nil), ClipKeyword(name: "night", ranges: nil)])
        clip.removeKeyword("beach")
        #expect(clip.keywords.map(\.name) == ["night"])
    }

    @Test func rangesJoinWhereTheyTouchAndBecomeWholeWhenTheyCoverIt() {
        var clip = Self.clip()
        clip.addKeyword("jump", to: Self.r(2, 5))
        clip.addKeyword("jump", to: Self.r(5, 8))
        clip.addKeyword("jump", to: Self.r(12, 14))
        #expect(spans(clip, "jump") == [[2, 8], [12, 14]])
        clip.addKeyword("jump", to: Self.r(0, 2))
        clip.addKeyword("jump", to: Self.r(8, 12))
        // Within half a frame of the end counts as reaching it.
        clip.addKeyword("jump", to: CMTimeRange(start: Self.s(14), end: CMTime(value: 239_990, timescale: 12_000)))
        #expect(clip.keyword(named: "jump") == ClipKeyword(name: "jump", ranges: nil))
    }

    @Test func removingPartLeavesTheRest() {
        var clip = Self.clip()
        clip.addKeyword("crowd")
        clip.removeKeyword("crowd", from: Self.r(5, 10))
        #expect(spans(clip, "crowd") == [[0, 5], [10, 20]])
        clip.removeKeyword("crowd", from: Self.r(0, 5))
        clip.removeKeyword("crowd", from: Self.r(10, 20))
        #expect(clip.keywords.isEmpty)
    }

    @Test func aKeywordIsOnAStretchOnlyPastHalfAFrame() {
        var clip = Self.clip()
        clip.addKeyword("jump", to: Self.r(2, 5))
        #expect(clip.keywordNames(in: Self.r(4, 6)) == ["jump"])
        #expect(clip.keywordNames(in: Self.r(5, 9)).isEmpty)
        #expect(clip.keywordNames(in: Self.r(0, 2.01)).isEmpty)
        // A sliver shorter than half a frame isn't put on at all.
        clip.addKeyword("blink", to: Self.r(1, 1.01))
        #expect(clip.keyword(named: "blink") == nil)
    }

    @Test func renamingJoinsWithAKeywordOfTheNewName() {
        var clip = Self.clip()
        clip.addKeyword("jump", to: Self.r(0, 4))
        clip.addKeyword("Leap", to: Self.r(3, 6))
        clip.renameKeyword("jump", to: "leap")
        #expect(clip.keywords.map(\.name) == ["leap"])
        #expect(spans(clip, "leap") == [[0, 6]])
    }

    @Test func projectEditsActOnPiecesAndKeepTheProjectsSpelling() throws {
        var project = EditingProject.empty
        let a = Self.clip(), b = Self.clip()
        project.addMedia(a)
        project.addMedia(b)
        project.addKeyword("Beach", to: [MediaPiece(assetID: a.id, start: .zero, end: a.duration)])
        project.addKeyword("beach", to: [MediaPiece(assetID: b.id, start: Self.s(2), end: Self.s(4))])
        #expect(project.keywordNames == ["Beach"])
        #expect(project.mediaClip(id: b.id)?.keywords.first?.name == "Beach")

        // A timeline takes none.
        let before = project
        project.addKeyword("x", to: [.timeline(project.rootTimelineID, from: .zero, to: Self.s(1))])
        #expect(project == before)

        project.renameKeyword("BEACH", to: "Shore")
        #expect(project.keywordNames == ["Shore"])
        project.removeAllKeywords(from: [MediaPiece(assetID: a.id, start: .zero, end: a.duration)])
        #expect(project.mediaClip(id: a.id)?.keywords.isEmpty == true)
        project.deleteKeyword("shore")
        #expect(project.keywordNames.isEmpty)
    }

    @Test func keywordsMadeOnNoClipStayUntilDeleted() {
        var project = EditingProject.empty
        let a = Self.clip()
        project.addMedia(a)
        #expect(project.createKeyword("  drone ") == "drone")
        #expect(project.createKeyword("DRONE") == "drone")
        #expect(project.keywordNames == ["drone"])
        #expect(project.clips[0].keywords.isEmpty)

        // Tagging adds to the list; taking it off every clip keeps it there.
        let whole = MediaPiece(assetID: a.id, start: .zero, end: a.duration)
        project.addKeyword("beach", to: [whole])
        #expect(project.keywordList == ["beach", "drone"])
        project.removeKeywordFromAllClips("beach")
        #expect(project.keywordNames == ["beach", "drone"])

        // Nothing to put it on makes nothing.
        let before = project
        project.addKeyword("ghost", to: [MediaPiece(assetID: UUID(), start: .zero, end: Self.s(1))])
        #expect(project == before)

        project.renameKeyword("drone", to: "aerial")
        #expect(project.keywordNames == ["aerial", "beach"])
        project.addKeyword("aerial", to: [whole])
        project.deleteKeyword("aerial")
        #expect(project.keywordNames == ["beach"])
        #expect(project.clips[0].keywords.isEmpty)
    }
}
