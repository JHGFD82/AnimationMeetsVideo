import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

private func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 24_000) }

/// A 24 fps project with one four-second video clip at the start of the
/// timeline, holding a Transform.
private struct KeyframingFixture {
    var project = EditingProject.empty
    let timelineID: UUID
    let clipID: UUID
    let transformID: UUID

    init() {
        let media = MediaClip(
            name: "A.mov", kind: .video, url: URL(fileURLWithPath: "/dev/null"), duration: seconds(20), frameRate: 24,
            colorSpace: .rec709, codecName: "ProRes 422"
        )
        timelineID = project.rootTimelineID
        clipID = project.importClip(media, intoTimeline: timelineID)!.clipID
        let id = clipID
        project.editClip(id, in: timelineID) { $0.trimStart = .zero; $0.trimEnd = seconds(4); $0.startOffset = .zero }
        transformID = project.addEffect(.transform, toClip: clipID, in: timelineID)!
    }

    var clip: TimelineClip { project.clipAndLayer(clipID, in: timelineID)!.clip }
    func effect(_ id: UUID) -> Effect { clip.effect(id: id)! }
    var transform: Effect { effect(transformID) }

    func control(_ kind: ControlKind) -> EffectControl { transform.control(kind)! }
    func target(_ kind: ControlKind) -> KeyframingTarget { .control(effectID: transformID, controlID: control(kind).id) }

    /// The first component of a Transform control at `time` seconds.
    func value(_ kind: ControlKind, at time: Double, component: Int = 0) -> Double {
        control(kind).values(at: seconds(time))[component]
    }

    mutating func add(_ kind: EffectKind) -> UUID {
        project.addEffect(kind, toClip: clipID, in: timelineID)!
    }

    mutating func edit(_ id: UUID, _ change: (inout Effect) -> Void) {
        project.editEffect(id, ofClip: clipID, in: timelineID, change)
    }

    mutating func set(_ id: UUID, _ kind: ControlKind, to value: Double) {
        edit(id) { effect in
            guard let c = effect.controls.firstIndex(where: { $0.kind == kind }) else { return }
            effect.controls[c].setComponent(0, to: value, at: .zero)
        }
    }

    mutating func choose(_ id: UUID, _ kind: ControlKind, _ option: String) {
        edit(id) { effect in
            guard let c = effect.controls.firstIndex(where: { $0.kind == kind }) else { return }
            effect.controls[c].choice = option
        }
    }

    mutating func point(_ id: UUID, at kind: ControlKind, component: Int? = nil, combine: KeyframingCombine = .add) {
        let target = target(kind)
        edit(id) {
            $0.keyframing?.target = target
            $0.keyframing?.component = component
            $0.keyframing?.combine = combine
        }
    }

    /// Keyframes a Transform control's x (and y 0) by hand.
    mutating func keyframe(_ kind: ControlKind, _ points: [(Double, Double)]) {
        let transformID = transformID
        project.editClip(clipID, in: timelineID) { clip in
            guard let e = clip.effects.index(of: transformID),
                  let c = clip.effects[e].controls.firstIndex(where: { $0.kind == kind })
            else { return }
            let width = kind.defaultValues.count
            clip.effects[e].controls[c].number = AnimatedValue(
                ComponentValue(values: kind.defaultValues),
                keyframes: points.map { time, x in
                    Keyframe(time: seconds(time), value: ComponentValue(values: [x] + Array(repeating: 0, count: width - 1)))
                }
            )
        }
    }
}

@Suite struct KeyframingTests {
    @Test func aNewKeyframingEffectGoesOnTopAndWritesToTheFirstControlBelow() {
        var f = KeyframingFixture()
        let id = f.add(.oscillator)
        #expect(f.clip.effects.map(\.kind) == [.oscillator, .transform])
        #expect(f.effect(id).keyframing?.target == f.target(.position))
        #expect(f.control(.position).isAnimated)
        // It draws nothing itself.
        #expect(f.effect(id).isNoOp)
    }

    @Test func aSecondOneWritesToTheNextControlNoneWritesTo() {
        var f = KeyframingFixture()
        let first = f.add(.wiggler)
        let second = f.add(.oscillator)
        #expect(f.effect(first).keyframing?.target == f.target(.position))
        #expect(f.effect(second).keyframing?.target == f.target(.scale))
        #expect(f.control(.position).number.keyframes.allSatisfy { $0.generatedBy == first })
    }

    @Test func anOscillatorWritesASineWave() {
        var f = KeyframingFixture()
        let id = f.add(.oscillator)
        f.point(id, at: .rotation)
        #expect(abs(f.value(.rotation, at: 0.25) - 10) < 0.15)
        #expect(abs(f.value(.rotation, at: 0.5)) < 0.15)
        #expect(abs(f.value(.rotation, at: 0.75) + 10) < 0.15)
        let keyframes = f.control(.rotation).number.keyframes
        #expect(keyframes.allSatisfy { $0.generatedBy == id })
        // Fewer than the clip's 97 frames.
        #expect(keyframes.count < 97)
    }

    /// A component no control has, as a hand-edited project.json can give,
    /// changes no value: -1 passed the bound and indexed before the
    /// samples, a trap.
    @Test func aComponentOutOfRangeChangesNothing() {
        for component in [-1, 2, Int.min] {
            var f = KeyframingFixture()
            f.keyframe(.position, [(0, 0), (4, 100)])
            let times = [0.25, 1, 2.5]
            let before = times.map { (f.value(.position, at: $0), f.value(.position, at: $0, component: 1)) }
            let id = f.add(.oscillator)
            f.point(id, at: .position, component: component)
            for (time, (x, y)) in zip(times, before) {
                #expect(abs(f.value(.position, at: time) - x) < 0.6 && f.value(.position, at: time, component: 1) == y)
            }
        }
    }

