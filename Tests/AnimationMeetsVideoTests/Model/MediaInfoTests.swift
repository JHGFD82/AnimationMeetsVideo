import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

@Suite struct MediaInfoTests {
    @Test func labels() {
        #expect(MediaInfo().label == nil)
        #expect(MediaInfo(season: 2, episode: 5).label == "S2 E5")
        #expect(MediaInfo(episode: 5).label == "E5")
        #expect(MediaInfo(season: 2).label == "S2")
        #expect(MediaInfo(order: 3).label == "#3")
        #expect(MediaInfo(season: 1, episode: 4, order: 9).label == "S1 E4 · #9")
        #expect(MediaInfo(season: 2, episode: 5).spokenLabel == "season 2, episode 5")
    }

    @Test func numbersTyped() {
        #expect(MediaInfo.number(from: "7") == 7)
        #expect(MediaInfo.number(from: " Ep. 12 ") == 12)
        #expect(MediaInfo.number(from: "#3") == 3)
        #expect(MediaInfo.number(from: "") == nil)
        #expect(MediaInfo.number(from: "pilot") == nil)
        // Past what an Int of nine digits holds safely: none, not a crash.
        #expect(MediaInfo.number(from: "12345678901234567890") == nil)
    }

    @Test func orderBySeasonThenEpisodeThenOrder() {
        let s1e2 = MediaInfo(season: 1, episode: 2)
        let s1e10 = MediaInfo(season: 1, episode: 10)
        let s2e1 = MediaInfo(season: 2, episode: 1)
        #expect(MediaInfo.precedes(s1e2, s1e10) == true)
        #expect(MediaInfo.precedes(s1e10, s2e1) == true)
        #expect(MediaInfo.precedes(s2e1, s1e2) == false)
        // A missing number goes after one that is set.
        #expect(MediaInfo.precedes(MediaInfo(order: 1), MediaInfo()) == true)
        #expect(MediaInfo.precedes(MediaInfo(), MediaInfo(order: 1)) == false)
        #expect(MediaInfo.precedes(s1e2, s1e2) == nil)
    }

    @Test func setNameAndInfoIsOneEditAndKeepsABlankName() {
        var project = EditingProject.empty
        let clip = MediaClip(name: "a.mov", kind: .video, url: nil, duration: CMTime(seconds: 5, preferredTimescale: 600),
                             frameRate: 24, colorSpace: .rec709, codecName: "Stub")
        project.clips = [clip]
        project.setNameAndInfo(ofAsset: clip.id, name: "  Pilot ", info: MediaInfo(season: 1, episode: 1))
        let edited = project.mediaClip(id: clip.id)
        #expect(edited?.name == "Pilot")
        #expect(edited?.info == MediaInfo(season: 1, episode: 1))

        project.setNameAndInfo(ofAsset: clip.id, name: "   ", info: MediaInfo())
        #expect(project.mediaClip(id: clip.id)?.name == "Pilot")
        #expect(project.mediaClip(id: clip.id)?.info.isEmpty == true)
    }
}
