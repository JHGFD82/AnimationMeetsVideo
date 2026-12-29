import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

private func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }

/// Sections picked together, and with clips: moved, deleted and recolored
/// as one (docs/timeline.md, "Selecting several clips").
@Suite struct SectionGroupTests {
    /// Sections at 2–6, 6–10, 10–14 and 20–24, over a song from 0 to 40 and
    /// a shot at 30–32 with nothing under the song's end.
    private struct Stage {
        var project = EditingProject.empty
        var ids: [UUID] = []
        let song: UUID, shot: UUID
        var t: UUID { project.rootTimelineID }

        init(following: Bool = false) {
            let music = MediaClip(name: "Song", kind: .audio, url: nil, duration: seconds(60), frameRate: 0, colorSpace: .rec709, codecName: "AAC")
            let footage = MediaClip(name: "Shot", kind: .video, url: nil, duration: seconds(60), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
            project.addMedia(music)
            project.addMedia(footage)
            var clip = TimelineClip(source: .media(music.id), startOffset: .zero, trimStart: .zero, trimEnd: seconds(40))
            clip.streams = .audio
            song = clip.id
            let picture = TimelineClip(source: .media(footage.id), startOffset: seconds(30), trimStart: .zero, trimEnd: seconds(2))
            shot = picture.id
            project.timelines[0].layers = [
                TimelineLayer(customName: nil, kind: .video, clips: [picture]), TimelineLayer(customName: nil, kind: .music, clips: [clip]),
            ]
            for (name, start) in [("A", 2.0), ("B", 6), ("C", 10), ("D", 20)] {
                ids.append(project.addSection(named: name, in: t, from: seconds(start), to: seconds(start + 4))!)
            }
            if following { project.setSectionsFollowMusic(true, in: t) }
            project.followMusic(from: EditingProject.empty)
        }

        @discardableResult
        mutating func move(_ picked: [Int], clips: Set<UUID> = [], by delta: Double) -> Bool {
            let before = project
            let moved = project.moveClips(clips, sections: Set(picked.map { ids[$0] }), in: t, by: seconds(delta))
            project.followMusic(from: before)
            return moved
        }

        var spans: String {
            project.timelines[0].sections.map { "\($0.name)\(Int($0.start.seconds.rounded()))-\(Int($0.end.seconds.rounded()))" }.joined(separator: " ")
        }

        func start(_ clip: UUID) -> Double { project.clipAndLayer(clip, in: t)!.clip.startOffset.seconds }
    }

    @Test func sectionsThatMeetMoveTogether() {
        var stage = Stage()
        stage.move([1, 2], by: 3)
        #expect(stage.spans == "A2-6 B9-13 C13-17 D20-24")
        stage.move([0, 1, 2, 3], by: 5)
        #expect(stage.spans == "A7-11 B14-18 C18-22 D25-29")
    }

    /// As one alone, they stop at those they'd run into, and at zero.
    @Test func theyStopAtTheSectionsAroundThem() {
        var stage = Stage()
        stage.move([1, 2], by: 30)
        #expect(stage.spans == "A2-6 B12-16 C16-20 D20-24")
        stage.move([1, 2], by: -30)
        #expect(stage.spans == "A2-6 B6-10 C10-14 D20-24")
        let stuck = stage.move([1], by: 5)
        #expect(!stuck)
        stage.move([0, 1, 2, 3], by: -5)
        #expect(stage.spans == "A0-4 B4-8 C8-12 D18-22")
    }

    @Test func theyLandOnFrames() {
        var stage = Stage()
        stage.move([3], by: 1.01)
        #expect(stage.project.timelines[0].sections[3].start == CMTime(value: 21 * 24, timescale: 24))
    }

    @Test func sectionsAndClipsGoAsFarAsEachOther() {
        var stage = Stage()
        // D can go 6 s earlier, so the shot does too.
        stage.move([3], clips: [stage.shot], by: -8)
        #expect(stage.spans == "A2-6 B6-10 C10-14 D14-18" && stage.start(stage.shot) == 24)
        stage.move([3], clips: [stage.shot], by: 8)
        #expect(stage.spans == "A2-6 B6-10 C10-14 D22-26" && stage.start(stage.shot) == 32)
    }

    /// The song brings the sections that follow it, picked or not, once.
    @Test func aSongMovedWithSectionsThatFollowItBringsThemOnce() {
        var stage = Stage(following: true)
        stage.move([0, 1, 2, 3], clips: [stage.song], by: 5)
        #expect(stage.spans == "A7-11 B11-15 C15-19 D25-29")
        // Only two of them picked: the others aren't in their way.
        stage.move([1, 2], clips: [stage.song], by: 5)
        #expect(stage.spans == "A12-16 B16-20 C20-24 D30-34")
        #expect(stage.start(stage.shot) == 40)
    }

    @Test func undoNamesHowMany() {
        let stage = Stage()
        let two: Set<UUID> = [stage.ids[1], stage.ids[2]]
        var moved = stage.project
        moved.moveClips([], sections: two, in: stage.t, by: seconds(1))
        #expect(ProjectChange.step(from: stage.project, to: moved)?.name == "Move 2 Sections")
        var deleted = stage.project
        deleted.deleteSections(two, in: stage.t)
        #expect(ProjectChange.step(from: stage.project, to: deleted)?.name == "Delete 2 Sections")
        var colored = stage.project
        colored.setColor(BarColor(0xFF0000), ofSections: two, in: stage.t)
        #expect(ProjectChange.step(from: stage.project, to: colored)?.name == "Change Color of 2 Sections")
    }
}
