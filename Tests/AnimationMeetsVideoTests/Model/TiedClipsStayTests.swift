import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

private func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }

/// A minute of song under layers of footage, edited as the editor does:
/// each edit, then the clips following the music.
private struct Edit {
    var project = EditingProject.empty
    let footage = MediaClip(
        name: "Shot", kind: .video, url: nil, duration: seconds(30), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
    )
    let top = UUID(), bottom = UUID()
    let song: UUID
    var timelineID: UUID { project.rootTimelineID }

    init() {
        let asset = MediaClip(name: "Song", kind: .audio, url: nil, duration: seconds(60), frameRate: 0, colorSpace: .rec709, codecName: "AAC")
        project.addMedia(asset)
        project.addMedia(footage)
        var clip = TimelineClip(source: .media(asset.id), startOffset: .zero, trimStart: .zero, trimEnd: seconds(60))
        clip.streams = .audio
        song = clip.id
        project.timelines[0].layers = [
            TimelineLayer(id: top, customName: nil, kind: .video, clips: []),
            TimelineLayer(id: bottom, customName: nil, kind: .video, clips: []),
            TimelineLayer(customName: nil, kind: .music, clips: [clip]),
        ]
    }

    @discardableResult
    mutating func add(_ start: Double, _ end: Double, to layerID: UUID, follows: Bool = true) -> UUID {
        var clip = TimelineClip(source: .media(footage.id), startOffset: seconds(start), trimStart: .zero, trimEnd: seconds(end - start))
        clip.followsMusic = follows
        apply { project in
            project.updateLayer(layerID, in: project.rootTimelineID) {
                $0.clips.append(clip)
                $0.clips.sort { $0.startOffset < $1.startOffset }
            }
        }
        return clip.id
    }

    mutating func apply(_ change: (inout EditingProject) -> Void) {
        let before = project
        change(&project)
        project.followMusic(from: before)
    }

    func piece(_ length: Double) -> MediaPiece { MediaPiece(assetID: footage.id, start: .zero, end: seconds(length)) }

    func spans(_ layerID: UUID) -> [String] {
        project.timelines[0].layer(id: layerID)!.clips.map { String(format: "%g-%g", $0.startOffset.seconds, $0.endOffset.seconds) }
    }

    func start(_ id: UUID) -> Double? { project.clipAndLayer(id, in: timelineID)?.clip.startOffset.seconds }
}

/// Clips tied to the music hold their moments of it: whatever is put on
/// their layer goes where it fits around them (docs/timeline.md).
@Suite struct TiedClipsStayTests {
    @Test func aClipDraggedOverOthersOnItsLayerMovesNoneOfThem() {
        var edit = Edit()
        let t = edit.timelineID, layer = edit.bottom
        let moving = edit.add(0, 4, to: layer)
        for start in [4.0, 8, 12] { edit.add(start, start + 4, to: layer) }
        // Over the last of them, nearest where it was dropped is after it.
        edit.apply { $0.moveClip(moving, in: t, layer: layer, to: seconds(13)) }
        #expect(edit.spans(layer) == ["4-8", "8-12", "12-16", "16-20"])
        // Over the first of them, back where it came from.
        edit.apply { $0.moveClip(moving, in: t, layer: layer, to: seconds(0)) }
        edit.apply { $0.moveClip(moving, in: t, layer: layer, to: seconds(5)) }
        #expect(edit.spans(layer) == ["0-4", "4-8", "8-12", "12-16"])
    }

    @Test func aClipFromAnotherLayerFitsAroundThemOrStaysOnItsOwn() {
        var edit = Edit()
        let t = edit.timelineID, layer = edit.bottom
        let moving = edit.add(20, 23, to: edit.top)
        for start in [0.0, 4, 11, 15] { edit.add(start, start + 4, to: layer) }
        // Nothing free by 4-8 but the 3 s after it.
        let near = edit.project.resolvedMove(ofMoving: moving, in: t, layer: edit.top, onto: layer, to: seconds(6))
        #expect(near == ClipMove(start: seconds(8), pushFrom: seconds(8), push: .zero))
        #expect(edit.project.resolvedMove(ofMoving: moving, in: t, layer: edit.top, onto: layer, to: seconds(2)) == nil)
        let before = edit.project
        let top = edit.top
        edit.apply { $0.moveClip(moving, in: t, layer: top, onto: layer, to: seconds(2)) }
        #expect(edit.project == before)
        edit.apply { $0.moveClip(moving, in: t, layer: top, onto: layer, to: seconds(9)) }
        #expect(edit.spans(layer) == ["0-4", "4-8", "8-11", "11-15", "15-19"])
    }

