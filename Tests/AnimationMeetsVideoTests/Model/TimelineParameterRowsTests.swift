import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

private func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }

/// Which parameters a layer's rows show, and what they change (see
/// docs/parameter-rows.md): two four-second video clips side by side on
/// one layer, each holding a Transform and a Color, the second clip a
/// second Color too.
@Suite struct TimelineParameterRowsTests {
    private struct Fixture {
        var project = EditingProject.empty
        let timelineID: UUID
        let first: UUID
        let second: UUID

        init() {
            timelineID = project.rootTimelineID
            let media = MediaClip(
                name: "A.mov", kind: .video, url: URL(fileURLWithPath: "/dev/null"), duration: seconds(20), frameRate: 24,
                colorSpace: .rec709, codecName: "ProRes 422"
            )
            first = project.importClip(media, intoTimeline: timelineID)!.clipID
            second = project.importClip(media, intoTimeline: timelineID)!.clipID
            let (a, b) = (first, second)
            project.editClip(a, in: timelineID) { $0.trimStart = .zero; $0.trimEnd = seconds(4); $0.startOffset = .zero }
            project.editClip(b, in: timelineID) { $0.trimStart = .zero; $0.trimEnd = seconds(4); $0.startOffset = seconds(4) }
            // Both on the first clip's layer.
            if let from = project.clipAndLayer(b, in: timelineID)?.layer.id, let to = project.clipAndLayer(a, in: timelineID)?.layer.id, from != to,
               let t = project.timelines.firstIndex(where: { $0.id == timelineID }),
               let fi = project.timelines[t].layers.firstIndex(where: { $0.id == from }),
               let ti = project.timelines[t].layers.firstIndex(where: { $0.id == to }) {
                project.timelines[t].layers[ti].clips += project.timelines[t].layers[fi].clips
                project.timelines[t].layers.remove(at: fi)
            }
            for clip in [a, b] {
                _ = project.addEffect(.transform, toClip: clip, in: timelineID)
                _ = project.addEffect(.color, toClip: clip, in: timelineID)
            }
            _ = project.addEffect(.color, toClip: b, in: timelineID)
        }

        var layer: TimelineLayer { project.clipAndLayer(first, in: timelineID)!.layer }
        func clip(_ id: UUID) -> TimelineClip { project.clipAndLayer(id, in: timelineID)!.clip }
        func key(_ effect: EffectKind, _ ordinal: Int, _ control: ControlKind) -> ParameterRowKey {
            ParameterRowKey(effectKind: effect, ordinal: ordinal, control: control)
        }

        /// The key of `control` on the clip's first effect of its kind.
        func key(_ effect: EffectKind, _ control: ControlKind) -> ParameterRowKey {
            key(effect, 0, control)
        }

        /// Keyframes `control` of the clip's first effect of `kind`.
        mutating func keyframe(_ control: ControlKind, of kind: EffectKind, on clipID: UUID) {
            guard let effect = clip(clipID).effects.first(where: { $0.kind == kind }) else { return }
            project.editEffect(effect.id, ofClip: clipID, in: timelineID) { effect in
                effect.changeControl(control) { $0.number.setAnimated(true, at: .zero) }
            }
        }
    }

    @Test func aKeyframedControlIsInTheRowsUntilTakenOut() {
        var f = Fixture()
        var rows = TimelineParameterRows()
        let rotation = f.key(.transform, .rotation)
        #expect(rows.keys(of: f.clip(f.first), addsKeyframed: true).isEmpty)
        f.keyframe(.rotation, of: .transform, on: f.first)
        #expect(rows.keys(of: f.clip(f.first), addsKeyframed: true) == [rotation])
        // Not with adding keyframed parameters off.
        #expect(rows.keys(of: f.clip(f.first), addsKeyframed: false).isEmpty)
        rows.remove([rotation], from: [f.first])
        #expect(rows.keys(of: f.clip(f.first), addsKeyframed: true).isEmpty)
        // Shown again by hand.
        rows.show([rotation], on: [f.first])
        #expect(rows.keys(of: f.clip(f.first), addsKeyframed: false) == [rotation])
    }

