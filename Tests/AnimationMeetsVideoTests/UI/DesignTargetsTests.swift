import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The Design menu opens each designer on what is selected, and offers it
/// only when there is something it works on.
@MainActor
struct DesignTargetsTests {
    private func media(_ kind: MediaKind, url: URL? = nil) -> MediaClip {
        MediaClip(
            name: "Clip", kind: kind, url: url, duration: CMTime(value: 10, timescale: 1), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
    }

    @Test func nothingSelectedOffersNothing() {
        let project = EditingProject.empty
        #expect(DesignTargets.make(clips: [], in: project.rootTimelineID, of: project) == DesignTargets(timelineID: project.rootTimelineID))
    }

    @Test func aShapeOpensInMotionKeyframeAndMask() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: main)
        let id = try #require(added).clipID
        let targets = DesignTargets.make(clips: [id], in: main, of: project)
        #expect(targets.motion == [id] && targets.mask == id)
        #expect(targets.keyframes == .init(clipID: id, control: nil))
        #expect(targets.song == nil && targets.pattern == nil)
        // Not while the Motion Designer has it open.
        #expect(DesignTargets.make(clips: [id], in: main, of: project, locked: [id]) == DesignTargets(timelineID: main))
    }

    @Test func aTextOpensInTheTextDesignerToo() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.text, to: main)
        let id = try #require(added).clipID
        let picked = UUID()
        #expect(DesignTargets.make(clips: [id], effect: picked, in: main, of: project).effects[.text] == .init(clipID: id, picked: picked))
        #expect(DesignTargets.make(clips: [id], in: main, of: project, locked: [id]).effects.isEmpty)
    }

    /// Text can join shapes, so it opens there as well as in its own.
    @Test func shapesAndTextOpenInTheShapeDesigner() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.star, to: main), words = project.addShapeLayer(.text, to: main)
        let id = try #require(added).clipID, wordsID = try #require(words).clipID
        #expect(DesignTargets.make(clips: [id], in: main, of: project).effects == [.shape: .init(clipID: id, picked: nil), .color: .init(clipID: id, picked: nil)])
        let forWords = DesignTargets.make(clips: [wordsID], in: main, of: project).effects
        #expect(forWords[.shape] == .init(clipID: wordsID, picked: nil) && forWords[.text] == .init(clipID: wordsID, picked: nil))
    }

    @Test func aWaveformOpensInTheWaveformDesigner() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.waveform, to: main)
        let id = try #require(added).clipID
        #expect(DesignTargets.make(clips: [id], in: main, of: project).effects == [.waveform: .init(clipID: id, picked: nil), .color: .init(clipID: id, picked: nil)])
    }

    /// The Color Designer opens on any clip with a picture, with no Color
    /// on it either, but not on sound.
    @Test func anyPictureOpensInTheColorDesigner() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let video = media(.video), song = media(.audio, url: URL(filePath: "/Song.wav"))
        project.addMedia(video)
        project.addMedia(song)
        let length = CMTime(value: 2, timescale: 1)
        let placed = project.addPieces([MediaPiece(assetID: video.id, start: .zero, end: length)], intoTimeline: main)
        let heard = project.addPieces([MediaPiece(assetID: song.id, start: .zero, end: length)], intoTimeline: main, kind: .music)
        let id = try #require(placed?.clipIDs.first), songID = try #require(heard?.clipIDs.first)
        #expect(DesignTargets.make(clips: [id], in: main, of: project).effects == [.color: .init(clipID: id, picked: nil)])
        #expect(DesignTargets.make(clips: [songID], in: main, of: project).effects.isEmpty)
    }

    /// The Keyframe Designer opens on the control selected in the effects
    /// panel; with only the effect, on the one of its controls that a
    /// method drives.
    @Test func theControlSelectedIsTheOneDesigned() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: main)
        let id = try #require(added).clipID
        func effect() throws -> Effect { try #require(project.clipAndLayer(id, in: main)?.clip.effects.first { $0.kind == .rectangle }) }
        let shape = try effect()
        let controls = EditingProject.designableControls(of: shape)
        let last = try #require(controls.last)
        try #require(controls.count > 1)
        func control(_ picked: UUID?) -> KeyframingTarget? {
            DesignTargets.make(clips: [id], effect: shape.id, control: picked, in: main, of: project).keyframes?.control
        }
        #expect(control(last.id) == .control(effectID: shape.id, controlID: last.id))
        #expect(control(nil) == .control(effectID: shape.id, controlID: controls[0].id))
        project.setKeyframing(.wiggler, driving: .control(effectID: shape.id, controlID: last.id), onClip: id, in: main)
        #expect(control(nil) == .control(effectID: shape.id, controlID: last.id))
    }

    /// Several clips open only in the Motion Designer, and only from one
    /// layer.
    @Test func severalClipsOpenInMotionOnly() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let video = media(.video)
        project.addMedia(video)
        let piece = MediaPiece(assetID: video.id, start: .zero, end: CMTime(value: 2, timescale: 1))
        let placed = project.addPieces([piece, piece], intoTimeline: main)
        let clips = try #require(placed).clipIDs
        let shape = project.addShapeLayer(.star, to: main)
        let other = try #require(shape).clipID
        let both = DesignTargets.make(clips: Set(clips), in: main, of: project)
        #expect(both.motion == Set(clips) && both.mask == nil && both.keyframes == nil)
        #expect(DesignTargets.make(clips: Set(clips + [other]), in: main, of: project) == DesignTargets(timelineID: main))
    }

    @Test func aSongOpensInBeatMatchOnly() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let song = media(.audio, url: URL(filePath: "/Song.wav"))
        project.addMedia(song)
        let piece = MediaPiece(assetID: song.id, start: .zero, end: CMTime(value: 10, timescale: 1))
        let placed = project.addPieces([piece], intoTimeline: main, kind: .music)
        let id = try #require(placed?.clipIDs.first)
        #expect(project.clipAndLayer(id, in: main)?.layer.kind == .music)
        let targets = DesignTargets.make(clips: [id], in: main, of: project)
        #expect(targets.song == song.id)
        #expect(targets.motion.isEmpty && targets.keyframes == nil && targets.mask == nil)
    }

    @Test func aPatternsClipOpensThePattern() throws {
        // With art in it: an empty timeline can't be placed.
        var (project, pattern) = PatternSetupTests.project()
        let main = project.rootTimelineID
        let placed = project.addPieces([.timeline(pattern, from: .zero, to: CMTime(value: 5, timescale: 1))], intoTimeline: main)
        let id = try #require(placed?.clipIDs.first)
        #expect(DesignTargets.make(clips: [id], in: main, of: project).pattern == .init(timelineID: pattern, clipID: id))
    }

    /// The transition selected, or else the one there is; not one of sound.
    @Test func theTransitionDesignerOpensOnTheOnePicked() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: main)
        let id = try #require(added).clipID
        #expect(DesignTargets.make(clips: [id], in: main, of: project).transition == nil)
        project.editClip(id, in: main) {
            $0.transitionIn = ClipTransition(kind: .wipe, duration: ClipTransition.defaultDuration)
            $0.transitionOut = ClipTransition(kind: .iris, duration: ClipTransition.defaultDuration)
        }
        #expect(DesignTargets.make(clips: [id], in: main, of: project).transition == .init(clipID: id, edge: .leading))
        #expect(DesignTargets.make(clips: [id], edge: .trailing, in: main, of: project).transition == .init(clipID: id, edge: .trailing))
        #expect(DesignTargets.make(clips: [id], in: main, of: project, locked: [id]).transition == nil)
    }
}