    /// Dropped deep in a long clip, a short one goes to its nearer edge at
    /// either end, however far that is.
    @Test func aShortClipGoesBesideTheLongOneItWasDroppedIn() {
        var edit = Edit()
        let t = edit.timelineID
        let moving = edit.add(40, 41, to: edit.top)
        edit.add(10, 30, to: edit.bottom)
        func landing(_ time: Double) -> Double? {
            edit.project.resolvedMove(ofMoving: moving, in: t, layer: edit.top, onto: edit.bottom, to: seconds(time))?.start.seconds
        }
        #expect(landing(14) == 9)
        #expect(landing(26) == 30)
    }

    @Test func mediaBroughtInMovesNoneOfThem() throws {
        var edit = Edit()
        let t = edit.timelineID, layer = edit.bottom
        for start in [0.0, 4, 10, 14] { edit.add(start, start + 4, to: layer) }
        let project = edit.project
        // No room for 3 s: not shown landing there, nor added.
        #expect(project.landing(of: [edit.piece(3)], onLayer: layer, in: t, at: seconds(5)) == nil)
        #expect(project.pushedByPieces([edit.piece(3)], onLayer: layer, in: t, at: seconds(5)).isEmpty)
        var refused = project
        let none = refused.addPieces([edit.piece(3)], intoLayer: layer, in: t, at: seconds(5))
        #expect(none == nil && refused == project)
        // Two pieces of a second each go in the gap together.
        let pieces = [edit.piece(1), edit.piece(1)]
        #expect(project.landing(of: pieces, onLayer: layer, in: t, at: seconds(7))?.map(\.startOffset.seconds) == [8, 9])
        #expect(project.pushedByPieces(pieces, onLayer: layer, in: t, at: seconds(7)).isEmpty)
        edit.apply { _ = $0.addPieces(pieces, intoLayer: layer, in: t, at: seconds(7)) }
        #expect(edit.spans(layer) == ["0-4", "4-8", "8-9", "9-10", "10-14", "14-18"])
    }

    @Test func aGeneratorWithoutRoomGetsALayerAboveThem() throws {
        var edit = Edit()
        let t = edit.timelineID, layer = edit.bottom
        for start in [0.0, 4, 8] { edit.add(start, start + 4, to: layer) }
        var made: (layerID: UUID, clipID: UUID)?
        edit.apply { made = $0.addGenerator(.solid, to: t, onLayer: layer, at: seconds(2)) }
        let placed = try #require(made)
        #expect(placed.layerID != layer && edit.start(placed.clipID) == 2)
        #expect(edit.spans(layer) == ["0-4", "4-8", "8-12"])
    }

    @Test func aPasteOrDuplicateWithoutRoomGetsALayerOfItsOwn() throws {
        var edit = Edit()
        let t = edit.timelineID, layer = edit.bottom
        let first = edit.add(0, 4, to: layer)
        edit.add(4, 8, to: layer)
        edit.add(8, 12, to: layer)
        let bundle = try #require(edit.project.clipBundle(first, in: t))
        var pasted: (layerID: UUID, clipID: UUID)?
        edit.apply { pasted = $0.paste(bundle, in: t, onto: layer, at: seconds(5)) }
        let placed = try #require(pasted)
        #expect(placed.layerID != layer && edit.start(placed.clipID) == 5)
        var copy: UUID?
        edit.apply { copy = $0.duplicateClip(first, in: t) }
        #expect(edit.start(try #require(copy)) == 4)
        #expect(edit.spans(layer) == ["0-4", "4-8", "8-12"])
    }