    @Test func clipsShareARowAndASecondEffectOfAKindHasItsOwn() {
        let f = Fixture()
        var rows = TimelineParameterRows()
        let exposure = f.key(.color, .exposure), secondExposure = f.key(.color, 1, .exposure)
        rows.show([exposure], on: [f.first, f.second])
        rows.show([secondExposure], on: [f.second])
        let groups = f.project.parameterRows(on: f.layer, rows: rows, addsKeyframed: true, selected: [])
        #expect(groups.map(\.name) == ["Color", "Color 2"])
        #expect(groups[0].rows.map(\.clips) == [[f.first, f.second]])
        #expect(groups[1].rows.map(\.clips) == [[f.second]])
        // Selecting the first clip narrows the layer to its rows.
        let narrowed = f.project.parameterRows(on: f.layer, rows: rows, addsKeyframed: true, selected: [f.first])
        #expect(narrowed.map(\.name) == ["Color"])
    }

    @Test func aRowActsOnTheSelectedClipsOrTheOneUnderThePlayhead() throws {
        var f = Fixture()
        var rows = TimelineParameterRows()
        let opacity = f.key(.transform, .opacity)
        rows.show([opacity], on: [f.first, f.second])
        let row = try #require(f.project.parameterRows(on: f.layer, rows: rows, addsKeyframed: true, selected: []).first?.rows.first)
        #expect(f.project.parameterActingClips(row, on: f.layer, selected: [], at: seconds(5)).map(\.id) == [f.second])
        let both = f.project.parameterActingClips(row, on: f.layer, selected: [f.first, f.second], at: seconds(5))
        #expect(both.count == 2)
        #expect(f.project.parameterValue(opacity, of: both, at: seconds(5), frame: CMTime(value: 1, timescale: 24)) == [100])
        // Set on both at once, as one edit.
        let timelineID = f.timelineID
        f.project.editParameter(opacity, of: both.map(\.id), in: timelineID, { control, source in
            control.setComponent(0, to: 40, at: source)
        }, at: seconds(5))
        let after = [f.clip(f.first), f.clip(f.second)]
        #expect(f.project.parameterValue(opacity, of: after, at: seconds(1), frame: CMTime(value: 1, timescale: 24)) == [40])
        // They differ once one is changed alone.
        f.project.editParameter(opacity, of: [f.second], in: timelineID, { control, source in
            control.setComponent(0, to: 70, at: source)
        }, at: seconds(5))
        #expect(f.project.parameterValue(opacity, of: [f.clip(f.first), f.clip(f.second)], at: seconds(1), frame: CMTime(value: 1, timescale: 24)) == nil)
    }

    @Test func uShowsTheAnimatedAndUUTheChangedWhateverIsPicked() {
        var f = Fixture()
        var rows = TimelineParameterRows()
        rows.show([f.key(.color, .exposure)], on: [f.first])
        f.keyframe(.rotation, of: .transform, on: f.first)
        let color = f.clip(f.first).effects.first { $0.kind == .color }!
        f.project.editEffect(color.id, ofClip: f.first, in: f.timelineID) { effect in
            effect.changeControl(.saturation) { $0.setComponent(0, to: 150, at: .zero) }
        }
        func names(_ filter: ParameterRowFilter) -> [String] {
            f.project.parameterRows(on: f.layer, rows: rows, addsKeyframed: false, selected: [], filter: filter).flatMap { $0.rows.map(\.name) }
        }
        #expect(names(.animated) == [ControlKind.rotation.name])
        #expect(Set(names(.changed)) == [ControlKind.rotation.name, ControlKind.saturation.name])
    }

