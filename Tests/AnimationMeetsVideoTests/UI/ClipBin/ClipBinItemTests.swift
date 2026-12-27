import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

@Suite struct ClipBinItemTests {
    private static func media(_ name: String, series: String? = nil, season: Int? = nil, episode: Int? = nil) -> MediaClip {
        var clip = MediaClip(
            name: name, kind: .video, url: nil, duration: CMTime(value: 100, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "Stub"
        )
        clip.info = MediaInfo(series: series, season: season, episode: episode)
        return clip
    }

    /// The markers before each clip, for a bin with two clips of each file.
    private func markers(_ files: [MediaClip]) -> [[ClipBinItem.Marker]] {
        var project = EditingProject.empty
        project.clips = files
        project.stow(files.flatMap { file in
            [0, 10].map { MediaPiece(assetID: file.id, start: CMTime(value: $0, timescale: 1), end: CMTime(value: $0 + 5, timescale: 1)) }
        })
        return ClipBinItem.items(of: project).map(\.markers)
    }

    @Test func seasonsAndEpisodesAreMarkedWhereTheyBegin() {
        let show = "Harbor Lights"
        #expect(markers([
            Self.media("a", series: show, season: 1, episode: 1), Self.media("b", series: show, season: 1, episode: 2),
            Self.media("c", series: show, season: 2, episode: 2),
        ]) == [[.season(1), .episode(1)], [], [.episode(2)], [], [.season(2), .episode(2)], []])
    }

    @Test func aFileWithNoNumbersIsMarkedByItsName() {
        #expect(markers([Self.media("Beach"), Self.media("Park")]) == [[.file("Beach")], [], [.file("Park")], []])
        // So is another part of the same episode.
        #expect(markers([Self.media("Part 1", season: 1, episode: 1), Self.media("Part 2", season: 1, episode: 1)])
            == [[.season(1), .episode(1)], [], [.file("Part 2")], []])
    }

    @Test func seriesAreNamedOnlyWhenThereAreSeveral() {
        #expect(markers([Self.media("a", series: "Alpha", season: 1, episode: 1), Self.media("b", series: "Beta", season: 1, episode: 1)])
            == [[.series("Alpha"), .season(1), .episode(1)], [], [.series("Beta"), .season(1), .episode(1)], []])
    }

    @Test func aTallerDrawerHasLargerThumbnails() {
        let short = ClipBinMetrics.thumbnailHeight(inDrawer: ClipBinMetrics.minHeight)
        #expect(ClipBinMetrics.thumbnailHeight(inDrawer: ClipBinMetrics.maxHeight) > short)
        #expect(ClipBinMetrics.pictureHeight(for: short) >= short)
        // Held to the window's room, but never to nothing.
        #expect(ClipBinMetrics.height(200, room: 150) == 150)
        #expect(ClipBinMetrics.height(200, room: 10) == ClipBinMetrics.minHeight)
        #expect(ClipBinMetrics.height(5000, room: 5000) == ClipBinMetrics.maxHeight)
    }

    @Test func whatWasThereAlreadyIsSaid() {
        #expect(ClipBinNotice.message(wanted: 2, added: 2) == nil)
        #expect(ClipBinNotice.message(wanted: 1, added: 0) == "That clip is already in the clip bin.")
        #expect(ClipBinNotice.message(wanted: 3, added: 2) == "1 of those clips was already in the clip bin.")
        #expect(ClipBinNotice.message(wanted: 0, added: 0) != nil)
    }
}