    /// A copy leaves its clip where it is, so that is in its way too.
    @Test func aCopyDraggedOffATiedClipLandsClearOfIt() {
        var edit = Edit()
        let t = edit.timelineID, layer = edit.bottom
        let clip = edit.add(4, 8, to: layer)
        func copy(at time: Double) -> Double? {
            edit.project.resolvedMove(ofMoving: clip, in: t, layer: layer, to: seconds(time), copying: true)?.start.seconds
        }
        #expect(copy(at: 5) == 0 || copy(at: 5) == 8)
        #expect(copy(at: 7) == 8)
        edit.add(0, 4, to: layer)
        edit.add(8, 20, to: layer)
        #expect(copy(at: 5) == nil)
    }

    @Test func clipsPickedTogetherStopBesideThem() {
        var edit = Edit()
        let t = edit.timelineID, bottom = edit.bottom
        let picked: Set<UUID> = [edit.add(0, 2, to: edit.top), edit.add(0, 3, to: bottom)]
        edit.add(6, 10, to: bottom)
        #expect(edit.project.groupMoveDelta(picked, in: t, toward: seconds(4), across: nil) == seconds(3))
        edit.apply { $0.moveClips(picked, in: t, by: seconds(4)) }
        #expect(edit.spans(edit.top) == ["3-5"] && edit.spans(bottom) == ["3-6", "6-10"])
        // Past the middle, the nearer way is over it.
        edit.apply { $0.moveClips(picked, in: t, by: seconds(6)) }
        #expect(edit.spans(edit.top) == ["10-12"] && edit.spans(bottom) == ["6-10", "10-13"])
    }

    @Test func clipsTakenToAnotherLayerNeedRoomThere() throws {
        var edit = Edit()
        let t = edit.timelineID, bottom = edit.bottom
        let picked: Set<UUID> = [edit.add(5, 7, to: edit.top), edit.add(7, 9, to: edit.top)]
        for start in [0.0, 4, 8, 12] { edit.add(start, start + 4, to: bottom) }
        let shift = try #require(edit.project.timelines[0].layerShift(of: picked, with: edit.top, by: 1))
        #expect(edit.project.groupMoveDelta(picked, in: t, toward: .zero, across: shift) == nil)
        let before = edit.project
        edit.apply { $0.moveClips(picked, in: t, by: .zero, across: shift) }
        #expect(edit.project == before)
    }

    /// One set not to follow the music still makes room, going past any
    /// that stay.
    @Test func clipsNotTiedStillMakeRoom() {
        var edit = Edit()
        let t = edit.timelineID, bottom = edit.bottom, top = edit.top
        let moving = edit.add(20, 24, to: top)
        edit.add(2, 6, to: bottom, follows: false)
        edit.apply { $0.moveClip(moving, in: t, layer: top, onto: bottom, to: seconds(0)) }
        #expect(edit.spans(bottom) == ["0-4", "4-8"])
        edit.add(9, 12, to: bottom)
        edit.apply { $0.moveClips([moving], in: t, by: seconds(2)) }
        #expect(edit.spans(bottom) == ["2-6", "9-12", "12-16"])
    }

    @Test func clipsTiedToASongMovedWithThemAreNotInTheWay() {
        var edit = Edit()
        let t = edit.timelineID, bottom = edit.bottom, song = edit.song
        let picked = edit.add(0, 4, to: bottom)
        edit.add(4, 8, to: bottom)
        edit.apply { $0.moveClips([song, picked], in: t, by: seconds(3)) }
        #expect(edit.spans(bottom) == ["3-7", "7-11"])
    }