    /// A graphic clip's own shape (its drawing) shows in rows as an effect
    /// does: Show All in Timeline from its ⋯ menu puts its Size and Fill
    /// under its layer.
    @Test func aShapeClipsDrawingShowsInRows() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: timelineID)
        let placed = try #require(added)
        let clip = try #require(project.clipAndLayer(placed.clipID, in: timelineID)?.clip)
        let rectangle = try #require(clip.effects.first { $0.kind == .rectangle })
        let keys = clip.parameterKeys(ofEffect: rectangle.id)
        let size = ParameterRowKey(effectKind: .rectangle, ordinal: 0, control: .shapeSize)
        let fill = ParameterRowKey(effectKind: .rectangle, ordinal: 0, control: .fill)
        #expect(keys.isSuperset(of: [size, fill]))
        var rows = TimelineParameterRows()
        rows.show(keys, on: [clip.id])
        let layer = try #require(project.timeline(id: timelineID)?.layer(id: placed.layerID))
        let names = project.parameterRows(on: layer, rows: rows, addsKeyframed: false, selected: [], filter: nil).flatMap { $0.rows.map(\.name) }
        #expect(names.contains(ControlKind.shapeSize.name))
        #expect(names.contains(ControlKind.fill.name))
    }

    @Test func turningAddingOffKeepsTheRowsShown() {
        var f = Fixture()
        f.keyframe(.rotation, of: .transform, on: f.first)
        var rows = TimelineParameterRows()
        rows.keepKeyframedRows(of: [f.clip(f.first), f.clip(f.second)])
        #expect(rows.keys(of: f.clip(f.first), addsKeyframed: false) == [f.key(.transform, .rotation)])
    }

    @Test func rowsOfClipsAndLayersThatAreGoneAreLetGo() {
        let f = Fixture()
        var rows = TimelineParameterRows()
        rows.show([f.key(.color, .exposure)], on: [f.first, UUID()])
        rows.setClosed(true, "color#0", on: f.layer.id)
        rows.setClosed(true, "color#0", on: UUID())
        let kept = rows.kept(in: f.project.timeline(id: f.timelineID)!)
        #expect(Set(kept.picked.keys) == [f.first])
        #expect(kept.closed.count == 1)
    }

    @Test func viewStateKeepsTheRows() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "amv-rows-\(UUID().uuidString).amv", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        var rows = TimelineParameterRows()
        rows.show([ParameterRowKey(effectKind: .transform, ordinal: 0, control: .position)], on: [UUID()])
        rows.remove([ParameterRowKey(effectKind: .color, ordinal: 1, control: .exposure)], from: [UUID()])
        rows.setClosed(true, "transform#0", on: UUID())
        var state = ViewState()
        state.timelines[UUID()] = ViewState.Timeline(parameterRows: rows)
        try ViewStateFile.write(state, to: url)
        #expect(ViewStateFile.read(from: url) == state)
    }
}

/// Copying keyframes from one clip's controls and pasting them at the
/// playhead onto another's (see docs/parameter-rows.md, "Copying
/// keyframes").
@Suite struct KeyframeCopyingTests {
    private func fixture() -> (EditingProject, UUID, [UUID]) {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        let media = MediaClip(
            name: "A.mov", kind: .video, url: URL(fileURLWithPath: "/dev/null"), duration: seconds(20), frameRate: 24,
            colorSpace: .rec709, codecName: "ProRes 422"
        )
        var clips: [UUID] = []
        for start in [0.0, 6] {
            let id = project.importClip(media, intoTimeline: timelineID)!.clipID
            project.editClip(id, in: timelineID) { $0.trimStart = .zero; $0.trimEnd = seconds(4); $0.startOffset = seconds(start) }
            _ = project.addEffect(.transform, toClip: id, in: timelineID)
            clips.append(id)
        }
        // Rotation on the first clip: 0 at 1 s, 90 at 2 s, eased in.
        let transform = project.clipAndLayer(clips[0], in: timelineID)!.clip.effects.first { $0.kind == .transform }!
        project.editEffect(transform.id, ofClip: clips[0], in: timelineID) { effect in
            effect.changeControl(.rotation) { control in
                control.number = AnimatedValue(ComponentValue(values: [0]), keyframes: [
                    Keyframe(time: seconds(1), value: ComponentValue(values: [0])),
                    Keyframe(time: seconds(2), value: ComponentValue(values: [90]), easeIn: .easy),
                ])
            }
        }
        return (project, timelineID, clips)
    }

    private func rotation(_ project: EditingProject, _ clipID: UUID, in timelineID: UUID) -> EffectControl {
        project.clipAndLayer(clipID, in: timelineID)!.clip.effects.first { $0.kind == .transform }!.control(.rotation)!
    }