    @Test func addRidesOnTheHandMadeMoveAndKeepsItsBase() {
        var f = KeyframingFixture()
        f.keyframe(.position, [(0, 0), (4, 100)])
        let id = f.add(.oscillator)
        f.point(id, at: .position, component: 0)
        let first = f.control(.position).number
        // Within the 0.5% tolerance of the curve's 100 px spread.
        #expect(abs(f.value(.position, at: 0.25) - 16.25) < 0.6)
        #expect(abs(f.value(.position, at: 1) - 25) < 0.6)
        // y is left alone.
        #expect(f.value(.position, at: 0.25, component: 1) == 0)
        // Made again from the original, not from the last result.
        f.set(id, .amplitude, to: 20)
        f.set(id, .amplitude, to: 10)
        #expect(f.control(.position).number == first)
    }

    @Test func multiplyScalesWhatIsThere() {
        var f = KeyframingFixture()
        let id = f.add(.oscillator)
        f.point(id, at: .scale, combine: .multiply)
        f.set(id, .amplitude, to: 30)
        #expect(abs(f.value(.scale, at: 0.25) - 130) < 0.5)
        #expect(abs(f.value(.scale, at: 0.75) - 70) < 0.5)
    }

    @Test func theSameSeedWigglesTheSameWay() {
        var f = KeyframingFixture()
        let id = f.add(.wiggler)
        let first = f.control(.position).number
        f.set(id, .seed, to: 2)
        let second = f.control(.position).number
        f.set(id, .seed, to: 1)
        #expect(second != first)
        #expect(f.control(.position).number == first)
        // Independent: x and y move apart.
        #expect(f.value(.position, at: 1.3) != f.value(.position, at: 1.3, component: 1))
    }

    @Test func aTargetAboveTheEffectIsStillDriven() {
        var f = KeyframingFixture()
        let id = f.add(.oscillator)
        f.point(id, at: .rotation)
        let made = f.control(.rotation).number
        // The stack doesn't show it, so where it sits doesn't matter.
        f.project.moveEffect(id, ofClip: f.clipID, in: f.timelineID, toIndex: 1)
        #expect(f.project.keyframingTargetIsReachable(f.effect(id), in: f.clip))
        f.set(id, .amplitude, to: 40)
        #expect(f.control(.rotation).number != made)
    }

    @Test func deletingTheEffectPutsTheTargetBack() {
        var f = KeyframingFixture()
        let id = f.add(.wiggler)
        #expect(f.control(.position).isAnimated)
        f.project.removeEffect(id, fromClip: f.clipID, in: f.timelineID)
        #expect(!f.control(.position).isAnimated)
        #expect(f.control(.position).number.value == ComponentValue(values: [0, 0]))
    }

    @Test func bakingLeavesPlainKeyframes() {
        var f = KeyframingFixture()
        let id = f.add(.wiggler)
        let made = f.control(.position).number.keyframes
        f.project.bakeKeyframing(id, ofClip: f.clipID, in: f.timelineID)
        #expect(f.clip.effects.map(\.kind) == [.transform])
        let baked = f.control(.position).number.keyframes
        #expect(baked.map(\.time) == made.map(\.time))
        #expect(baked.allSatisfy { $0.generatedBy == nil })
    }

    @Test func pointingElsewhereLeavesTheOldTargetsKeyframesPlain() {
        var f = KeyframingFixture()
        let id = f.add(.wiggler)
        f.point(id, at: .rotation)
        let position = f.control(.position).number
        #expect(position.isAnimated && position.keyframes.allSatisfy { $0.generatedBy == nil })
        #expect(f.control(.rotation).number.keyframes.allSatisfy { $0.generatedBy == id })
    }

    @Test func timeStepHoldsEachValue() {
        var f = KeyframingFixture()
        // One pixel a frame.
        f.keyframe(.position, [(0, 0), (4, 96)])
        let id = f.add(.timeStep)
        f.point(id, at: .position, component: 0)
        let frame = 1.0 / 24
        #expect(abs(f.value(.position, at: frame)) < 1e-6)
        #expect(abs(f.value(.position, at: 2 * frame) - 2) < 1e-6)
        #expect(abs(f.value(.position, at: 3 * frame) - 2) < 1e-6)
        f.set(id, .hold, to: 4)
        #expect(abs(f.value(.position, at: 7 * frame) - 4) < 1e-6)
    }

    @Test func looperCarriesTheKeyframesOnInEachMode() {
        var f = KeyframingFixture()
        f.keyframe(.position, [(0, 0), (1, 10)])
        let id = f.add(.looper)
        f.point(id, at: .position, component: 0)
        #expect(abs(f.value(.position, at: 1.5) - 5) < 0.1)
        f.choose(id, .loopMode, LoopMode.pingPong.rawValue)
        #expect(abs(f.value(.position, at: 1.25) - 7.5) < 0.1)
        f.choose(id, .loopMode, LoopMode.offset.rawValue)
        #expect(abs(f.value(.position, at: 1.5) - 15) < 0.1)
        f.choose(id, .loopMode, LoopMode.continue.rawValue)
        #expect(abs(f.value(.position, at: 2) - 20) < 0.1)
    }