    @Test func aSpeedSetSlowerIsTrimmedAtTheNextTiedClip() throws {
        var edit = Edit()
        let t = edit.timelineID, layer = edit.bottom
        let slowed = edit.add(0, 4, to: layer)
        edit.add(4, 8, to: layer)
        edit.add(8, 12, to: layer)
        edit.apply { $0.editTime(ofClip: slowed, in: t, layer: layer) { $0.speed = AnimatedValue(50) } }
        #expect(edit.spans(layer) == ["0-4", "4-8", "8-12"])
        // Half as fast in the same room is half the footage.
        let clip = try #require(edit.project.clipAndLayer(slowed, in: t)?.clip)
        #expect(clip.trimStart == .zero && abs(clip.trimEnd.seconds - 2) < 0.001)
    }

    @Test func aSpeedSetFasterLeavesTheTiedClipsAfterIt() {
        var edit = Edit()
        let t = edit.timelineID, layer = edit.bottom
        let faster = edit.add(0, 4, to: layer)
        edit.add(4, 8, to: layer)
        edit.apply { $0.editTime(ofClip: faster, in: t, layer: layer) { $0.speed = AnimatedValue(200) } }
        #expect(edit.spans(layer) == ["0-2", "4-8"])
        // And back again in the room it left, all of it.
        edit.apply { $0.editTime(ofClip: faster, in: t, layer: layer) { $0.speed = AnimatedValue(100) } }
        #expect(edit.spans(layer) == ["0-4", "4-8"])
    }

    /// Clips not tied make room as before, as far as one that is.
    @Test func aRippleReachesTheFirstTiedClip() throws {
        var edit = Edit()
        let t = edit.timelineID, layer = edit.bottom
        let first = edit.add(0, 4, to: layer)
        edit.add(4, 6, to: layer, follows: false)
        edit.add(8, 12, to: layer)
        edit.add(13, 15, to: layer, follows: false)
        edit.apply { $0.applyTrimEdit(.ripple(.trailing), of: first, in: t, layer: layer, by: seconds(1)) }
        #expect(edit.spans(layer) == ["0-5", "5-7", "8-12", "13-15"])
        let result = try #require(edit.project.resolvedTrimEdit(.ripple(.trailing), of: first, in: t, layer: layer, by: seconds(5)))
        #expect(result.moved == seconds(1) && result.following?.before == seconds(8))
        edit.apply { $0.applyTrimEdit(.ripple(.trailing), of: first, in: t, layer: layer, by: seconds(-3)) }
        #expect(edit.spans(layer) == ["0-2", "2-4", "8-12", "13-15"])
    }

    @Test func aStartRippledOutStopsWithItsEndAtTheTiedClip() throws {
        var edit = Edit()
        let t = edit.timelineID, layer = edit.bottom
        let first = edit.add(0, 4, to: layer)
        edit.add(5, 8, to: layer)
        edit.apply { $0.editClip(first, in: t) { $0.trimStart = seconds(10); $0.trimEnd = seconds(14) } }
        edit.apply { $0.applyTrimEdit(.ripple(.leading), of: first, in: t, layer: layer, by: seconds(-3)) }
        #expect(edit.spans(layer) == ["0-5", "5-8"])
        #expect(edit.project.clipAndLayer(first, in: t)?.clip.trimStart == seconds(9))
    }

    @Test func aSlipOutOfFootageLeavesTheTiedClipsAfterIt() {
        var edit = Edit()
        let t = edit.timelineID, layer = edit.bottom
        let slipped = edit.add(0, 4, to: layer)
        edit.add(4, 8, to: layer)
        // Thirty seconds of footage, slipped to its last three.
        edit.apply { $0.slipClip(slipped, in: t, layer: layer, by: seconds(27)) }
        #expect(edit.spans(layer) == ["0-3", "4-8"])
    }