    @Test func keyframesPasteAtThePlayheadOntoTheSameControlKeepingTheirSpacingAndEases() throws {
        var (project, timelineID, clips) = fixture()
        let source = project.clipAndLayer(clips[0], in: timelineID)!.clip
        let transform = source.effects.first { $0.kind == .transform }!
        let picked = [transform.id: [transform.control(.rotation)!.id: [seconds(1), seconds(2)]]]
        let copied = try #require(project.copiedKeyframes(picked, ofClip: clips[0], in: timelineID))
        #expect(copied.count == 2)
        #expect(copied.lanes[0].keyframes.map(\.offset) == [0, 1])
        // At 7 s of the timeline: 1 s into the second clip.
        #expect(project.pasteKeyframes(copied, onClip: clips[1], in: timelineID, at: seconds(7)) == 2)
        let pasted = rotation(project, clips[1], in: timelineID).number.keyframes
        #expect(pasted.map(\.time.seconds) == [1, 2])
        #expect(pasted.map(\.value.values) == [[0], [90]])
        #expect(pasted[1].easeIn == .easy)
        // Again over them: replaced, not doubled.
        project.pasteKeyframes(copied, onClip: clips[1], in: timelineID, at: seconds(7))
        #expect(rotation(project, clips[1], in: timelineID).number.keyframes.count == 2)
    }