    @Test func smootherSoftensAJump() {
        var f = KeyframingFixture()
        let frame = 1.0 / 24
        f.keyframe(.position, [(0, 0), (1 - frame, 0), (1, 100), (4, 100)])
        let id = f.add(.smoother)
        f.point(id, at: .position, component: 0)
        // Five frames centered on the jump: 0, 0, 100, 100, 100.
        #expect(abs(f.value(.position, at: 1) - 60) < 0.5)
        #expect(abs(f.value(.position, at: 0.5)) < 0.5)
    }

    @Test func overshootSwingsPastTheKeyframeAndSettles() {
        var f = KeyframingFixture()
        f.keyframe(.position, [(0, 0), (1, 100)])
        let id = f.add(.overshoot)
        f.point(id, at: .position, component: 0)
        let after = stride(from: 1.0, through: 2, by: 1.0 / 24).map { f.value(.position, at: $0) }
        #expect((after.max() ?? 0) > 102)
        #expect(abs(f.value(.position, at: 3.9) - 100) < 1)
        // Untouched before the keyframe it bounces from.
        #expect(abs(f.value(.position, at: 0.5) - 50) < 0.5)
    }

    /// What each Keyframing effect of `clip` says of its keyframes once
    /// something it reads has changed: the clip moved.
    private func freshnessOnceMoved(_ clip: TimelineClip, in project: EditingProject, _ timelineID: UUID) throws -> [KeyframingFreshness] {
        var moved = clip
        moved.startOffset = CMTimeAdd(clip.startOffset, seconds(1))
        let timeline = try #require(project.timeline(id: timelineID))
        return clip.effects.filter { $0.keyframing?.readPrint != nil }.map { project.keyframingFreshness(of: $0, in: moved, of: timeline) }
    }

    /// A copy's keyframes are marked as the copy's, and were then taken for
    /// ones edited by hand: Regenerate or Keep Edits was asked (F82).
    @Test func aCopysKeyframesAreItsOwn() throws {
        var f = KeyframingFixture()
        f.point(f.add(.wiggler), at: .position)
        #expect(try freshnessOnceMoved(f.clip, in: f.project, f.timelineID) == [.outOfDate])
        #expect(try freshnessOnceMoved(f.clip.duplicated(), in: f.project, f.timelineID) == [.outOfDate])

        // Edited by hand, the copy's are still that.
        let target = f.target(.position)
        let made = try #require(f.clip.number(of: target))
        var keyframes = made.keyframes
        keyframes[0].value.values[0] += 5
        let number = AnimatedValue(made.value, keyframes: keyframes)
        f.project.editClip(f.clipID, in: f.timelineID) { $0.setNumber(number, of: target) }
        #expect(try freshnessOnceMoved(f.clip.duplicated(), in: f.project, f.timelineID) == [.outOfDateWithEdits])
    }

    @Test func notesSayWhyNothingIsWritten() {
        var f = KeyframingFixture()
        let id = f.add(.beatKeys)
        let clip = f.clip, layer = f.project.clipAndLayer(f.clipID, in: f.timelineID)!.layer
        let timeline = f.project.timeline(id: f.timelineID)!
        // No layer to take beats from yet.
        #expect(f.project.note(forEffectAt: 0, in: clip, on: layer, of: timeline)?.dims == true)
        // One left driving nothing is taken away: it isn't in the stack to
        // point anywhere else.
        f.edit(id) { $0.keyframing?.target = nil }
        #expect(f.clip.effect(id: id) == nil)
        let wiggler = f.add(.wiggler)
        #expect(f.project.note(forEffectAt: 0, in: f.clip, on: layer, of: timeline) == nil)
        #expect(f.project.keyframingSummary(of: f.effect(wiggler), in: f.clip).hasPrefix("Wiggler, driving Transform · Position, "))
    }

    @Test func aRangeWritesOnlyBetweenItsEnds() {
        var f = KeyframingFixture()
        let id = f.add(.oscillator)
        f.point(id, at: .rotation)
        let clip = f.clip
        f.edit(id) { $0.keyframing?.setRange(start: seconds(1), in: clip) }
        f.edit(id) { $0.keyframing?.setRange(end: seconds(2), in: clip) }
        #expect(f.effect(id).keyframing?.range == CMTimeRange(start: seconds(1), end: seconds(2)))
        #expect(abs(f.value(.rotation, at: 1.25) - 10) < 0.15)
        #expect(f.value(.rotation, at: 0.5) == 0)
        #expect(f.value(.rotation, at: 3) == 0)
        // An end before the start is refused; both at the clip's is no range.
        f.edit(id) { $0.keyframing?.setRange(end: seconds(0.5), in: clip) }
        #expect(f.effect(id).keyframing?.range?.end == seconds(2))
        f.edit(id) { $0.keyframing?.setRange(start: .zero, in: clip) }
        f.edit(id) { $0.keyframing?.setRange(end: seconds(4), in: clip) }
        #expect(f.effect(id).keyframing?.range == nil)
    }

    @Test func aDuplicateWaitsForATargetOfItsOwn() {
        var f = KeyframingFixture()
        let id = f.add(.wiggler)
        let copy = f.project.duplicateEffect(id, ofClip: f.clipID, in: f.timelineID)!
        #expect(f.effect(copy).keyframing?.target == nil)
    }

