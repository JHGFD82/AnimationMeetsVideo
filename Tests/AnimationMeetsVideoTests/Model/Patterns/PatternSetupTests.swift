import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Patterns as timelines and clips (docs/pattern-designer.md, "A pattern"
/// and "On the timeline"), but for what they draw, which is in
/// `PatternSeamTests`, and what plays when, in `PatternClipTests`.
struct PatternSetupTests {
    static let second = CMTime(value: 1, timescale: 1)

    /// A project with a pattern holding a Solid and a circle.
    static func project(pattern frame: CGSize = CGSize(width: 1920, height: 1080), main: CGSize = CGSize(width: 1920, height: 1080)) -> (EditingProject, UUID) {
        var project = EditingProject.empty
        project.timelines[0].frameSize = frame
        let pattern = project.addPattern(name: "Pattern", like: project.timelines[0])
        project.timelines[0].frameSize = main
        project.editPattern(pattern) { $0.length = MediaClip.stillLength }
        _ = project.addShapeLayer(.solid, to: pattern)
        _ = project.addShapeLayer(.ellipse, to: pattern, from: second)
        return (project, pattern)
    }

    /// The plan of the only clip of the root timeline, with its stack.
    static func plan(_ project: EditingProject) async throws -> (PatternPlan, ClipStack) {
        var hosts: [TrackHost] = []
        let nodes = try await CompositionExporter.flatten(
            project: project, timelineID: project.rootTimelineID, visiting: [], nesting: NestingLimit(),
            window: CMTimeRange(start: .zero, duration: CMTime(value: 100, timescale: 1)), offset: .zero, outerVolume: [], rootClipID: nil, hosts: &hosts
        )
        let clip = try #require(nodes.first?.frozen())
        guard case .group(let group) = clip.content, let pattern = group.pattern else {
            throw CompositionError.emptyTimeline
        }
        return (pattern, clip.stack)
    }

    /// Where the point `at`, from the pattern's Center, is drawn in the
    /// frame of `project`'s root timeline at `time`.
    static func placed(_ at: CGPoint, _ project: EditingProject, time: CMTime = .zero) async throws -> CGPoint {
        let (plan, stack) = try await plan(project)
        let frame = project.timelines[0].frameSize
        let moves = stack.resolve(atRoot: time).placement.matrix
        return at.applying(plan.drawn(atRoot: time, in: stack).toFrame(frame).concatenating(moves))
    }

    static func set(_ kind: ControlKind, _ values: [Double], in effect: inout Effect) {
        effect.changeControl(kind) { $0.number = AnimatedValue(ComponentValue(values: values)); $0.enabled = true }
    }

    // MARK: Still and animated

    @Test func shapesTakeItsLengthAndLeaveItStill() throws {
        var (project, id) = Self.project()
        let pattern = try #require(project.timeline(id: id))
        #expect(pattern.duration == MediaClip.stillLength)
        #expect(pattern.layers.allSatisfy { $0.clips[0].startOffset == .zero && $0.clips[0].endOffset == pattern.duration })
        #expect(project.isStill(pattern))
        #expect(pattern.layers.map(\.cellReach) == [.overhangs, .cutToCell])
        project.setLength(ofPattern: id, to: CMTime(value: 2, timescale: 1))
        #expect(project.timeline(id: id)?.duration == CMTime(value: 2, timescale: 1))
        #expect(project.timeline(id: id)?.layers.allSatisfy { $0.clips[0].placedDuration == CMTime(value: 2, timescale: 1) } == true)
    }

    @Test func aNewPatternLastsAFrameAndSoDoesItsArt() throws {
        var project = EditingProject.empty
        let added = project.addNewPattern(like: project.timelines[0].id)
        let id = try #require(added), frame = project.timelines[0].frameDuration
        #expect(project.timeline(id: id)?.duration == frame)
        #expect(project.timeline(id: id)?.durationInFrames == 1)
        _ = project.addShapeLayer(.ellipse, to: id)
        let pattern = try #require(project.timeline(id: id))
        #expect(pattern.duration == frame && project.isStill(pattern))
        #expect(pattern.layers.flatMap(\.clips).map(\.placedDuration) == [frame])
    }

    @Test func anAnimatedPatternsLengthCanStillBeSet() throws {
        var project = EditingProject.empty
        let added = project.addNewPattern(like: project.timelines[0].id)
        let id = try #require(added), frame = project.timelines[0].frameDuration
        let shape = project.addShapeLayer(.ellipse, to: id)
        project.editPattern(id) { pattern in
            pattern.cell.changeControl(.offsetPosition) { $0.number.setAnimated(true, at: .zero) }
        }
        // Of one frame there is one picture, held as a still one's is.
        #expect(project.timeline(id: id).map(project.isStill) == true)
        let ten = CMTimeMultiply(frame, multiplier: 10)
        project.setLength(ofPattern: id, to: ten)
        #expect(project.timeline(id: id)?.durationInFrames == 10)
        #expect(project.timeline(id: id).map(project.isStill) == false)
        // A clip that begins later keeps its place, and a frame.
        let clipID = try #require(shape).clipID
        project.editClip(clipID, in: id) { $0.startOffset = CMTimeMultiply(frame, multiplier: 4) }
        project.setLength(ofPattern: id, to: frame)
        #expect(project.timeline(id: id)?.durationInFrames == 5)
    }

    /// A frame can't show keyframes, so frames are offered with the first one,
    /// wherever it is; not once there are some, nor where footage sets the
    /// length.
    @Test(arguments: [true, false]) func aKeyframedFrameIsOfferedMore(inItsCell: Bool) throws {
        var project = EditingProject.empty
        project.timelines[0].frameRate = 30
        let added = project.addNewPattern(like: project.timelines[0].id)
        let id = try #require(added), shape = project.addShapeLayer(.ellipse, to: id)
        let clipID = try #require(shape).clipID
        #expect(project.timeline(id: id)?.isOnePicture == true && project.timelines[0].isOnePicture == false)
        #expect(project.timeline(id: id).flatMap(project.framesToOffer) == nil)
        if inItsCell {
            project.editPattern(id) { $0.cell.changeControl(.offsetPosition) { $0.number.setAnimated(true, at: .zero) } }
        } else {
            project.editClip(clipID, in: id) { $0.effects[0].changeControl(.shapeSize) { $0.number.setAnimated(true, at: .zero) } }
        }
        let pattern = try #require(project.timeline(id: id))
        #expect(project.framesToOffer(pattern) == 30)
        project.setLength(ofPattern: id, to: CMTimeMultiply(pattern.frameDuration, multiplier: 30))
        let longer = try #require(project.timeline(id: id))
        #expect(longer.durationInFrames == 30 && !longer.isOnePicture && project.framesToOffer(longer) == nil)
    }

    @Test func soundIsOfferedOnlyWhereThereIsSome() throws {
        var project = EditingProject.empty
        let id = project.addPattern(name: "Pattern", like: project.timelines[0])
        #expect(project.offersSound(project.timelines[0]))
        #expect(project.timeline(id: id).map(project.offersSound) == false)
        let film = MediaClip(name: "Film", kind: .video, url: nil, duration: Self.second, frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422", hasAudio: true)
        project.importClip(film, intoTimeline: id)
        #expect(project.timeline(id: id).map(project.offersSound) == true)
    }

    @Test func footageSetsAPatternsLength() throws {
        var project = EditingProject.empty
        let id = project.addPattern(name: "Pattern", like: project.timelines[0])
        let shot = MediaClip(name: "Shot", kind: .video, url: nil, duration: Self.second, frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
        project.importClip(shot, intoTimeline: id)
        let pattern = try #require(project.timeline(id: id))
        #expect(project.shortestLength(of: pattern) == nil)
        project.setLength(ofPattern: id, to: CMTime(value: 2, timescale: 1))
        #expect(project.timeline(id: id) == pattern)
    }

    @Test func aFrameLongPatternKeepsAFrameAtASlowerRate() {
        var project = EditingProject.empty
        project.timelines[0].frameRate = 60
        let id = project.addPattern(name: "Pattern", like: project.timelines[0])
        project.updateTimeline(id) { $0.frameRate = 12 }
        #expect(project.timeline(id: id)?.durationInFrames == 1)
    }

    @Test func soundAloneCantGoInAPattern() throws {
        var project = EditingProject.empty
        let id = project.addPattern(name: "Pattern", like: project.timelines[0]), main = project.rootTimelineID
        let song = MediaClip(name: "Song", kind: .audio, url: nil, duration: Self.second, frameRate: 0, colorSpace: .rec709, codecName: "AAC", hasAudio: true)
        let film = MediaClip(name: "Film", kind: .video, url: nil, duration: Self.second, frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422", hasAudio: true)
        let inMain = project.importClip(song, intoTimeline: main)
        let songClip = try #require(inMain).clipID
        let asset = project.placeAsset(song.id, intoTimeline: id)
        #expect(asset == nil)
        let pieces = project.addPieces([MediaPiece(assetID: song.id, start: .zero, end: Self.second)], intoTimeline: id)
        #expect(pieces == nil)
        let bundle = try #require(project.clipBundle(songClip, in: main))
        #expect(!project.canPaste(bundle, into: id))
        // A video brings its own, which stays with it.
        let placed = project.importClip(film, intoTimeline: id)
        let layer = try #require(placed).layerID
        let detached = project.detachAudio(in: id, layer: layer)
        #expect(detached == nil)
        #expect(project.timeline(id: id)?.absentAreas == [.sound, .music])
        #expect(project.timeline(id: main)?.absentAreas == [])
    }

    @Test func anEmptyPatternsLengthIsWhatItsArtLasts() throws {
        var project = EditingProject.empty
        let added = project.addNewPattern(like: project.timelines[0].id)
        let id = try #require(added), two = CMTime(value: 2, timescale: 1)
        project.setLength(ofPattern: id, to: two)
        #expect(project.timeline(id: id)?.duration == two)
        // Kept in the file. One without a length, from when a new pattern
        // lasted a second, still does.
        let setup = try #require(project.timeline(id: id)?.pattern)
        #expect(ProjectFile.PatternEntry(setup).pattern.length == two)
        #expect(ProjectFile.PatternEntry(PatternSetup()).length == nil)
        #expect(ProjectFile.PatternEntry(PatternSetup()).pattern.length == Self.second)
        let fresh = project.addPattern(name: "Fresh", like: project.timelines[0])
        let one = try #require(project.timeline(id: fresh))
        let saved = try #require(one.pattern)
        #expect(ProjectFile.PatternEntry(saved).pattern.length == one.frameDuration)
        _ = project.addShapeLayer(.ellipse, to: id)
        #expect(project.timeline(id: id)?.duration == two)
    }

    /// The second is an empty pattern's only: a shorter loop of footage has
    /// no gap at its end.
    @Test func artShorterThanTheSecondIsNotFilledUp() throws {
        var project = EditingProject.empty
        let added = project.addNewPattern(like: project.timelines[0].id)
        let id = try #require(added), half = CMTime(value: 12, timescale: 24)
        let made = project.addShapeLayer(.ellipse, to: id)
        let art = try #require(made)
        project.editClip(art.clipID, in: id) { $0.trimEnd = half }
        #expect(project.timeline(id: id)?.duration == half)
    }

    enum Change: CaseIterable { case keyframe, cell, offset, late, short, wiggle, transition }

    @Test(arguments: Change.allCases) func whatEndsStillness(_ change: Change) throws {
        var (project, id) = Self.project()
        let clip = try #require(project.timeline(id: id)?.layers[0].clips[0])
        switch change {
        case .keyframe: project.editEffect(clip.effects[0].id, ofClip: clip.id, in: id) { $0.changeControl(.shapeSize) { $0.number.setAnimated(true, at: .zero) } }
        case .cell: project.editPattern(id) { $0.cell.changeControl(.cellSize) { $0.number.setAnimated(true, at: .zero) } }
        case .offset: project.editPattern(id) { $0.cell.changeControl(.offsetPosition) { $0.number.setAnimated(true, at: .zero) } }
        case .late: project.editClip(clip.id, in: id) { $0.startOffset = CMTime(value: 1, timescale: 24) }
        case .short: project.editClip(clip.id, in: id) { $0.trimEnd = Self.second }
        case .wiggle:
            let moving = try #require(EffectKind.all.first { Effect(kind: $0).changesOnItsOwn })
            project.editClip(clip.id, in: id) { $0.effects.append(Effect(kind: moving)) }
        case .transition: project.editClip(clip.id, in: id) { $0.transitionIn = ClipTransition(kind: .crossDissolve, duration: Self.second) }
        }
        let pattern = try #require(project.timeline(id: id))
        #expect(!project.isStill(pattern))
    }

    @Test func aStillPatternHasNoEnd() throws {
        var (project, id) = Self.project()
        project.setLength(ofPattern: id, to: Self.second)
        let embeddedPlaced = project.embedTimeline(id, intoTimeline: project.rootTimelineID)
        let placed = try #require(embeddedPlaced)
        var clip = try #require(project.clipAndLayer(placed.clipID, in: project.rootTimelineID)?.clip)
        #expect(clip.placedDuration == MediaClip.stillLength)
        #expect(project.afterItsEnd(of: clip) == nil && project.hasEndlessSource(clip))
        // Animated, it loops, at the length it has.
        project.editPattern(id) { $0.cell.changeControl(.offsetPosition) { $0.number.setAnimated(true, at: .zero) } }
        clip = try #require(project.clipAndLayer(placed.clipID, in: project.rootTimelineID)?.clip)
        #expect(project.afterItsEnd(of: clip) == .loop && project.hasEndlessSource(clip))
        #expect(clip.placedDuration == MediaClip.stillLength)
        // A keyframe in it is a change to what is built, unlike a value's.
        #expect(!project.canEmbed(id, into: id))
    }

    /// A new pattern, a frame long, dragged from the browser goes down as
    /// long as a still, on a layer or a new one; an animated one, or part of
    /// one, as long as it is.
    @Test func aPatternDraggedToATimelineCanBeSeenThere() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addNewPattern(like: main), text = project.addShapeLayer(.text, to: main)
        let id = try #require(added), layer = try #require(text).layerID, frame = project.timelines[0].frameDuration
        _ = project.addShapeLayer(.ellipse, to: id)
        let whole = MediaPiece.timeline(id, from: .zero, to: frame), later = CMTime(value: 20, timescale: 1)
        #expect(project.landing(of: [whole], onLayer: layer, in: main, at: later)?.map(\.placedDuration) == [MediaClip.stillLength])
        let onLayer = project.addPieces([whole], intoLayer: layer, in: main, at: later)
        let onNew = project.addPieces([whole], intoTimeline: main)
        for clipID in [try #require(onLayer?.first), try #require(onNew?.clipIDs.first)] {
            #expect(project.clipAndLayer(clipID, in: main)?.clip.placedDuration == MediaClip.stillLength)
        }
        let ten = CMTimeMultiply(frame, multiplier: 10)
        project.setLength(ofPattern: id, to: ten)
        project.editPattern(id) { $0.cell.changeControl(.offsetPosition) { $0.number.setAnimated(true, at: .zero) } }
        for length in [ten, CMTimeMultiply(frame, multiplier: 4)] {
            let placed = project.addPieces([.timeline(id, from: .zero, to: length)], intoTimeline: main)
            let clipID = try #require(placed?.clipIDs.first)
            #expect(project.clipAndLayer(clipID, in: main)?.clip.placedDuration == length)
        }
    }

    /// Nothing copied or dragged in gives a pattern of one frame a second
    /// one: each clip has a layer to itself.
    @Test func aPatternOfOneFrameStaysOne() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let made = project.addNewPattern(like: main), other = project.addNewPattern(like: main), text = project.addShapeLayer(.text, to: main)
        let id = try #require(made), piece = MediaPiece.timeline(try #require(other), from: .zero, to: project.timelines[0].frameDuration)
        let textID = try #require(text).clipID
        _ = project.addShapeLayer(.ellipse, to: piece.assetID)
        let empty = try #require(project.timeline(id: id)?.layers.first { $0.clips.isEmpty }).id
        let landed = project.addPieces([piece], intoLayer: empty, in: id, at: .zero)
        #expect(landed?.count == 1)
        #expect(project.landing(of: [piece], onLayer: empty, in: id, at: .zero) == nil)
        _ = project.duplicateClip(try #require(project.timeline(id: id)?.layer(id: empty)?.clips.first).id, in: id)
        let bundle = try #require(project.clipBundle(textID, in: main))
        _ = project.paste(bundle, in: id, onto: empty, at: CMTime(value: 2, timescale: 1))
        _ = project.paste(bundle, in: id, newLayer: .video, at: CMTime(value: 2, timescale: 1))
        let pattern = try #require(project.timeline(id: id))
        #expect(pattern.isOnePicture)
        #expect(pattern.layers.flatMap(\.clips).count == 4)
        #expect(pattern.layers.allSatisfy { $0.clips.count <= 1 })
    }

    @Test func aKeyframeInAStillPatternBuildsItAgain() throws {
        var (project, id) = Self.project()
        project.embedTimeline(id, intoTimeline: project.rootTimelineID)
        let still = StructureKey(project: project)
        project.editPattern(id) { Self.set(.offsetPosition, [3, 4], in: &$0.cell) }
        #expect(StructureKey(project: project) == still)
        project.editPattern(id) { $0.cell.changeControl(.offsetPosition) { $0.number.setAnimated(true, at: .zero) } }
        #expect(StructureKey(project: project) != still)
        project.editPattern(id) { $0.layout = .hexagon }
        #expect(StructureKey(project: project) != still)
    }

    // MARK: Three levels

    @Test func offsetContentsAndClipEachMoveIt() async throws {
        var (project, id) = Self.project()
        let embeddedClip = project.embedTimeline(id, intoTimeline: project.rootTimelineID)
        let clip = try #require(embeddedClip).clipID
        let root = project.rootTimelineID
        #expect(try await Self.placed(.zero, project) == CGPoint(x: 960, y: 540))
        project.editPattern(id) { Self.set(.offsetPosition, [10, 20], in: &$0.cell) }
        #expect(try await Self.placed(.zero, project) == CGPoint(x: 970, y: 560))
        project.editClip(clip, in: root) { clip in
            Self.set(.contentsPosition, [100, 0], in: &clip.effects[0])
            Self.set(.contentsScale, [200, 200], in: &clip.effects[0])
        }
        #expect(try await Self.placed(.zero, project) == CGPoint(x: 960 + 20 + 100, y: 540 + 40))
        project.editClip(clip, in: root) { clip in
            var transform = Effect(kind: .transform)
            Self.set(.position, [0, -5], in: &transform)
            clip.effects.append(transform)
        }
        #expect(try await Self.placed(.zero, project) == CGPoint(x: 1080, y: 575))
        // The bounds stayed where they were.
        let (plan, stack) = try await Self.plan(project)
        #expect(plan.drawn(atRoot: .zero, in: stack).bounds == CGSize(width: 1920, height: 1080))
    }

    @Test func aStrideOfContentsIsTheDistanceBetweenInstances() async throws {
        var (project, id) = Self.project(main: CGSize(width: 3840, height: 2160))
        project.editPattern(id) { pattern in
            Self.set(.cellSize, [200, 100], in: &pattern.cell)
            Self.set(.cellStagger, [50], in: &pattern.cell)
            Self.set(.offsetRotation, [90], in: &pattern.cell)
        }
        let embeddedClip = project.embedTimeline(id, intoTimeline: project.rootTimelineID)
        let clip = try #require(embeddedClip).clipID
        let home = try await Self.placed(.zero, project)
        let strides = try #require(project.timeline(id: id)?.pattern).resolved(at: .zero).geometry.strides
        let next = try await Self.placed(CGPoint(x: strides.1.dx, y: strides.1.dy), project)
        project.editClip(clip, in: project.rootTimelineID) { clip in
            clip.effects[0].changeControl(.contentsUnits) { $0.choice = ContentsUnits.strides.rawValue }
            Self.set(.contentsPosition, [0, 1], in: &clip.effects[0])
        }
        let moved = try await Self.placed(.zero, project)
        #expect(abs(moved.x - next.x) < 1e-6 && abs(moved.y - next.y) < 1e-6 && moved != home)
    }

    @Test(arguments: [
        (CGSize(width: 1920, height: 1080), 1.0), (CGSize(width: 3840, height: 2160), 2.0), (CGSize(width: 1080, height: 1080), 0.5625),
    ])
    func itFitsTheFrameItIsIn(_ main: CGSize, _ fit: Double) async throws {
        var (project, id) = Self.project(main: main)
        let embeddedClip = project.embedTimeline(id, intoTimeline: project.rootTimelineID)
        let clip = try #require(embeddedClip).clipID
        let (a, b) = (try await Self.placed(.zero, project), try await Self.placed(CGPoint(x: 100, y: 0), project))
        #expect(a == CGPoint(x: main.width / 2, y: main.height / 2) && abs(b.x - a.x - 100 * fit) < 1e-9)
        var (plan, stack) = try await Self.plan(project)
        #expect(plan.drawn(atRoot: .zero, in: stack).bounds == main)
        // Actual Size undoes it; a Size stays when the frame changes.
        project.setActualSize(ofPatternClips: [clip], in: project.rootTimelineID, at: { _ in .zero })
        let actual = try await Self.placed(CGPoint(x: 100, y: 0), project)
        #expect(abs(actual.x - a.x - 100) < 0.02)
        project.editClip(clip, in: project.rootTimelineID) { Self.set(.patternSize, [300, 200], in: &$0.effects[0]) }
        project.timelines[0].frameSize = CGSize(width: 640, height: 360)
        (plan, stack) = try await Self.plan(project)
        #expect(plan.drawn(atRoot: .zero, in: stack).bounds == CGSize(width: 300, height: 200))
    }

    /// Its speed is the pattern's: Contents reach where they were going in
    /// the same time, forwards or back.
    @Test(arguments: [200.0, 50, -100, -200]) func speedLeavesContentsAlone(speed: Double) async throws {
        var (project, id) = Self.project()
        project.editPattern(id) { $0.cell.changeControl(.offsetPosition) { $0.number.setAnimated(true, at: .zero) } }
        let embeddedClip = project.embedTimeline(id, intoTimeline: project.rootTimelineID)
        let clip = try #require(embeddedClip)
        let root = project.rootTimelineID
        project.editClip(clip.clipID, in: root) { clip in
            clip.effects[0].changeControl(.contentsPosition) { control in
                control.number = AnimatedValue(ComponentValue(values: [0, 0]), keyframes: [
                    Keyframe(time: Self.second, value: ComponentValue(values: [0, 0]), easeOut: KeyframeEase(influence: 0.9, speed: 0)),
                    Keyframe(time: CMTime(value: 2, timescale: 1), value: ComponentValue(values: [240, 0])),
                ])
            }
        }
        let times = [0.5, 1, 1.25, 1.5, 2, 2.25].map { CMTime(seconds: $0, preferredTimescale: 24) }
        func positions(_ project: EditingProject) async throws -> [CGFloat] {
            let (plan, stack) = try await Self.plan(project)
            return times.map { (plan.drawn(atRoot: $0, in: stack).contents.tx * 100).rounded() }
        }
        let before = try await positions(project)
        project.editTime(ofClip: clip.clipID, in: root, layer: clip.layerID) { $0.speed = AnimatedValue(speed) }
        #expect(try await positions(project) == before)
    }

    // MARK: Between projects

    @Test func pastingBringsThePatternAndKeepsTheProjectsOwn() throws {
        let (from, id) = { () -> (EditingProject, UUID) in
            var (project, id) = Self.project()
            let inner = project.addTimeline(name: "Inside", frameSize: CGSize(width: 64, height: 36), frameRate: 24, colorSpace: .rec709)
            _ = project.addShapeLayer(.ellipse, to: inner)
            project.embedTimeline(inner, intoTimeline: id)
            project.embedTimeline(id, intoTimeline: project.rootTimelineID)
            return (project, id)
        }()
        let clip = from.timelines[0].layers[0].clips[0]
        let bundle = try #require(from.clipBundle(clip.id, in: from.rootTimelineID))
        var other = EditingProject.empty
        #expect(other.differing(from: bundle.sources, copiedIn: bundle.timelineID).isEmpty)
        let pasted = other.paste(bundle, in: other.rootTimelineID, onto: nil, at: .zero)
        try #require(pasted != nil)
        #expect(other.timeline(id: id) == from.timeline(id: id) && other.timelines.count == 3)
        // Unchanged, it says nothing; changed, it is kept and named.
        #expect(other.differing(from: bundle.sources, copiedIn: bundle.timelineID).isEmpty)
        other.editPattern(id) { $0.layout = .hexagon }
        #expect(other.differing(from: bundle.sources, copiedIn: bundle.timelineID) == ["Pattern"])
        #expect(from.differing(from: bundle.sources, copiedIn: bundle.timelineID).isEmpty)
        other.paste(bundle, in: other.rootTimelineID, onto: nil, at: .zero)
        #expect(other.timeline(id: id)?.pattern?.layout == .hexagon && other.timelines.count == 3)

        let new = try #require(bundle.asNewPattern(in: other))
        let copied = other.paste(new, in: other.rootTimelineID, onto: nil, at: .zero)
        let placed = try #require(copied)
        let made = try #require(other.clipAndLayer(placed.clipID, in: other.rootTimelineID).flatMap { other.pattern(of: $0.clip) })
        #expect(made.name == "Pattern 2" && made.pattern?.layout == .grid && other.timelines.count == 5)
        // Nothing in the two has the same ID.
        func ids(_ timeline: Timeline) -> Set<UUID> {
            Set([timeline.id] + timeline.layers.flatMap { [$0.id] + $0.clips.flatMap { [$0.id] + $0.effects.map(\.id) } } + timeline.timelinesInside)
        }
        let kept = try #require(other.timeline(id: id)), inside = try #require(made.timelinesInside.first)
        #expect(ids(made).isDisjoint(with: ids(kept)))
        #expect(other.timelines.map(\.id).contains(inside))
    }

    @Test func numbersGoOnTheEndOfANameOnce() {
        var project = EditingProject.empty
        #expect(project.newPatternName() == "Pattern")
        project.addPattern(name: "Pattern", like: project.timelines[0])
        #expect(project.newPatternName() == "Pattern 2")
        project.addPattern(name: "Pattern 2", like: project.timelines[0])
        #expect(project.numberedName(like: "Pattern 2") == "Pattern 3")
    }

    @Test func itIsSavedWhole() async throws {
        var (project, id) = Self.project()
        project.editPattern(id) { pattern in
            pattern.layout = .hexagon
            Self.set(.cellPoint, [33], in: &pattern.cell)
            pattern.cell.changeControl(.cellStaggerAxis) { $0.choice = PatternCell.StaggerAxis.columns.rawValue }
            pattern.cell.changeControl(.offsetPosition) { control in
                control.number.setAnimated(true, at: .zero)
                control.number.set(ComponentValue(values: [40, 0]), at: Self.second)
            }
        }
        let embeddedClip = project.embedTimeline(id, intoTimeline: project.rootTimelineID)
        let clip = try #require(embeddedClip).clipID
        project.editClip(clip, in: project.rootTimelineID) { clip in
            clip.afterItsEnd = .hold
            Self.set(.patternSize, [300, 200], in: &clip.effects[0])
            clip.effects[0].changeControl(.contentsUnits) { $0.choice = ContentsUnits.strides.rawValue }
        }
        let url = FileManager.default.temporaryDirectory.appending(path: "amv-pattern-\(UUID().uuidString).amv")
        defer { try? FileManager.default.removeItem(at: url) }
        try await ProjectStore.save(project, to: url)
        let loaded = try await ProjectStore.load(from: url).project
        #expect(loaded.timelines == project.timelines)
    }

    // MARK: Shown

    @Test func brickAndHalfDropAreNamesForGrid() {
        var pattern = PatternSetup()
        #expect(pattern.arrangement == .layout(.grid))
        pattern.arrange(.halfDrop)
        #expect(pattern.arrangement == .halfDrop && pattern.layout == .grid)
        #expect(pattern.resolved(at: .zero).cell.stagger == 0.5 && pattern.resolved(at: .zero).cell.staggerAxis == .columns)
        pattern.arrange(.brick)
        #expect(pattern.arrangement == .brick && pattern.resolved(at: .zero).cell.staggerAxis == .rows)
        pattern.arrange(.layout(.hexagon))
        #expect(pattern.arrangement.name == "Hexagon" && pattern.freeControls == [.cellSize, .cellPoint, .cellCenter])
        pattern.arrange(.brick)
        pattern.arrange(.layout(.grid))
        #expect(pattern.arrangement == .layout(.grid) && pattern.resolved(at: .zero).cell.stagger == 0)
        pattern.arrange(.brick)
        pattern.cell.changeControl(.cellStagger) { $0.number.setAnimated(true, at: .zero) }
        #expect(pattern.arrangement == .layout(.grid))
    }

    @Test func aNewPatternHasABackgroundThatStopsAtTheCell() throws {
        var project = EditingProject.empty
        project.timelines[0].frameSize = CGSize(width: 800, height: 600)
        let made = project.addNewPattern(like: project.rootTimelineID)
        let id = try #require(made)
        let pattern = try #require(project.timeline(id: id))
        #expect(pattern.layers.map(\.cellReach) == [.overhangs, .cutToCell] && pattern.name == "Pattern")
        #expect(pattern.pattern?.resolved(at: .zero).cell.width == 200 && pattern.frameSize == CGSize(width: 800, height: 600))
    }

    /// The browser's picture of a pattern is the pattern finished, as large
    /// as its frame or its cell, not its art.
    @Test func itIsShownFinished() async throws {
        var (project, id) = Self.project()
        #expect(project.timeline(id: id)?.shownSize == CGSize(width: 1920, height: 1080))
        project.editPattern(id) { Self.set(.cellSize, [2400, 100], in: &$0.cell) }
        #expect(project.timeline(id: id)?.shownSize == CGSize(width: 2400, height: 1080))
        let shown = project.showing(id)
        #expect(shown.project.timeline(id: shown.timelineID)?.frameSize == CGSize(width: 2400, height: 1080))
        #expect(project.showing(project.rootTimelineID).timelineID == project.rootTimelineID)
        // A pixel of it is a pixel of the picture.
        let clip = try #require(shown.project.timeline(id: shown.timelineID)?.layers[0].clips[0])
        #expect(ResolvedPlacement(clip.patternPlacement, at: .zero).scale.allSatisfy { abs($0 - 100) < 1e-9 })
    }

    @Test func anotherColorSpaceIsSaidOnce() throws {
        var (project, id) = Self.project()
        #expect(project.colorSpaceNote(after: project) == nil)
        let before = project
        project.embedTimeline(id, intoTimeline: project.rootTimelineID)
        #expect(project.colorSpaceNote(after: before) == nil)
        let matched = project
        let other = try #require(ProjectColorSpace.allCases.first { $0 != project.timelines[0].colorSpace })
        project.updateTimeline(id) { $0.colorSpace = other }
        #expect(project.colorSpaceNote(after: matched)?.contains(other.rawValue) == true)
        #expect(project.colorSpaceNote(after: project) == nil)
    }

    @Test func theNoteNamesEverythingThatDiffers() throws {
        var (from, id) = Self.project()
        from.embedTimeline(id, intoTimeline: from.rootTimelineID)
        let copied = from.clipBundle(from.timelines[0].layers[0].clips[0].id, in: from.rootTimelineID)
        let bundle = try #require(copied)
        var other = EditingProject.empty
        other.adopt(bundle.sources)
        #expect(other.differenceNote(pasting: [bundle, bundle]) == nil)
        other.editPattern(id) { $0.layout = .hexagon }
        let note = try #require(other.differenceNote(pasting: [bundle, bundle]))
        #expect(note.contains("\u{201C}Pattern\u{201D}, which differs") && note.contains("Paste as New Pattern"))
        // Two clips of one pattern are two of one new pattern.
        let new = try #require([bundle, bundle].asNewPatterns(in: other))
        #expect(new[0].clip.source == new[1].clip.source && new[0].clip.source != bundle.clip.source)
        #expect(new[0].pattern?.name == "Pattern 2")
    }

    // MARK: Editing

    @Test func theFirstArtGoesOnTheLayersItStartsWith() throws {
        var project = EditingProject.empty
        let made = project.addNewPattern(like: project.rootTimelineID)
        let id = try #require(made), layers = project.timeline(id: id)?.layers.map(\.id)
        _ = project.addShapeLayer(.solid, to: id)
        _ = project.addShapeLayer(.ellipse, to: id)
        #expect(project.timeline(id: id)?.layers.map(\.id) == layers)
        #expect(project.timeline(id: id)?.layers.map { $0.clips[0].effects[0].kind } == [.ellipse, .solid])
        _ = project.addShapeLayer(.star, to: id)
        #expect(project.timeline(id: id)?.layers.count == 3 && project.timeline(id: id)?.layers[0].cellReach == .overhangs)
    }

    /// Its Pattern group is a pattern clip's for good, and no other's.
    @Test func thePatternGroupStaysItsClipsOwn() throws {
        var (project, id) = Self.project()
        let root = project.rootTimelineID
        let embedded = project.embedTimeline(id, intoTimeline: root)
        let clip = try #require(embedded).clipID
        let shape = project.addShapeLayer(.star, to: root)
        let other = try #require(shape).clipID
        func effects(_ id: UUID) -> [Effect] { project.clipAndLayer(id, in: root)?.clip.effects ?? [] }
        let group = try #require(effects(clip).first)
        #expect(project.bundle(ofEffects: nil, fromClip: clip, in: root) == nil)
        let blur = project.addEffect(.transform, toClip: clip, in: root)
        project.moveEffect(try #require(blur), ofClip: clip, in: root, toIndex: 0)
        #expect(effects(clip).map(\.kind) == [.patternClip, .transform])
        project.removeEffect(group.id, fromClip: clip, in: root)
        project.duplicateEffect(group.id, ofClip: clip, in: root)
        #expect(effects(clip).map(\.kind) == [.patternClip, .transform] && effects(clip).first?.id == group.id)
        project.editClip(other, in: root) { $0.effects.append(group) }
        #expect(effects(other).map(\.kind) == [.star])
        #expect(project.addEffect(.patternClip, toClip: other, in: root) == nil)
    }

    /// A clip that plays only a pattern's sound shows none of it, so has no
    /// Pattern group to set.
    @Test func aPatternsSoundAloneHasNoPatternGroup() throws {
        var (project, id) = Self.project()
        let embedded = project.embedTimeline(id, intoTimeline: project.rootTimelineID)
        let clip = try #require(embedded).clipID
        project.editClip(clip, in: project.rootTimelineID) { $0.streams = .audio }
        project.settlePatternClips()
        #expect(project.clipAndLayer(clip, in: project.rootTimelineID)?.clip.effects.isEmpty == true)
    }
}