    /// Edits of every sort, at random: none moves a clip tied to the music
    /// that it isn't of, and none lands one clip on another.
    @Test(arguments: 0..<8) func nothingPutDownMovesOne(seed: Int) throws {
        var random = SeededGenerator(state: UInt64(seed) + 1)
        var edit = Edit()
        let t = edit.timelineID, layers = [edit.top, edit.bottom]
        for layer in layers {
            var at = 0.0
            while at < 50 {
                at += Double(Int.random(in: 0...2, using: &random)) * 0.5
                let length = Double(Int.random(in: 1...8, using: &random)) * 0.5
                edit.add(at, at + length, to: layer, follows: Int.random(in: 0..<6, using: &random) > 0)
                at += length
            }
        }
        for _ in 0..<60 {
            let footage = edit.project.timelines[0].layers.filter { $0.kind == .video }
            let from = try #require(footage.filter { !$0.clips.isEmpty }.randomElement(using: &random))
            let clip = try #require(from.clips.randomElement(using: &random))
            let onto = try #require(layers.randomElement(using: &random))
            let time = seconds(Double.random(in: 0...55, using: &random))
            let before = edit.project
            let held = footage.flatMap(\.clips).filter(\.isHeldByMusic)
            var moved: Set<UUID> = []
            let kind = Int.random(in: 0..<8, using: &random)
            let piece = edit.piece(Double.random(in: 0.5...5, using: &random))
            edit.apply { project in
                switch kind {
                case 0:
                    moved = [clip.id]
                    project.moveClip(clip.id, in: t, layer: from.id, onto: onto, to: time)
                case 1:
                    moved = Set(footage.flatMap(\.clips).map(\.id).shuffled(using: &random).prefix(3))
                    let shift = project.timelines[0].layerShift(of: moved, with: from.id, by: Int.random(in: -1...1, using: &random))
                    project.moveClips(moved, in: t, by: CMTimeSubtract(time, seconds(27)), across: shift)
                case 2: _ = project.addPieces([piece], intoLayer: onto, in: t, at: time)
                case 5:
                    moved = [clip.id]
                    let speed = Double.random(in: 20...400, using: &random)
                    project.editTime(ofClip: clip.id, in: t, layer: from.id) { $0.speed = AnimatedValue(speed) }
                case 6:
                    moved = [clip.id]
                    let edge: ClipEdge = Bool.random(using: &random) ? .leading : .trailing
                    project.applyTrimEdit(.ripple(edge), of: clip.id, in: t, layer: from.id, by: CMTimeSubtract(time, seconds(27)))
                case 7:
                    moved = [clip.id]
                    project.slipClip(clip.id, in: t, layer: from.id, by: CMTimeSubtract(time, seconds(27)))
                case 3: _ = project.clipBundle(clip.id, in: t).flatMap { project.paste($0, in: t, onto: onto, at: time) }
                default:
                    let ids = Set(footage.flatMap(\.clips).map(\.id).shuffled(using: &random).prefix(2))
                    project.copyClips(ids, in: t, by: CMTimeSubtract(time, seconds(27)))
                }
            }
            for clip in held where !moved.contains(clip.id) {
                #expect(edit.start(clip.id) == clip.startOffset.seconds, "edit \(kind)")
            }
            for layer in edit.project.timelines[0].layers {
                for (a, b) in zip(layer.clips, layer.clips.dropFirst()) { #expect(a.endOffset <= b.startOffset, "edit \(kind)") }
            }
            // Kept from filling up with layers.
            if edit.project.timelines[0].layers.count > 6 { edit.project = before }
        }
    }

    /// Added at the playhead among clips tied to the music, a clip fits in
    /// beside them or goes on a new layer under theirs.
    @Test func aClipAddedAtThePlayheadLeavesThemWhereTheyAre() {
        var edit = Edit()
        let t = edit.timelineID, layer = edit.bottom
        for start in [0.0, 4, 11] { edit.add(start, start + 4, to: layer) }
        let short = edit.piece(3), long = edit.piece(10)
        edit.apply { _ = $0.addAtPlayhead([short], in: t, at: seconds(7)) }
        #expect(edit.spans(layer) == ["0-4", "4-8", "8-11", "11-15"])
        edit.apply { _ = $0.addAtPlayhead([long], in: t, at: seconds(1)) }
        #expect(edit.spans(layer) == ["0-4", "4-8", "8-11", "11-15"])
        let video = edit.project.timelines[0].layers.filter { $0.kind == .video }.map(\.id)
        #expect(video.count == 3 && Array(video.prefix(2)) == [edit.top, layer])
        #expect(edit.spans(video[2]) == ["1-11"])
    }
}