    @Test func pastingFollowsTheTargetThatCameAlong() throws {
        var f = KeyframingFixture()
        _ = f.add(.wiggler)
        let media = MediaClip(
            name: "B.mov", kind: .video, url: URL(fileURLWithPath: "/dev/null"), duration: seconds(20), frameRate: 24,
            colorSpace: .rec709, codecName: "ProRes 422"
        )
        let other = f.project.importClip(media, intoTimeline: f.timelineID)!.clipID
        f.project.editClip(other, in: f.timelineID) { $0.trimStart = .zero; $0.trimEnd = seconds(4) }
        let bundle = try #require(f.project.bundle(ofEffects: nil, fromClip: f.clipID, in: f.timelineID))
        f.project.paste(bundle, ontoClip: other, in: f.timelineID)
        let pasted = try #require(f.project.clipAndLayer(other, in: f.timelineID)?.clip)
        let wiggler = pasted.effects[0], transform = pasted.effects[1]
        let position = try #require(transform.control(.position))
        #expect(wiggler.keyframing?.target == .control(effectID: transform.id, controlID: position.id))
        #expect(position.number.isAnimated && position.number.keyframes.allSatisfy { $0.generatedBy == wiggler.id })
    }
}

/// Beat Keys on a song whose beat map has a beat every half second, four to
/// a measure, on a Music layer of the same timeline.
@Suite struct BeatKeysTests {
    /// `shift` moves every beat later by that many seconds, off the frames.
    private func fixture(shift: Double = 0) -> (KeyframingFixture, layerID: UUID) {
        var f = KeyframingFixture()
        var song = MediaClip(
            name: "Song.wav", kind: .audio, url: URL(fileURLWithPath: "/dev/null"), duration: seconds(20), frameRate: 24,
            colorSpace: .rec709, codecName: "PCM"
        )
        song.hasAudio = true
        let beats = (1...30).map { MappedBeat(time: seconds(Double($0) * 0.5 + shift), position: ($0 - 1) % 4 + 1) }
        song.beatMap = BeatMap(sections: [BeatSection(kind: .consistent, start: .zero, end: seconds(20), isConfirmed: true, beats: beats)])
        f.project.clips.append(song)
        f.project.putOnMusicLayer([song.id])
        let layerID = f.project.timeline(id: f.timelineID)!.layers.last!.id
        return (f, layerID)
    }

    @Test func pulsesLandOnTheBeatsWithTheAccentOnTheOne() {
        var (f, layerID) = fixture()
        let id = f.add(.beatKeys)
        f.point(id, at: .rotation)
        f.edit(id) { $0.keyframing?.beatLayer = layerID }
        // The beat at 0.5 s is a downbeat; the one at 1 s isn't.
        #expect(abs(f.value(.rotation, at: 0.5) - 15) < 0.1)
        #expect(abs(f.value(.rotation, at: 1) - 10) < 0.1)
        // Gone by the next beat.
        #expect(abs(f.value(.rotation, at: 0.5 + 0.25 + 1.0 / 24)) < 0.1)
        let times = Set(f.control(.rotation).number.keyframes.map(\.time.seconds))
        #expect([0.5, 1.0, 1.5, 2.0].allSatisfy { times.contains($0) })
    }

