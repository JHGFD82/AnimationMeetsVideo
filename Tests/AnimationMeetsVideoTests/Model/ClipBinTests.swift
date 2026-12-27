import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// What the clip bin holds and in what order (docs/clip-bin.md).
@Suite struct ClipBinTests {
    private static func s(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }

    private static func media(_ name: String, season: Int? = nil, episode: Int? = nil, kind: MediaKind = .video) -> MediaClip {
        var clip = MediaClip(
            name: name, kind: kind, url: nil, duration: s(100), frameRate: 24, colorSpace: .rec709, codecName: "Stub"
        )
        clip.info = MediaInfo(series: season == nil ? nil : "Harbor Lights", season: season, episode: episode)
        return clip
    }

    private static func piece(_ clip: MediaClip, _ start: Double, _ end: Double) -> MediaPiece {
        MediaPiece(assetID: clip.id, start: s(start), end: s(end))
    }

    @Test func clipsAreInTheOrderOfTheirMedia() {
        let second = Self.media("B", season: 2, episode: 1), tenth = Self.media("C", season: 1, episode: 10)
        let ninth = Self.media("D", season: 1, episode: 9), loose = Self.media("A")
        var project = EditingProject.empty
        project.clips = [loose, second, tenth, ninth]
        project.stow([
            Self.piece(loose, 0, 5), Self.piece(second, 0, 5), Self.piece(tenth, 40, 50), Self.piece(tenth, 10, 20), Self.piece(ninth, 0, 5),
        ])
        let order = project.orderedClipBin
        #expect(order.map(\.assetID) == [ninth.id, tenth.id, tenth.id, second.id, loose.id])
        #expect(order.map(\.start.seconds) == [0, 10, 40, 0, 0])

        // An episode corrected moves its clips to their place.
        project.clips[2].info.episode = 1
        #expect(project.orderedClipBin.map(\.assetID).first == tenth.id)
    }

    @Test func theSameStretchIsntPutInTwice() {
        let clip = Self.media("A"), other = Self.media("B")
        var project = EditingProject.empty
        project.clips = [clip, other]
        let first = project.stow([Self.piece(clip, 1, 5), Self.piece(clip, 1, 5)])
        #expect(first.count == 1)
        // A frame's edge worked out two ways lands within half a frame.
        let near = project.stow([Self.piece(clip, 1.01, 5)])
        #expect(near.isEmpty)
        // Overlapping it, or of another file, is another clip.
        let others = project.stow([Self.piece(clip, 1, 6), Self.piece(clip, 2, 5), Self.piece(other, 1, 5)])
        #expect(others.count == 3)
        #expect(project.clipBin.count == 4)
    }

    @Test func onlyStretchesOfTheProjectsMediaGoIn() {
        let clip = Self.media("A"), sound = Self.media("Song", kind: .audio)
        var project = EditingProject.empty
        project.clips = [clip, sound]
        let refused = [
            MediaPiece.timeline(project.rootTimelineID, from: .zero, to: Self.s(2)), Self.piece(clip, 3, 3),
            Self.piece(Self.media("Elsewhere"), 0, 1),
        ]
        #expect(!refused.contains(where: project.canStow))
        let added = project.stow(refused + [Self.piece(sound, 0, 2)])
        #expect(added.count == 1)
    }

    @Test func theyAreUsedInTheBinsOrderWhateverOrderTheyWerePicked() {
        let clip = Self.media("A")
        var project = EditingProject.empty
        project.clips = [clip]
        let ids = project.stow([Self.piece(clip, 30, 40), Self.piece(clip, 0, 10), Self.piece(clip, 15, 20)])
        #expect(project.binPieces([ids[0], ids[1]]) == [Self.piece(clip, 0, 10), Self.piece(clip, 30, 40)])
        project.takeFromBin([ids[0], ids[1]])
        #expect(project.clipBin.map(\.id) == [ids[2]])
    }

    @Test func removingAFileTakesItsClipsOut() {
        let clip = Self.media("A"), other = Self.media("B")
        var project = EditingProject.empty
        project.clips = [clip, other]
        project.stow([Self.piece(clip, 0, 1), Self.piece(other, 0, 1)])
        // Being in the bin is no use of it, which removing would ask about.
        #expect(project.uses(of: .media(clip.id)).isEmpty)
        project.removeMedia([clip.id])
        #expect(project.clipBin.map(\.assetID) == [other.id])
    }

    /// The browser and the timeline's rows compare the structure, and draw
    /// nothing of the bin.
    @Test func theBinIsNoPartOfTheStructure() {
        let clip = Self.media("A")
        var project = EditingProject.empty
        project.clips = [clip]
        let before = project.structure
        project.stow([Self.piece(clip, 0, 1)])
        #expect(project.structure == before)
    }
}
