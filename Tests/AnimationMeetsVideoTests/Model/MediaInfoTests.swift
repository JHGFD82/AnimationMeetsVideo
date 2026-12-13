import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

@Suite struct MediaInfoTests {
    @Test func labels() {
        #expect(MediaInfo().label == nil)
        #expect(MediaInfo(season: 2, episode: 5).label == "S02 E05")
        #expect(MediaInfo(episode: 5).label == "E05")
        #expect(MediaInfo(season: 2).label == "S02")
        #expect(MediaInfo(season: 12, episode: 104).label == "S12 E104")
        #expect(MediaInfo(order: 3).label == "#3")
        #expect(MediaInfo(season: 1, episode: 4, order: 9).label == "S01 E04 · #9")
        // The series and description show elsewhere: not in the label.
        #expect(MediaInfo(series: "Show", summary: "Pilot").label == nil)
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

    @Test func textIsTidiedAndBlankIsNone() {
        let info = MediaInfo(series: "  The   Show ", summary: "  A  long\nday ")
        #expect(info.series == "The Show")
        #expect(info.summary == "A long day")
        #expect(MediaInfo(series: "   ", summary: "").isEmpty)
    }

    @Test func seriesComesFirstAndGroupsWhateverItsCase() {
        let a1 = MediaInfo(series: "Alpha", season: 2, episode: 1)
        let b1 = MediaInfo(series: "beta", season: 1, episode: 1)
        let none = MediaInfo(season: 1, episode: 1)
        #expect(MediaInfo.precedes(a1, b1) == true)
        // A file in a series before any in none, whatever their numbers.
        #expect(MediaInfo.precedes(b1, none) == true)
        #expect(MediaInfo.precedes(none, a1) == false)
        #expect(MediaInfo.precedes(MediaInfo(series: "alpha", season: 1), MediaInfo(series: "Alpha", season: 2)) == true)
    }

    @Test(arguments: [
        ("The.Office.S02E05.720p.mkv", "The Office", 2, 5),
        ("Breaking_Bad_s1e7.mp4", "Breaking Bad", 1, 7),
        ("Show Name - S01 E02 - Title.mov", "Show Name", 1, 2),
        ("Doctor Who 3x10.avi", "Doctor Who", 3, 10),
        ("Cosmos Season 1 Episode 13.mov", "Cosmos", 1, 13),
        ("Twin Peaks [S03.E08].mkv", "Twin Peaks", 3, 8),
    ])
    func readsSeasonAndEpisodeFromNames(name: String, series: String, season: Int, episode: Int) {
        let found = MediaInfo.detected(fromName: name)
        #expect(found?.series == series)
        #expect(found?.season == season)
        #expect(found?.episode == episode)
    }

    @Test func namesWithoutEpisodesReadAsNone() {
        #expect(MediaInfo.detected(fromName: "Holiday 1920x1080.mov") == nil)
        #expect(MediaInfo.detected(fromName: "Interview.mov") == nil)
        #expect(MediaInfo.detected(fromName: "Classes2024.mov") == nil)
        // Numbers alone have no series before them.
        let bare = MediaInfo.detected(fromName: "S01E03.mov")
        #expect(bare == MediaInfo(season: 1, episode: 3))
    }

    private static func clip(_ name: String) -> MediaClip {
        MediaClip(name: name, kind: .video, url: nil, duration: CMTime(seconds: 5, preferredTimescale: 600),
                  frameRate: 24, colorSpace: .rec709, codecName: "Stub")
    }

    @Test func bulkEditSetsWhatChangedAndNumbersEpisodesInOrder() {
        var project = EditingProject.empty
        var a = Self.clip("a.mov")
        let b0 = Self.clip("b.mov"), c = Self.clip("c.mov")
        var b = b0
        a.info = MediaInfo(series: "Old", season: 4, summary: "Keeps this")
        b.info = MediaInfo(season: 5)
        project.clips = [a, b, c]
        var edit = MediaInfoBulkEdit()
        edit.series = .set("New Show")
        edit.episodesFrom = 3
        project.editInfo(ofAssets: [c.id, a.id, b.id], edit)
        #expect(project.mediaClip(id: c.id)?.info == MediaInfo(series: "New Show", episode: 3))
        #expect(project.mediaClip(id: a.id)?.info == MediaInfo(series: "New Show", season: 4, episode: 4, summary: "Keeps this"))
        #expect(project.mediaClip(id: b.id)?.info == MediaInfo(series: "New Show", season: 5, episode: 5))

        var clear = MediaInfoBulkEdit()
        clear.season = .set(nil)
        clear.series = .set("")
        project.editInfo(ofAssets: [a.id, b.id], clear)
        #expect(project.mediaClip(id: a.id)?.info == MediaInfo(episode: 4, summary: "Keeps this"))
        #expect(project.mediaClip(id: b.id)?.info == MediaInfo(episode: 5))
    }

    @Test func bulkEditorKeepsFieldsLeftAsTheyOpened() {
        let untouched = BulkInfoEditor.edit(series: "Show", season: "", sharedSeries: "Show", sharedSeason: "", firstEpisode: nil)
        #expect(untouched.changesNothing)
        let typed = BulkInfoEditor.edit(series: "Other", season: "2", sharedSeries: "Show", sharedSeason: "", firstEpisode: "x")
        #expect(typed.series == .set("Other"))
        #expect(typed.season == .set(2))
        // A first episode that isn't a number starts at 1.
        #expect(typed.episodesFrom == 1)
        let cleared = BulkInfoEditor.edit(series: "", season: "", sharedSeries: "Show", sharedSeason: "3", firstEpisode: nil)
        #expect(cleared.series == .set(nil))
        #expect(cleared.season == .set(nil))
    }

    /// Open on several files, a field shows what they share or the mixed
    /// mark; left as it opened it changes nothing, typed in it sets every
    /// file, and erased it clears every file, but for the name, which a
    /// file always keeps.
    @Test func infoFieldsOfSeveralFilesKeepSetOrClearEachField() {
        var a = Self.clip("Ranma.mov"), b = Self.clip("Ranma.mov"), c = Self.clip("Extra.mov")
        a.info = MediaInfo(series: "Ranma", season: 1, episode: 1, summary: "Splash")
        b.info = MediaInfo(season: 1, episode: 2, order: 4)
        c.info = MediaInfo(season: 1, episode: 3)
        let mark = MediaInfoBulkEdit.mixedMark
        let shared = MediaInfoTexts(sharedBy: [a, b, c])
        #expect(shared == MediaInfoTexts(name: mark, series: mark, season: "1", episode: mark, order: mark, summary: mark))
        #expect(MediaInfoTexts(sharedBy: [a, b]).name == "Ranma.mov")
        #expect(shared.edit(from: shared).changesNothing)

        var texts = shared
        texts.name = "Ranma ½ (2024)"
        texts.series = "Ranma ½"
        texts.episode = ""
        texts.order = ""
        let edit = texts.edit(from: shared)
        #expect(edit.season == .keep)
        #expect(edit.summary == .keep)
        var project = EditingProject.empty
        project.clips = [a, b, c]
        project.editInfo(ofAssets: [a.id, b.id, c.id], edit)
        for clip in [a, b, c] {
            let now = project.mediaClip(id: clip.id)
            #expect(now?.name == "Ranma ½ (2024)")
            #expect(now?.info.series == "Ranma ½")
            #expect(now?.info.season == 1)
            #expect(now?.info.episode == nil)
            #expect(now?.info.order == nil)
            #expect(now?.info.summary == clip.info.summary)
        }

        // A name erased is cleared: each file is then called by its
        // episode, or "Untitled" with none, and opens with an empty name.
        var blank = MediaInfoTexts(sharedBy: [a, c])
        let opened = blank
        blank.name = ""
        project.editInfo(ofAssets: [a.id, c.id], blank.edit(from: opened))
        #expect(project.mediaClip(id: c.id)?.givenName == "")
        #expect(project.mediaClip(id: c.id)?.name == "Untitled")
        // Its episode was cleared above too.
        #expect(project.mediaClip(id: a.id)?.name == "Untitled")
        #expect(MediaInfoTexts(sharedBy: [project.mediaClip(id: a.id)].compactMap { $0 }).name == "")
    }

    /// Under a season's heading the label leaves the season out, and with
    /// the episode standing in for the name it leaves the episode out.
    @Test func labelsLeaveOutWhatIsShownElsewhere() {
        let info = MediaInfo(season: 1, episode: 5, order: 2)
        #expect(info.label == "S01 E05 · #2")
        #expect(info.label(showingSeason: false) == "E05 · #2")
        #expect(info.label(showingSeason: false, showingEpisode: false) == "#2")
        #expect(MediaInfo(season: 1).label(showingSeason: false) == nil)
    }

    @Test func detectingEpisodesKeepsASeriesAlreadySet() {
        var project = EditingProject.empty
        var named = Self.clip("show.s01e02.mkv")
        named.info = MediaInfo(series: "My Show", summary: "Kept")
        let fresh = Self.clip("Other Show 2x05.mov")
        let plain = Self.clip("Interview.mov")
        project.clips = [named, fresh, plain]
        #expect(project.detectEpisodes(inAssets: [named.id, fresh.id, plain.id]) == 2)
        #expect(project.mediaClip(id: named.id)?.info == MediaInfo(series: "My Show", season: 1, episode: 2, summary: "Kept"))
        #expect(project.mediaClip(id: fresh.id)?.info == MediaInfo(series: "Other Show", season: 2, episode: 5))
        #expect(project.mediaClip(id: plain.id)?.info.isEmpty == true)
        #expect(project.seriesNames == ["My Show", "Other Show"])
    }

    @Test func seriesNamesAreEachOnceAsFirstSpelled() {
        var project = EditingProject.empty
        var a = Self.clip("a"), b = Self.clip("b"), c = Self.clip("c")
        a.info.series = "the office"
        b.info.series = "The Office"
        c.info.series = "Archer"
        project.clips = [a, b, c]
        #expect(project.seriesNames == ["Archer", "the office"])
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