    // F111: a pulse went on the first frame at or after its beat, already
    // decayed by the time since; at no decay a beat between frames, as
    // nearly every detected or confirmed beat is, was never seen. It goes
    // on the frame the beat goes on, as a cut snapped to the beat does:
    // the one it falls in, or the next for a beat in its last fifth (0.9
    // of a frame on, and 0.1 before).
    @Test(arguments: [0.24, 0.6, 0.78, -0.1])
    func aBeatBetweenFramesPulsesInFullOnTheFrameItGoesOn(phase: Double) {
        let frame = 1.0 / 24
        for decay in [250.0, 0] {
            var (f, layerID) = fixture(shift: phase * frame)
            let id = f.add(.beatKeys)
            f.point(id, at: .rotation)
            f.edit(id) { $0.keyframing?.beatLayer = layerID }
            f.set(id, .decay, to: decay)
            // The beat about 1 s (not a downbeat) goes on the frame at 1 s.
            let onFrame = (1.0 / frame).rounded() * frame
            #expect(abs(f.value(.rotation, at: onFrame) - 10) < 0.1, "phase \(phase), decay \(decay)")
            if decay == 0 { #expect(abs(f.value(.rotation, at: onFrame + frame)) < 0.1) }
        }
    }

    @Test func changingTheProjectsThresholdMakesTheKeyframesAgain() {
        let frame = 1.0 / 24
        for kind in [EffectKind.beatKeys, .strobeKeys] {
            var (f, layerID) = fixture(shift: 0.6 * frame)
            let id = f.add(kind)
            f.point(id, at: .rotation)
            f.edit(id) { $0.keyframing?.beatLayer = layerID }
            if kind == .strobeKeys { f.choose(id, .strobeTiming, StrobeTiming.beats.rawValue) }
            // 0.6 into the frame at 1 s: on that frame at 80%.
            #expect(abs(f.value(.rotation, at: 1) - 10) < 0.1, "\(kind)")
            #expect(abs(f.value(.rotation, at: 1 - frame)) < 0.5, "\(kind)")
            // And on the next at half.
            let before = f.project
            f.project.beatFraming = BeatFraming(threshold: 0.5)
            let remade = f.project.refreshKeyframing(after: before)
            #expect(remade)
            #expect(abs(f.value(.rotation, at: 1)) < 0.5, "\(kind)")
            #expect(abs(f.value(.rotation, at: 1 + frame) - 10) < 0.1, "\(kind)")
        }
    }

    @Test func aBeatJustBeforeTheRangePulsesOnItsFirstFrame() {
        let frame = 1.0 / 24
        // A range from 1 s, whose beat is a tenth of a frame before it.
        for kind in [EffectKind.beatKeys, .strobeKeys] {
            var (f, layerID) = fixture(shift: -0.1 * frame)
            let id = f.add(kind)
            f.point(id, at: .rotation)
            let clip = f.clip
            f.edit(id) {
                $0.keyframing?.beatLayer = layerID
                $0.keyframing?.setRange(start: seconds(1), in: clip)
            }
            if kind == .strobeKeys { f.choose(id, .strobeTiming, StrobeTiming.beats.rawValue) }
            #expect(abs(f.value(.rotation, at: 1) - 10) < 0.1, "\(kind)")
        }
    }

    // F108: Beat Keys was made again from the beats there were, so an edit
    // made before a project's detected beats loaded flattened it, into
    // the undo step and the autosave, and for good if they never came.
    @Test func beatKeysWaitsForDetectedBeatsRatherThanFlattening() throws {
        var f = KeyframingFixture()
        var song = MediaClip(
            name: "Song.wav", kind: .audio, url: URL(fileURLWithPath: "/dev/null"), duration: seconds(20), frameRate: 24,
            colorSpace: .rec709, codecName: "PCM"
        )
        song.hasAudio = true
        f.project.clips.append(song)
        f.project.putOnMusicLayer([song.id])
        let layerID = f.project.timeline(id: f.timelineID)!.layers.last!.id
        let id = f.add(.beatKeys)
        f.point(id, at: .rotation)
        f.edit(id) { $0.keyframing?.beatLayer = layerID }
        func rotation() -> [Keyframe<ComponentValue>] { f.control(.rotation).number.keyframes }

        let detected = try BeatTrack(timescale: 1000, times: (1...7).map { Int64($0) * 500 }, beatsPerMinute: 120)
        f.project.regenerateKeyframes(ofEffect: id, onClip: f.clipID, in: f.timelineID, tracks: [song.id: detected])
        let written = rotation()
        #expect(written.count > 4)
        // The beats not in yet: what was written stays.
        f.project.regenerateKeyframes(ofEffect: id, onClip: f.clipID, in: f.timelineID, tracks: [:])
        #expect(rotation() == written)
        #expect(f.project.keyframingFreshness(of: f.effect(id), in: f.clip, of: f.project.timeline(id: f.timelineID)!, tracks: [song.id: detected]) != .outOfDateWithEdits)
        // Found to have none, it has nothing to pulse to.
        f.project.regenerateKeyframes(ofEffect: id, onClip: f.clipID, in: f.timelineID, tracks: [song.id: .none(timescale: 1000)])
        #expect(rotation().allSatisfy { abs($0.value.values[0]) < 1e-9 })
    }

    @Test func everyOtherDownbeatSkipsTheRest() {
        var (f, layerID) = fixture()
        let id = f.add(.beatKeys)
        f.point(id, at: .rotation)
        f.edit(id) { $0.keyframing?.beatLayer = layerID }
        f.choose(id, .beatSelection, BeatSelection.downbeats.rawValue)
        // Downbeats at 0.5, 2.5, 4.5 ...; every second one from the first.
        f.set(id, .everyBeats, to: 2)
        #expect(abs(f.value(.rotation, at: 0.5) - 10) < 0.1)
        #expect(abs(f.value(.rotation, at: 2.5)) < 0.1)
        #expect(abs(f.value(.rotation, at: 1)) < 0.1)
    }

    @Test func aClipAtHalfSpeedGetsItsPulsesOnTheBeatsAsHeard() {
        var (f, layerID) = fixture()
        f.project.editClip(f.clipID, in: f.timelineID) { $0.time.speed = AnimatedValue(50) }
        let id = f.add(.beatKeys)
        f.point(id, at: .rotation)
        f.edit(id) { $0.keyframing?.beatLayer = layerID }
        // The beat at 1 s of the timeline plays source 0.5 s.
        #expect(abs(f.value(.rotation, at: 0.5) - 10) < 0.1)
        #expect(abs(f.value(.rotation, at: 0.25) - 15) < 0.1)
    }
}

/// Keyframing effects noticing that what they read has changed.
@Suite struct KeyframingFreshnessTests {
    private func freshness(_ f: KeyframingFixture, _ id: UUID) -> KeyframingFreshness {
        f.project.keyframingFreshness(of: f.effect(id), in: f.clip, of: f.project.timeline(id: f.timelineID)!)
    }

    @Test func trimmingTheClipMakesTheKeyframesAgain() {
        var f = KeyframingFixture()
        let id = f.add(.oscillator)
        #expect(freshness(f, id) == .current)
        let idle = f.project.refreshKeyframing()
        #expect(!idle)
        f.project.editClip(f.clipID, in: f.timelineID) { $0.trimEnd = seconds(3) }
        #expect(freshness(f, id) == .outOfDate)
        let refreshed = f.project.refreshKeyframing()
        #expect(refreshed)
        #expect(freshness(f, id) == .current)
        #expect(f.control(.position).number.keyframes.last?.time.seconds == 3)
        // Nothing more to do.
        let again = f.project.refreshKeyframing()
        #expect(!again)
    }

