import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

@Suite struct PlacingMediaTests {
    private func t(_ frame: Int64) -> CMTime { CMTime(value: frame, timescale: 24) }

    private func video(_ name: String) -> MediaClip {
        MediaClip(name: name, kind: .video, url: nil, duration: t(240), frameRate: 24, colorSpace: .rec709, codecName: "Test")
    }

    private func audio(_ name: String) -> MediaClip {
        MediaClip(name: name, kind: .audio, url: nil, duration: t(240), frameRate: 0, colorSpace: .rec709, codecName: "Test", hasAudio: true)
    }

    private func still(_ name: String) -> MediaClip {
        MediaClip(
            name: name, kind: .image, url: nil, duration: MediaClip.stillLength, frameRate: 0, colorSpace: .rec709, codecName: "PNG"
        )
    }

    /// Stills dropped where there is less room than they last are cut short
    /// to it, and nothing after them moves; where there is none, or for
    /// footage, the clips after make room as they did.
    @Test func stillsAreCutShortToTheRoomThereIs() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID, layer = UUID()
        project.timelines[0].frameRate = 24
        let a = video("A"), one = still("One"), two = still("Two")
        project.clips = [a, one, two]
        func clip(at start: Int64, _ length: Int64) -> TimelineClip {
            TimelineClip(source: .media(a.id), startOffset: t(start), trimStart: .zero, trimEnd: t(length))
        }
        project.timelines[0].layers = [TimelineLayer(id: layer, customName: nil, kind: .video, clips: [clip(at: 0, 48), clip(at: 60, 48)])]
        func piece(_ media: MediaClip, _ frames: Int64 = 120) -> MediaPiece { MediaPiece(assetID: media.id, start: .zero, end: t(frames)) }
        func dropped(_ pieces: [MediaPiece], at frame: Int64) -> [[Int]]? {
            var copy = project
            guard copy.addPieces(pieces, intoLayer: layer, in: main, at: t(frame)) != nil else { return nil }
            return copy.timeline(id: main)?.layer(id: layer)?.clips.map { clip in
                [clip.startOffset, clip.endOffset].map { Int(($0.seconds * 24).rounded()) }
            }
        }
        #expect(dropped([piece(one)], at: 48) == [[0, 48], [48, 60], [60, 108]])
        // From where it is dropped.
        #expect(dropped([piece(one)], at: 52) == [[0, 48], [52, 60], [60, 108]])
        // Inside a clip, at its near edge.
        #expect(dropped([piece(one)], at: 40) == [[0, 48], [48, 60], [60, 108]])
        // One short enough is left as it is, and after the last there is room.
        #expect(dropped([piece(one, 6)], at: 48) == [[0, 48], [48, 54], [60, 108]])
        #expect(dropped([piece(one)], at: 108) == [[0, 48], [60, 108], [108, 228]])
        // Several share it, the longer one most of it.
        #expect(dropped([piece(one, 90), piece(two, 30)], at: 48) == [[0, 48], [48, 57], [57, 60], [60, 108]])
        // No room at all.
        #expect(dropped([piece(one, 24)], at: 100) == [[0, 48], [60, 108], [108, 132]])
        #expect(dropped([piece(one, 24)], at: 62) == [[0, 48], [60, 84], [84, 132]])
        // Footage isn't cut.
        #expect(dropped([piece(a, 24)], at: 48) == [[0, 48], [48, 72], [72, 120]])
        // What is drawn while it is dragged is what it will be.
        #expect(project.landing(of: [piece(one)], onLayer: layer, in: main, at: t(50))?.map(\.endOffset) == [t(60)])
        #expect(project.pushedByPieces([piece(one)], onLayer: layer, in: main, at: t(50)).isEmpty)
    }

    /// A timeline dragged from the browser goes down embedded, on a new
    /// video layer or onto a layer at the drop time, as clips do; never into
    /// itself or a timeline it is drawn into.
    @Test func aTimelineDroppedOnAnotherIsEmbedded() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let scene = project.addTimeline(name: "Scene", frameSize: CGSize(width: 1920, height: 1080), frameRate: 24, colorSpace: .rec709)
        let a = video("A")
        project.clips = [a]
        _ = project.addPieces([MediaPiece(assetID: a.id, start: t(0), end: t(240))], intoTimeline: scene)
        let piece = MediaPiece.timeline(scene, from: t(24), to: t(72))

        let added = project.addPieces([piece], intoTimeline: main, at: t(12))
        let result = try #require(added)
        let layer = try #require(project.timeline(id: main)?.layer(id: result.layerID))
        #expect(layer.kind == .video)
        let clip = try #require(layer.clips.first)
        #expect(clip.source == .timeline(scene))
        #expect(clip.trimStart == t(24) && clip.trimEnd == t(72) && clip.startOffset == t(12))

        // Onto that layer, after the clip already there.
        let more = project.addPieces([piece], intoLayer: result.layerID, in: main, at: t(60))
        #expect(more?.count == 1)
        #expect(project.timeline(id: main)?.layer(id: result.layerID)?.clips.count == 2)

        // Not into itself, nor into Scene now that Main holds it.
        let ownPiece = MediaPiece.timeline(main, from: .zero, to: t(24))
        let intoItself = project.addPieces([ownPiece], intoTimeline: main)
        let intoChild = project.addPieces([ownPiece], intoTimeline: scene)
        #expect(intoItself == nil && intoChild == nil)
    }

    /// Timelines dragged onto another in the browser go in only when every
    /// one of them can: one that would hold the target spoils the drop.
    @Test func aDropOntoATimelineTakesAllOfItOrNothing() {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let size = CGSize(width: 1920, height: 1080)
        let verse = project.addTimeline(name: "Verse", frameSize: size, frameRate: 24, colorSpace: .rec709)
        let chorus = project.addTimeline(name: "Chorus", frameSize: size, frameRate: 24, colorSpace: .rec709)
        let a = video("A")
        project.clips = [a]
        _ = project.addPieces([MediaPiece(assetID: a.id, start: t(0), end: t(48))], intoTimeline: verse)
        _ = project.addPieces([MediaPiece(assetID: a.id, start: t(0), end: t(48))], intoTimeline: chorus)
        _ = project.addPieces([MediaPiece(assetID: a.id, start: t(0), end: t(48))], intoTimeline: main)
        _ = project.embedTimeline(chorus, intoTimeline: main)
        let whole = { (id: UUID) in MediaPiece.timeline(id, from: .zero, to: project.timeline(id: id)!.duration) }

        #expect(project.canPlaceAll([whole(verse)], in: chorus))
        #expect(!project.canPlaceAll([], in: chorus))
        // Main holds Chorus, so it can't go inside it; nor can Verse with it.
        #expect(!project.canPlaceAll([whole(verse), whole(main)], in: chorus))
        #expect(!project.canPlaceAll([whole(chorus)], in: chorus))
    }

    @Test func piecesOfSeveralAssetsGoBackToBackOnOneLayerInTheOrderGiven() throws {
        var project = EditingProject.empty
        let a = video("A"), b = video("B")
        project.clips = [a, b]
        let pieces = [
            MediaPiece(assetID: b.id, start: t(0), end: t(24)),
            MediaPiece(assetID: a.id, start: t(48), end: t(60)),
        ]
        let added = project.addPieces(pieces, intoTimeline: project.rootTimelineID)
        let result = try #require(added)

        let layers = project.timelines[0].layers
        #expect(layers.count == 1)
        #expect(layers[0].id == result.layerID)
        #expect(layers[0].clips.map(\.source) == [.media(b.id), .media(a.id)])
        #expect(layers[0].clips.map(\.startOffset) == [t(0), t(24)])
        #expect(layers[0].clips.map(\.trimStart) == [t(0), t(48)])
    }

    @Test func soundAndPicturesTogetherLandAsOneRunAcrossTwoLayers() throws {
        var project = EditingProject.empty
        let v = video("V"), s = audio("S")
        project.clips = [v, s]
        let pieces = [
            MediaPiece(assetID: v.id, start: t(0), end: t(24)),
            MediaPiece(assetID: s.id, start: t(0), end: t(12)),
            MediaPiece(assetID: v.id, start: t(100), end: t(112)),
        ]
        let added = project.addPieces(pieces, intoTimeline: project.rootTimelineID)
        let result = try #require(added)

        let layers = project.timelines[0].layers
        #expect(layers.count == 2)
        let pictures = try #require(layers.first { $0.kind == .video })
        let sound = try #require(layers.first { $0.kind != .video })
        #expect(result.layerID == pictures.id)
        // Each piece keeps its place in the run: 0, 24, then 36.
        #expect(pictures.clips.map(\.startOffset) == [t(0), t(36)])
        #expect(sound.clips.map(\.startOffset) == [t(24)])
        #expect(result.clipIDs.count == 3)
    }

    @Test func aKindThatCantTakeEveryPieceAddsNothing() {
        var project = EditingProject.empty
        let v = video("V"), s = audio("S")
        project.clips = [v, s]
        let pieces = [MediaPiece(assetID: v.id, start: t(0), end: t(24)), MediaPiece(assetID: s.id, start: t(0), end: t(12))]
        let added = project.addPieces(pieces, intoTimeline: project.rootTimelineID, kind: .video)
        #expect(added == nil)
        #expect(project.timelines[0].layers.isEmpty)
    }

    @Test func anExistingLayerTakesEveryPieceOrNone() throws {
        var project = EditingProject.empty
        let v = video("V"), s = audio("S")
        project.clips = [v, s]
        let first = project.addPieces([MediaPiece(assetID: v.id, start: t(0), end: t(24))], intoTimeline: project.rootTimelineID)
        let layerID = try #require(first).layerID

        let mixed = [MediaPiece(assetID: v.id, start: t(0), end: t(24)), MediaPiece(assetID: s.id, start: t(0), end: t(12))]
        let refused = project.addPieces(mixed, intoLayer: layerID, in: project.rootTimelineID, at: t(100))
        #expect(refused == nil)
        #expect(project.timelines[0].layers[0].clips.count == 1)

        let added = project.addPieces([MediaPiece(assetID: v.id, start: t(48), end: t(60))], intoLayer: layerID, in: project.rootTimelineID, at: t(100))
        #expect(added?.count == 1)
        #expect(project.timelines[0].layers[0].clips.map(\.startOffset) == [t(0), t(100)])
    }

    @Test func theLandingPreviewShowsWhereADropWouldGoWithoutChangingAnything() throws {
        var project = EditingProject.empty
        let v = video("V"), s = audio("S")
        project.clips = [v, s]
        let first = project.addPieces([MediaPiece(assetID: v.id, start: t(0), end: t(48))], intoTimeline: project.rootTimelineID)
        let layerID = try #require(first).layerID
        let before = project

        let pieces = [MediaPiece(assetID: v.id, start: t(100), end: t(124))]
        // Dropped over the clip already there, it moves to the gap after it.
        let preview = try #require(project.landing(of: pieces, onLayer: layerID, in: project.rootTimelineID, at: t(24)))
        #expect(project == before)
        #expect(preview.map(\.startOffset) == [t(48)])

        var dropped = project
        let added = dropped.addPieces(pieces, intoLayer: layerID, in: project.rootTimelineID, at: t(24))
        let placed = dropped.timelines[0].layers[0].clips.filter { added?.contains($0.id) == true }
        #expect(placed.map(\.startOffset) == preview.map(\.startOffset))

        // Sound can't go on a video layer, so there is no preview there.
        let sound = [MediaPiece(assetID: s.id, start: t(0), end: t(24))]
        #expect(project.landing(of: sound, onLayer: layerID, in: project.rootTimelineID, at: t(100)) == nil)
    }

    @Test func mediaDroppedOnALayerPushesTheClipsAfterItAsAMoveWould() throws {
        var project = EditingProject.empty
        let v = video("V")
        project.clips = [v]
        let timelineID = project.rootTimelineID
        let first = project.addPieces([MediaPiece(assetID: v.id, start: t(0), end: t(48))], intoTimeline: timelineID)
        let layerID = try #require(first).layerID
        _ = project.addPieces([MediaPiece(assetID: v.id, start: t(0), end: t(24))], intoLayer: layerID, in: timelineID, at: t(60))
        // Clips at 0-48 and 60-84. Two pieces, 36 frames together, dropped
        // nearer the end of the first clip: they go at 48 and push the
        // second clip right just enough, from 60 to 84.
        let pieces = [MediaPiece(assetID: v.id, start: t(100), end: t(124)), MediaPiece(assetID: v.id, start: t(200), end: t(212))]
        let pushed = project.pushedByPieces(pieces, onLayer: layerID, in: timelineID, at: t(30))
        #expect(pushed.values.map(\.to) == [t(84)])

        let added = project.addPieces(pieces, intoLayer: layerID, in: timelineID, at: t(30))
        #expect(added?.count == 2)
        let starts = project.timelines[0].layers[0].clips.map(\.startOffset)
        #expect(starts == [t(0), t(48), t(72), t(84)])
    }

    @Test func aMoveAndADropOfTheSameLengthLandAlike() throws {
        var project = EditingProject.empty
        let v = video("V")
        project.clips = [v]
        let timelineID = project.rootTimelineID
        let first = project.addPieces([MediaPiece(assetID: v.id, start: t(0), end: t(48))], intoTimeline: timelineID)
        let layerID = try #require(first).layerID
        let timeline = try #require(project.timeline(id: timelineID))
        let others = timeline.layers[0].clips
        let move = try #require(project.insertion(lasting: t(24), frameLocked: true, among: others, in: timeline, at: t(10)))
        // Inside the clip, nearer its start: before it, pushing it 24 frames.
        #expect(move.start == t(0))
        #expect(move.push == t(24))
        let pushed = project.pushedByPieces([MediaPiece(assetID: v.id, start: t(0), end: t(24))], onLayer: layerID, in: timelineID, at: t(10))
        #expect(pushed.values.map(\.to) == [t(24)])
    }

    @Test func mutingSoundMutesOnlyVideoThatCarriesSound() throws {
        var project = EditingProject.empty
        var loud = video("Loud")
        loud.hasAudio = true
        let quiet = video("Quiet"), s = audio("S")
        project.clips = [loud, quiet, s]
        let pieces = [loud, quiet, s].map { MediaPiece(assetID: $0.id, start: t(0), end: t(24)) }
        let added = project.addPieces(pieces, intoTimeline: project.rootTimelineID, mutingSound: true)
        let ids = try #require(added).clipIDs
        let clips = project.timelines[0].layers.flatMap(\.clips)
        func muted(_ id: UUID) -> Bool? { clips.first { $0.id == id }?.soundMuted }
        #expect(muted(ids[0]) == true)
        #expect(muted(ids[1]) == false)
        // Sound on its own is what is wanted from the clip.
        #expect(muted(ids[2]) == false)
    }

    @Test func mutingSoundMutesVideoDroppedOnALayer() throws {
        var project = EditingProject.empty
        var loud = video("Loud")
        loud.hasAudio = true
        project.clips = [loud]
        let piece = MediaPiece(assetID: loud.id, start: t(0), end: t(24))
        let first = project.addPieces([piece], intoTimeline: project.rootTimelineID)
        let layerID = try #require(first).layerID
        let added = project.addPieces([piece], intoLayer: layerID, in: project.rootTimelineID, at: t(48), mutingSound: true)
        let id = try #require(added?.first)
        let clips = project.timelines[0].layers[0].clips
        #expect(clips.map(\.soundMuted) == clips.map { $0.id == id })
    }

    /// A drop goes on the layer it is over when it fits there, and on a new
    /// layer when it doesn't.
    @Test func aDropGoesOnItsLayerOrANewOne() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID, a = video("A"), sound = audio("S")
        project.clips = [a, sound]
        let piece = MediaPiece(assetID: a.id, start: t(0), end: t(48))
        let first = project.placePieces([piece], in: main, onLayer: nil, at: t(0))
        let layerID = try #require(first).layerID
        let onIt = project.placePieces([piece], in: main, onLayer: layerID, at: t(96))
        #expect(onIt?.layerID == layerID)
        // Sound doesn't suit a video layer.
        let beside = project.placePieces([MediaPiece(assetID: sound.id, start: t(0), end: t(48))], in: main, onLayer: layerID, at: t(0))
        let soundLayer = try #require(beside).layerID
        #expect(soundLayer != layerID)
        #expect(project.timeline(id: main)?.layer(id: soundLayer)?.kind.isAudio == true)
    }

    /// Clips of the clip bin leave it only once they are on the timeline.
    @Test func clipsLeaveTheBinOnlyWhenPlaced() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID, a = video("A")
        project.clips = [a]
        let stowed = project.stow([MediaPiece(assetID: a.id, start: t(0), end: t(48))])
        let unknown = MediaPiece(assetID: UUID(), start: t(0), end: t(48))
        let refused = project.placePieces([unknown], in: main, onLayer: nil, at: t(0), takingFromBin: stowed)
        #expect(refused?.clipID == nil)
        #expect(project.clipBin.map(\.id) == stowed)
        let placed = project.placePieces(project.binPieces(stowed), in: main, onLayer: nil, at: t(0), takingFromBin: stowed)
        #expect(placed != nil)
        #expect(project.clipBin.isEmpty)
    }

    // MARK: - Added at the playhead

    /// Two video layers, a clip of two seconds at the start of each.
    private struct Layered {
        var project = EditingProject.empty
        let video, sound: MediaClip
        let top = UUID(), bottom = UUID()
        var main: UUID { project.rootTimelineID }

        init(_ video: MediaClip, _ sound: MediaClip) {
            (self.video, self.sound) = (video, sound)
            project.clips = [video, sound]
            project.timelines[0].layers = [top, bottom].map { TimelineLayer(id: $0, customName: nil, kind: .video, clips: []) }
            for layer in [top, bottom] { project.addPieces([shot(48)], intoLayer: layer, in: main, at: .zero) }
        }

        func shot(_ frames: Int64) -> MediaPiece { MediaPiece(assetID: video.id, start: .zero, end: CMTime(value: frames, timescale: 24)) }
        func noise(_ frames: Int64) -> MediaPiece { MediaPiece(assetID: sound.id, start: .zero, end: CMTime(value: frames, timescale: 24)) }

        mutating func add(_ pieces: [MediaPiece], at frame: Int64) -> (layerID: UUID, clipID: UUID)? {
            project.addAtPlayhead(pieces, in: main, at: CMTime(value: frame, timescale: 24))
        }

        /// A layer's clips, as the frames they start and end at.
        func spans(_ layerID: UUID) -> [[Int]] {
            (project.timelines[0].layer(id: layerID)?.clips ?? []).map { clip in
                [clip.startOffset, clip.endOffset].map { Int(($0.seconds * 24).rounded()) }
            }
        }

        func layers(_ kind: LayerKind) -> [UUID] { project.timelines[0].layers.filter { $0.kind == kind }.map(\.id) }
    }

    @Test func addedWhereTheBottomLayerIsEmptyItStartsAtThePlayhead() {
        var edit = Layered(video("A"), audio("S"))
        let added = edit.add([edit.shot(24), edit.shot(12)], at: 60)
        #expect(added?.layerID == edit.bottom)
        #expect(edit.spans(edit.bottom) == [[0, 48], [60, 84], [84, 96]])
        #expect(edit.project.timelines[0].layers[1].clips[1].id == added?.clipID)
        // No layer is made, and the one over it is as it was.
        #expect(edit.layers(.video) == [edit.top, edit.bottom])
        #expect(edit.spans(edit.top) == [[0, 48]])
    }

    @Test func addedInsideAClipItGoesToTheNearerEdgeAndMakesRoom() {
        var edit = Layered(video("A"), audio("S"))
        _ = edit.add([edit.shot(24)], at: 48)
        #expect(edit.spans(edit.bottom) == [[0, 48], [48, 72]])
        // Nearer its end, then nearer its start.
        _ = edit.add([edit.shot(12)], at: 30)
        #expect(edit.spans(edit.bottom) == [[0, 48], [48, 60], [60, 84]])
        _ = edit.add([edit.shot(6)], at: 10)
        #expect(edit.spans(edit.bottom) == [[0, 6], [6, 54], [54, 66], [66, 90]])
        #expect(edit.layers(.video).count == 2)
        #expect(edit.spans(edit.top) == [[0, 48]])
    }

    @Test func addedPastTheEndItStaysAtThePlayhead() {
        var edit = Layered(video("A"), audio("S"))
        let added = edit.add([edit.shot(24)], at: 200)
        #expect(added?.layerID == edit.bottom)
        #expect(edit.spans(edit.bottom) == [[0, 48], [200, 224]])
    }

    /// The playhead rests inside a frame; sound could start there.
    @Test func addedSoundStartsOnThePlayheadsFrame() throws {
        var edit = Layered(video("A"), audio("S"))
        let added = edit.project.addAtPlayhead([edit.noise(24)], in: edit.main, at: CMTime(value: 1_003, timescale: 2_400))
        let layerID = try #require(added).layerID
        #expect(edit.project.timelines[0].layer(id: layerID)?.clips.map(\.startOffset) == [t(10)])
    }

    /// Sound goes on Sound layers, never on Music, which only the person
    /// puts there; and pictures on no adjustment layer.
    @Test func theBottomLayerIsOneThatTakesThePieces() throws {
        var edit = Layered(video("A"), audio("S"))
        edit.project.timelines[0].layers.append(TimelineLayer(customName: nil, kind: .music, clips: []))
        let first = edit.add([edit.noise(24)], at: 12), second = edit.add([edit.noise(24)], at: 48)
        let sound = try #require(first).layerID
        #expect(edit.layers(.sound) == [sound])
        #expect(second?.layerID == sound)
        #expect(edit.spans(sound) == [[12, 36], [48, 72]])

        var adjustment = TimelineLayer(customName: nil, kind: .video, clips: [])
        adjustment.isAdjustment = true
        edit.project.timelines[0].layers.append(adjustment)
        #expect(edit.project.bottomLayer(for: [edit.shot(24)], in: edit.main) == edit.bottom)
        edit.project.timelines[0].layers = [adjustment]
        #expect(edit.project.bottomLayer(for: [edit.shot(24)], in: edit.main) == nil)
        let under = edit.add([edit.shot(24)], at: 12)
        let made = try #require(under).layerID
        #expect(edit.layers(.video) == [adjustment.id, made])
    }

    /// No one layer takes both, so they go as they do dropped together:
    /// one run, on a new layer at the bottom of each area.
    @Test func picturesAndSoundAddedTogetherAreOneRunOnNewBottomLayers() throws {
        var edit = Layered(video("A"), audio("S"))
        let noise = edit.add([edit.noise(24)], at: 0)
        let run = edit.add([edit.shot(24), edit.noise(12), edit.shot(6)], at: 10)
        let first = try #require(noise).layerID, added = try #require(run)
        #expect(edit.layers(.video) == [edit.top, edit.bottom, added.layerID])
        #expect(edit.spans(added.layerID) == [[10, 34], [46, 52]])
        let sounds = edit.layers(.sound)
        #expect(sounds.count == 2 && sounds.first == first)
        #expect(sounds.last.map(edit.spans) == [[34, 46]])
        // Nothing there made room.
        #expect(edit.spans(edit.bottom) == [[0, 48]] && edit.spans(first) == [[0, 24]])
    }

    @Test func nothingIsAddedOfAnUnknownAsset() {
        var edit = Layered(video("A"), audio("S"))
        let before = edit.project
        let added = edit.add([edit.shot(24), MediaPiece(assetID: UUID(), start: t(0), end: t(24))], at: 10)
        #expect(added == nil)
        #expect(edit.project == before)
    }
}
