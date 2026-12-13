import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

@Suite struct BrowserSortTests {
    private func clip(_ name: String, _ kind: MediaKind, seconds: Double) -> MediaClip {
        MediaClip(name: name, kind: kind, url: nil, duration: CMTime(seconds: seconds, preferredTimescale: 600),
                  frameRate: kind == .video ? 24 : 0, colorSpace: .rec709, codecName: "Stub")
    }

    @Test func eachOrder() {
        let song = clip("Song", .audio, seconds: 200)
        let shot10 = clip("Shot 10", .video, seconds: 5)
        let still = clip("Poster", .image, seconds: 5)
        let shot2 = clip("Shot 2", .video, seconds: 30)
        let clips = [song, shot10, still, shot2]
        func names(_ order: BrowserSort) -> [String] { order.ordered(clips).map(\.name) }

        #expect(names(.added) == ["Song", "Shot 10", "Poster", "Shot 2"])
        // As the Finder sorts: 2 before 10.
        #expect(names(.name) == ["Poster", "Shot 2", "Shot 10", "Song"])
        // The longest first; equal lengths as imported.
        #expect(names(.duration) == ["Song", "Shot 2", "Shot 10", "Poster"])
        #expect(names(.kind) == ["Shot 2", "Shot 10", "Poster", "Song"])
    }

    @Test func episodeOrder() {
        var s2e1 = clip("Finale", .video, seconds: 5)
        s2e1.info = MediaInfo(season: 2, episode: 1)
        var s1e10 = clip("Ten", .video, seconds: 5)
        s1e10.info = MediaInfo(season: 1, episode: 10)
        var s1e2 = clip("Two", .video, seconds: 5)
        s1e2.info = MediaInfo(season: 1, episode: 2)
        var film = clip("Sequel", .video, seconds: 5)
        film.info = MediaInfo(order: 2)
        let extra = clip("B-roll", .video, seconds: 5)
        let names = BrowserSort.episode.ordered([extra, s2e1, film, s1e10, s1e2]).map(\.name)
        // Numbered first, missing numbers after; none at all last, by name.
        #expect(names == ["Two", "Ten", "Finale", "Sequel", "B-roll"])
    }

    @Test func seriesOrderPutsEachSeriesTogetherFirst() {
        var zebra = clip("Zebra 1", .video, seconds: 5)
        zebra.info = MediaInfo(series: "Zebra", season: 1, episode: 1)
        var alpha2 = clip("Alpha 2", .video, seconds: 5)
        alpha2.info = MediaInfo(series: "Alpha", season: 1, episode: 2)
        var alpha1 = clip("Alpha 1", .video, seconds: 5)
        alpha1.info = MediaInfo(series: "alpha", season: 1, episode: 1)
        var loose = clip("Loose", .video, seconds: 5)
        loose.info = MediaInfo(season: 1, episode: 1)
        let names = BrowserSort.episode.ordered([loose, zebra, alpha2, alpha1]).map(\.name)
        #expect(names == ["Alpha 1", "Alpha 2", "Zebra 1", "Loose"])
    }

    @Test func timelinesSortByNameUnderMainFirst() {
        var project = EditingProject.empty
        let size = CGSize(width: 1920, height: 1080)
        let zed = project.addTimeline(name: "Zed", frameSize: size, frameRate: 24, colorSpace: .rec709)
        let alpha = project.addTimeline(name: "Alpha", frameSize: size, frameRate: 24, colorSpace: .rec709)
        #expect(TimelinesList.nodes(of: project).map(\.timelineID) == [project.rootTimelineID, zed, alpha])
        #expect(TimelinesList.nodes(of: project, sort: .name).map(\.timelineID) == [project.rootTimelineID, alpha, zed])
    }
}