    @Test func handEditsAreKeptUntilThePersonDecides() {
        var f = KeyframingFixture()
        let id = f.add(.oscillator)
        let made = f.control(.position).number
        let transformID = f.transformID
        f.project.editClip(f.clipID, in: f.timelineID) { clip in
            clip.effects[clip.effects.index(of: transformID)!].controls[0].number.set(ComponentValue(values: [500, 0]), at: seconds(1))
        }
        let edited = f.control(.position).number
        // Edited, but nothing it reads changed: still current.
        #expect(freshness(f, id) == .current)
        f.project.editClip(f.clipID, in: f.timelineID) { $0.trimEnd = seconds(3.5) }
        #expect(freshness(f, id) == .outOfDateWithEdits)
        f.project.refreshKeyframing()
        #expect(f.control(.position).number == edited)

        f.project.keepKeyframingEdits(id, ofClip: f.clipID, in: f.timelineID)
        #expect(freshness(f, id) == .current)
        #expect(f.control(.position).number == edited)

        f.project.editClip(f.clipID, in: f.timelineID) { $0.trimEnd = seconds(4) }
        #expect(freshness(f, id) == .outOfDateWithEdits)
        f.project.regenerateKeyframes(ofEffect: id, onClip: f.clipID, in: f.timelineID)
        #expect(freshness(f, id) == .current)
        #expect(f.control(.position).number == made)
    }

    /// Sets a keyframe by hand on the Transform's Position.
    private func keyPositionByHand(_ f: inout KeyframingFixture) {
        let transformID = f.transformID
        f.project.editClip(f.clipID, in: f.timelineID) { clip in
            clip.effects[clip.effects.index(of: transformID)!].controls[0].number.set(ComponentValue(values: [500, 0]), at: seconds(1))
        }
    }

    @Test func aHandEditOfADrivenControlIsToldApart() {
        var f = KeyframingFixture()
        let id = f.add(.oscillator)
        let made = f.project
        keyPositionByHand(&f)
        let edit = f.project.drivenKeyframesEdit(since: made)
        #expect(edit?.effectID == id)
        #expect(edit?.clipID == f.clipID)
        #expect(edit?.timelineID == f.timelineID)
        #expect(edit?.controlName == f.project.name(of: f.target(.position), in: f.clip))
        #expect(edit?.methodName == EffectKind.oscillator.name)
        // Deleting what it made is one too.
        var cleared = made
        let transformID = f.transformID
        cleared.editClip(f.clipID, in: f.timelineID) { clip in
            clip.effects[clip.effects.index(of: transformID)!].controls[0].number = AnimatedValue(ComponentValue(values: [0, 0]))
        }
        #expect(cleared.drivenKeyframesEdit(since: made)?.effectID == id)
        // A project opened in its place isn't an edit of this one.
        #expect(EditingProject.empty.drivenKeyframesEdit(since: made) == nil)
    }

    @Test func theMethodsOwnWritesAreNotHandEdits() {
        var f = KeyframingFixture()
        let id = f.add(.oscillator)
        let made = f.project
        // A setting changed, so its keyframes are made again.
        f.set(id, .amplitude, to: 20)
        #expect(f.control(.position).number != made.clipAndLayer(f.clipID, in: f.timelineID)?.clip.effect(id: f.transformID)?.control(.position)?.number)
        #expect(f.project.drivenKeyframesEdit(since: made) == nil)
        // A control nothing drives is edited as ever.
        var other = made
        let transformID = f.transformID
        other.editClip(f.clipID, in: f.timelineID) { clip in
            let e = clip.effects.index(of: transformID)!
            let c = clip.effects[e].controls.firstIndex { $0.kind == .rotation }!
            clip.effects[e].controls[c].setComponent(0, to: 45, at: seconds(1))
        }
        #expect(other.drivenKeyframesEdit(since: made) == nil)
        // Baking and taking the method away change the control, not by hand.
        var baked = made
        baked.bakeKeyframing(id, ofClip: f.clipID, in: f.timelineID)
        #expect(baked.drivenKeyframesEdit(since: made) == nil)
        var removed = made
        removed.removeEffect(id, fromClip: f.clipID, in: f.timelineID)
        #expect(removed.drivenKeyframesEdit(since: made) == nil)
        // And so does undoing its adoption, or adopting it.
        #expect(made.drivenKeyframesEdit(since: removed) == nil)
    }

    @Test func keyframesRewrittenWithTheClipAreNotHandEdits() {
        var f = KeyframingFixture()
        _ = f.add(.oscillator)
        let made = f.project
        // As joining two clips or nesting one does: the clip's extent and
        // every keyframe on it change together.
        f.project.editClip(f.clipID, in: f.timelineID) { clip in
            clip.trimEnd = seconds(3)
            clip.shiftSourceTimes(by: seconds(0.5))
        }
        #expect(f.control(.position).number != made.clipAndLayer(f.clipID, in: f.timelineID)?.clip.effect(id: f.transformID)?.control(.position)?.number)
        #expect(f.project.drivenKeyframesEdit(since: made) == nil)
    }