    // F94: offsets are seconds, and pasted at 23.976 some came out a tick
    // before their frame, where a later edit at that frame added a second
    // keyframe beside each.
    @Test func keyframesPastedAtNTSCRatesLandOnFrames() throws {
        var project = EditingProject.empty
        let timelineID = project.rootTimelineID
        project.timelines[0].frameRate = 24_000.0 / 1001
        let frame = CMTime(value: 1001, timescale: 24_000)
        let media = MediaClip(
            name: "A.mov", kind: .video, url: URL(fileURLWithPath: "/dev/null"), duration: seconds(20), frameRate: 24_000.0 / 1001,
            colorSpace: .rec709, codecName: "ProRes 422"
        )
        var clips: [UUID] = []
        for start in [0, 150] {
            let id = project.importClip(media, intoTimeline: timelineID)!.clipID
            project.editClip(id, in: timelineID) {
                $0.trimStart = .zero; $0.trimEnd = CMTimeMultiply(frame, multiplier: 120); $0.startOffset = CMTimeMultiply(frame, multiplier: Int32(start))
            }
            _ = project.addEffect(.transform, toClip: id, in: timelineID)
            clips.append(id)
        }
        let times = (0..<100).map { CMTimeMultiply(frame, multiplier: Int32($0)) }
        let transform = project.clipAndLayer(clips[0], in: timelineID)!.clip.effects.first { $0.kind == .transform }!
        project.editEffect(transform.id, ofClip: clips[0], in: timelineID) { effect in
            effect.changeControl(.rotation) { control in
                control.number = AnimatedValue(ComponentValue(values: [0]), keyframes: times.enumerated().map {
                    Keyframe(time: $1, value: ComponentValue(values: [Double($0)]))
                })
            }
        }
        let copied = try #require(project.copiedKeyframes(
            [transform.id: [transform.control(.rotation)!.id: times]], ofClip: clips[0], in: timelineID
        ))
        #expect(project.pasteKeyframes(copied, onClip: clips[1], in: timelineID, at: CMTimeMultiply(frame, multiplier: 151)) == 100)
        let pasted = rotation(project, clips[1], in: timelineID).number.keyframes
        let expected = (1...100).map { CMTimeMultiply(frame, multiplier: Int32($0)) }
        #expect(pasted.count == 100)
        #expect(pasted.map(\.time).enumerated().allSatisfy { CMTimeCompare($1, expected[$0]) == 0 })
    }

    @Test func oneControlsKeyframesPasteOntoAnotherWithAsManyNumbers() throws {
        var (project, timelineID, clips) = fixture()
        let source = project.clipAndLayer(clips[0], in: timelineID)!.clip
        let transform = source.effects.first { $0.kind == .transform }!
        let copied = try #require(project.copiedKeyframes(
            [transform.id: [transform.control(.rotation)!.id: [seconds(1), seconds(2)]]], ofClip: clips[0], in: timelineID
        ))
        let target = project.clipAndLayer(clips[1], in: timelineID)!.clip.effects.first { $0.kind == .transform }!
        // Opacity has one number, as Rotation does; Position two.
        let opacity = target.control(.opacity)!, position = target.control(.position)!
        #expect(project.pasteKeyframes(copied, onClip: clips[1], in: timelineID, at: seconds(6), onto: (target.id, opacity.id)) == 2)
        #expect(project.pasteKeyframes(copied, onClip: clips[1], in: timelineID, at: seconds(6), onto: (target.id, position.id)) == 0)
    }

    // A graph shows one parameter: whatever was copied goes on it, where
    // the graph's own times say.
    @Test func keyframesPasteOntoOneParameterAndSayWhere() throws {
        var (project, timelineID, clips) = fixture()
        func key(_ kind: ControlKind, _ clipID: UUID) -> ParameterKey {
            let effect = project.clipAndLayer(clipID, in: timelineID)!.clip.effects.first { $0.kind == .transform }!
            return ParameterKey(timelineID: timelineID, parameter: .control(
                kind, clipID: clipID, effectID: effect.id, controlID: effect.control(kind)!.id
            ))
        }
        let from = key(.rotation, clips[0]), onto = key(.opacity, clips[1]), position = key(.position, clips[1])
        let copied = try #require(project.copiedKeyframes([from: [seconds(1), seconds(2)]]))
        #expect(project.pasteKeyframes(copied, onto: onto, at: seconds(7)) == [seconds(1), seconds(2)])
        #expect(project.components(of: onto)?.keyframes.map(\.value.values) == [[0], [90]])
        #expect(project.components(of: onto)?.keyframes.last?.easeIn == .easy)
        #expect(project.pasteKeyframes(copied, onto: position, at: seconds(7)).isEmpty)
        #expect(project.components(of: position)?.keyframes.isEmpty == true)
    }

    // A value past what the parameter takes is held to it.
    @Test func pastedValuesStayInTheParametersRange() throws {
        var (project, timelineID, clips) = fixture()
        let effect = project.clipAndLayer(clips[0], in: timelineID)!.clip.effects.first { $0.kind == .transform }!
        let onto = ParameterKey(timelineID: timelineID, parameter: .control(
            .opacity, clipID: clips[0], effectID: effect.id, controlID: effect.control(.opacity)!.id
        ))
        let copied = CopiedKeyframes(lanes: [CopiedKeyframes.Lane(keyframes: [CopiedKeyframes.Keyframe(offset: 0, values: [400])])])
        #expect(project.pasteKeyframes(copied, onto: onto, at: seconds(1)) == [seconds(1)])
        #expect(project.components(of: onto)?.keyframes.map(\.value.values) == [[ControlKind.opacity.clamped(400, index: 0)]])
    }

    // Volume is no effect's control: a layer's finds a clip's by its name.
    @Test func aLayersVolumeKeyframesPasteOntoAClips() throws {
        var (project, timelineID, clips) = fixture()
        let layer = project.clipAndLayer(clips[0], in: timelineID)!.layer
        let from = ParameterKey(timelineID: timelineID, parameter: .layerVolume(layerID: layer.id))
        project.editComponents(of: from) {
            $0 = AnimatedValue(ComponentValue(values: [0]), keyframes: [
                Keyframe(time: seconds(1), value: ComponentValue(values: [-6])),
                Keyframe(time: seconds(3), value: ComponentValue(values: [-12]), hold: true),
            ])
        }
        let copied = try #require(project.copiedKeyframes([from: [seconds(1), seconds(3)]]))
        #expect(copied.lanes.map(\.name) == ["volume"])
        #expect(copied.lanes[0].key == nil)
        let onto = ParameterKey(timelineID: timelineID, parameter: .clipVolume(clipID: clips[1]))
        // The second clip starts at 6 s.
        #expect(project.pasteKeyframes(copied, onto: onto, at: seconds(6)) == [seconds(0), seconds(2)])
        let pasted = try #require(project.components(of: onto)).keyframes
        #expect(pasted.map(\.value.values) == [[-6], [-12]])
        #expect(pasted.map(\.hold) == [false, true])
    }

    @Test func copiedKeyframesGoThroughTheirText() throws {
        let (project, timelineID, clips) = fixture()
        let transform = project.clipAndLayer(clips[0], in: timelineID)!.clip.effects.first { $0.kind == .transform }!
        let copied = try #require(project.copiedKeyframes(
            [transform.id: [transform.control(.rotation)!.id: [seconds(2)]]], ofClip: clips[0], in: timelineID
        ))
        let text = try #require(copied.json)
        #expect(CopiedKeyframes(json: text) == copied)
        #expect(CopiedKeyframes(json: "not keyframes") == nil)
    }
}