    @Test func drawingOutAShapesStartKeepsItsDrivenKeyframesInPlace() {
        var f = KeyframingFixture()
        f.project.editClip(f.clipID, in: f.timelineID) { $0.source = .graphic; $0.startOffset = seconds(2) }
        let oscillator = f.add(.oscillator)
        let clipBefore = f.clip
        let before = f.control(.position).number.keyframes.map { clipBefore.timelineTime(forSourceTime: $0.time) }
        #expect(!before.isEmpty)

        let layerID = f.project.clipAndLayer(f.clipID, in: f.timelineID)!.layer.id
        f.project.trimClipStart(f.clipID, in: f.timelineID, layer: layerID, to: seconds(-1))
        #expect(f.clip.trimStart == .zero)
        #expect(f.clip.startOffset == seconds(1))
        let timeline = f.project.timeline(id: f.timelineID)!
        // Not taken for an edit by hand: making them again needs no asking.
        #expect(f.project.keyframingFreshness(of: f.effect(oscillator), in: f.clip, of: timeline) != .outOfDateWithEdits)
        f.project.refreshKeyframing()
        let clipAfter = f.clip
        let after = f.control(.position).number.keyframes.map { clipAfter.timelineTime(forSourceTime: $0.time) }
        // The span it writes to grew with the clip and now begins a second
        // earlier, so all but the one that began it are where they were.
        #expect(after.first == seconds(1))
        #expect(Set(before.dropFirst()).isSubset(of: Set(after)))
    }

    @Test func editingTheBeatMapMakesBeatKeysAgain() throws {
        var f = KeyframingFixture()
        var song = MediaClip(
            name: "Song.wav", kind: .audio, url: URL(fileURLWithPath: "/dev/null"), duration: seconds(20), frameRate: 24,
            colorSpace: .rec709, codecName: "PCM"
        )
        song.hasAudio = true
        song.beatMap = BeatMap(sections: [BeatSection(
            kind: .consistent, start: .zero, end: seconds(20), isConfirmed: true, beats: [MappedBeat(time: seconds(1), position: 1)]
        )])
        f.project.clips.append(song)
        f.project.putOnMusicLayer([song.id])
        let layerID = try #require(f.project.timeline(id: f.timelineID)?.layers.last?.id)
        let id = f.add(.beatKeys)
        f.edit(id) { $0.keyframing?.beatLayer = layerID }
        #expect(abs(f.value(.position, at: 1) - 15) < 0.1)

        let index = try #require(f.project.clips.firstIndex { $0.id == song.id })
        f.project.clips[index].beatMap.sections[0].beats = [MappedBeat(time: seconds(2), position: 1)]
        #expect(freshness(f, id) == .outOfDate)
        f.project.refreshKeyframing()
        #expect(abs(f.value(.position, at: 2) - 15) < 0.1)
        #expect(abs(f.value(.position, at: 1)) < 0.1)
    }

    @Test func anEffectThatIsOffIsNeverOutOfDate() {
        var f = KeyframingFixture()
        let id = f.add(.wiggler)
        f.edit(id) { $0.enabled = false }
        f.project.editClip(f.clipID, in: f.timelineID) { $0.trimEnd = seconds(3) }
        #expect(freshness(f, id) == .current)
        let refreshed = f.project.refreshKeyframing()
        #expect(!refreshed)
    }
}

/// Oscillator and Beat Keys over a target that holds still: a keyframe per
/// peak, beat or jump, eased, rather than every frame.
@Suite struct EventKeyframeTests {
    @Test func aSineIsKeyedAtItsPeaksAndTroughsWithEasyEase() {
        var f = KeyframingFixture()
        let id = f.add(.oscillator)
        f.point(id, at: .rotation)
        let keyframes = f.control(.rotation).number.keyframes
        // Four seconds at 1 Hz: eight peaks and troughs, and the two ends.
        #expect(keyframes.count == 10)
        let peak = keyframes.first { abs($0.time.seconds - 0.25) < 0.03 }
        #expect(peak.map { abs($0.value.values[0] - 10) < 0.2 } == true)
        #expect(peak?.easeIn == .easy && peak?.easeOut == .easy)
        // Between them, the eases make the wave.
        #expect(abs(f.value(.rotation, at: 0.5)) < 0.3)
    }

    @Test func aSquareHoldsToEachJump() {
        var f = KeyframingFixture()
        let id = f.add(.oscillator)
        f.point(id, at: .rotation)
        f.choose(id, .wave, OscillatorWave.square.rawValue)
        // Up for the first half second, down for the next.
        #expect(abs(f.value(.rotation, at: 0.3) - 10) < 0.01)
        #expect(abs(f.value(.rotation, at: 0.7) + 10) < 0.01)
        #expect(f.control(.rotation).number.keyframes.count < 20)
    }

    @Test func aTargetThatMovesIsStillFollowedFrameByFrame() {
        var f = KeyframingFixture()
        f.keyframe(.rotation, [(0, 0), (4, 100)])
        let id = f.add(.oscillator)
        f.point(id, at: .rotation)
        // The hand-made move shows between peaks, so more keyframes.
        #expect(f.control(.rotation).number.keyframes.count > 10)
    }
}

@Suite struct DetectedBeatKeysTests {
    @Test func beatKeysFollowDetectedBeatsWhereNoneAreConfirmed() throws {
        var f = KeyframingFixture()
        var song = MediaClip(
            name: "Song.wav", kind: .audio, url: URL(fileURLWithPath: "/dev/null"), duration: seconds(20), frameRate: 24,
            colorSpace: .rec709, codecName: "PCM"
        )
        song.hasAudio = true
        f.project.clips.append(song)
        f.project.putOnMusicLayer([song.id])
        let layerID = try #require(f.project.timeline(id: f.timelineID)?.layers.last?.id)
        let id = f.add(.beatKeys)
        f.point(id, at: .rotation)
        f.edit(id) { $0.keyframing?.beatLayer = layerID }
        // No beats yet: a note, and nothing written.
        #expect(f.project.keyframingNote(for: f.effect(id), in: f.clip)?.dims == true)

        // Detected beats every half second, as one open project's, beside
        // any other test's.
        let track = try BeatTrack(timescale: 600, times: (1...30).map { Int64($0) * 300 }, beatsPerMinute: 120)
        DetectedBeats.shared.update([song.id: track], owner: ObjectIdentifier(Self.self))
        #expect(f.project.keyframingNote(for: f.effect(id), in: f.clip) == nil)
        let refreshed = f.project.refreshKeyframing()
        #expect(refreshed)
        // Detected beats have no measures, so no accent: each pulses to 10.
        #expect(abs(f.value(.rotation, at: 0.5) - 10) < 0.1)
        #expect(abs(f.value(.rotation, at: 1) - 10) < 0.1)
    }
}

/// Undo across beats that arrived after the step was taken
/// (code-review-notes.md, F81).
@MainActor
@Suite(.serialized) struct KeyframingUndoTests {
    private func closeEventGroup() {
        let turn = Timer(timeInterval: 0, repeats: false) { _ in }
        RunLoop.current.add(turn, forMode: .default)
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
    }

    /// Beats arriving are taken into the baseline, not recorded, but older
    /// undo steps hold the keyframes made without them. Restoring one, the
    /// editor made them again and that write was recorded as a new step,
    /// outside the undo: the redo stack went, and undoing again only
    /// restored the same step. Restoring makes them from what has arrived.
    @Test func undoingPastArrivedBeatsKeepsRedoAndGoesBack() throws {
        var f = KeyframingFixture()
        var song = MediaClip(
            name: "Song.wav", kind: .audio, url: URL(fileURLWithPath: "/dev/null"), duration: seconds(20), frameRate: 24,
            colorSpace: .rec709, codecName: "PCM"
        )
        song.hasAudio = true
        f.project.clips.append(song)
        f.project.putOnMusicLayer([song.id])
        let layerID = try #require(f.project.timeline(id: f.timelineID)?.layers.last?.id)
        let id = f.add(.beatKeys)
        f.point(id, at: .rotation)
        f.edit(id) { $0.keyframing?.beatLayer = layerID }
        let owner = ObjectIdentifier(KeyframingUndoTests.self)
        defer { DetectedBeats.shared.remove(owner: owner) }

        var project = f.project
        let history = ProjectHistory(project: project)
        let undo = UndoManager()
        history.undoManager = undo
        history.restore = { project = $0 }
        var clock = Date(timeIntervalSince1970: 1_000)
        func edit(_ change: (inout EditingProject) -> Void) {
            clock = clock.addingTimeInterval(10)
            change(&project)
            history.projectDidChange(project, now: clock)
            closeEventGroup()
        }
        /// As the editor does after any change, an undo's included.
        func followUp(from old: EditingProject) {
            var refreshed = project
            if refreshed.refreshKeyframing(after: old) {
                project = refreshed
                history.projectDidChange(project, now: clock)
            }
        }
        func undoOnce() {
            let old = project
            undo.undo()
            closeEventGroup()
            history.projectDidChange(project, now: clock)
            followUp(from: old)
            closeEventGroup()
        }

        edit { $0.timelines[0].name = "X" }
        // The beats arrive: made in the project and the baseline alike.
        let track = try BeatTrack(timescale: 600, times: (1...30).map { Int64($0) * 300 }, beatsPerMinute: 120)
        DetectedBeats.shared.update([song.id: track], owner: owner)
        let made = project.refreshKeyframing()
        #expect(made)
        history.adopt { _ = $0.refreshKeyframing() }
        edit { $0.timelines[0].name = "Y" }

        undoOnce()
        #expect(project.timelines[0].name == "X")
        #expect(undo.canRedo)
        undoOnce()
        #expect(project.timelines[0].name != "X")
        #expect(undo.canRedo)
    }
}

/// Keyframing effects made again only where an edit could have changed
/// what they read, and only when the result differs.
@Suite struct KeyframingRefreshTests {
    @Test func aNumbersKeyframesPrintTheSameWithoutAnArrayForEach() {
        let speed = AnimatedValue(100.0, keyframes: [
            Keyframe(time: seconds(1), value: 50, easeIn: .easy, generatedBy: UUID()),
            Keyframe(time: seconds(2), value: 125.5, easeOut: .easy, hold: true),
        ])
        var plain = KeyframingPrint(), arrayed = KeyframingPrint()
        plain.add(speed)
        arrayed.add(speed) { [$0] }
        #expect(plain.value == arrayed.value)
    }

    @Test func makingTheSameKeyframesAgainChangesNothing() {
        var f = KeyframingFixture()
        let id = f.add(.wiggler)
        let before = f.project
        let changed = f.project.regenerateKeyframes(ofEffect: id, onClip: f.clipID, in: f.timelineID)
        #expect(!changed)
        #expect(f.project == before)
    }

    @Test func anEditRefreshesOnlyTheTimelinesItChanged() throws {
        var f = KeyframingFixture()
        let id = f.add(.oscillator)
        let old = f.project
        #expect(f.project.timelinesChanged(since: old) == [])
        f.project.editClip(f.clipID, in: f.timelineID) { $0.trimEnd = seconds(3) }
        #expect(f.project.timelinesChanged(since: old) == [f.timelineID])
        let refreshed = f.project.refreshKeyframing(after: old)
        #expect(refreshed)
        #expect(f.project.keyframingFreshness(of: f.effect(id), in: f.clip, of: f.project.timeline(id: f.timelineID)!) == .current)
        // A change outside the timelines, which they may read, refreshes them all.
        var media = f.project
        media.name += " 2"
        #expect(media.timelinesChanged(since: f.project) == nil)
    }
}
