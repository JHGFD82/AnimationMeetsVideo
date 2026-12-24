import CoreMedia
import SwiftUI

/// The pinned Time rows above the anchor point, and the Shutter rows below
/// the transitions (see docs/effects.md, "Time and Shutter"): each a
/// section with a header as an effect's, which folds it up, and rows laid
/// out as its controls are.
extension EffectsPanel {
    private func hasMedia(_ clip: TimelineClip) -> Bool {
        if case .media = clip.source { return true }
        return false
    }

    /// Whether the clip has a speed to set: media, and nested timelines.
    private func hasSpeed(_ clip: TimelineClip) -> Bool {
        if case .timeline = clip.source { return true }
        return hasMedia(clip)
    }

    /// Edits the clip's time; with clips picked together, each of the
    /// others with a speed takes the same change, as the timeline's Speed
    /// menu gives it them, as one edit.
    private func editTime(_ c: RowContext, _ change: @escaping (inout ClipTime) -> Void) {
        var edited = project
        edited.editTime(ofClip: c.clip.id, in: timelineID, layer: c.layer.id, change)
        for id in otherPickedClips {
            guard let (clip, layer) = edited.clipAndLayer(id, in: timelineID), hasSpeed(clip) else { continue }
            edited.editTime(ofClip: id, in: timelineID, layer: layer.id, change)
        }
        project = edited
    }

    private func frames(_ time: CMTime, in c: RowContext) -> Double {
        let frame = c.timeline.frameDuration.seconds
        return frame > 0 ? (time.seconds / frame).rounded() : 0
    }

    private func time(frames: Double, in c: RowContext) -> CMTime {
        CMTimeMultiply(c.timeline.frameDuration, multiplier: Int32(max(1, min(frames.rounded(), 1000))))
    }

    @ViewBuilder
    func timeRows(_ c: RowContext) -> some View {
        let clip = c.clip
        if hasSpeed(clip) {
            labelled(
                ClipSectionHeaderRow(
                    name: "Time", systemImage: "clock", isCollapsed: state.isCollapsed(.time),
                    onToggleCollapsed: { state.toggleCollapsed(.time) }
                ) {
                    Button("Reset") { editTime(c) { $0 = ClipTime() } }
                        .disabled(clip.time.isDefault)
                },
                lane: emptyLane(c)
            )
            if !state.isCollapsed(.time) { timeSettings(c) }
        }
    }

    @ViewBuilder
    private func timeSettings(_ c: RowContext) -> some View {
        let clip = c.clip
        speedRow(c)
        reverseRow(c)
        if clip.loop != nil { iterationRow(c) }
        if speedBlockedClipID == clip.id {
            besideLane(EffectNoteRow(note: EffectNote(
                text: "Speed can't cross zero. To change direction, cut the clip with the Blade tool and set each segment's speed.",
                dims: true
            )))
        }
        if project.afterItsEnd(of: clip) != nil { afterItsEndRow(c) }
        // Both need the footage again at other moments, which a nested
        // timeline has none of; the clips inside it have their own.
        if project.playsVideo(clip), hasMedia(clip) {
            frameBlendingRow(c)
            if clip.time.frameBlending == .opticalFlow {
                besideLane(EffectNoteRow(note: EffectNote(text: "Shown as Blend until the stretch is rendered.", dims: false)))
            }
            echoRow(c)
        }
        if project.playsAudio(clip) {
            soundRow(c)
        }
    }

    @ViewBuilder
    func shutterRows(_ c: RowContext) -> some View {
        let clip = c.clip
        if project.playsVideo(clip), clip.source != .adjustment {
            labelled(
                ClipSectionHeaderRow(
                    name: "Shutter", systemImage: "camera.aperture", isCollapsed: state.isCollapsed(.shutter),
                    onToggleCollapsed: { state.toggleCollapsed(.shutter) }
                ) {
                    Button("Reset") { editClip(clip.id) { $0.shutter = ClipShutter() } }
                        .disabled(clip.shutter.isOff)
                },
                lane: emptyLane(c)
            )
            if !state.isCollapsed(.shutter) {
                motionBlurRow(c)
                if hasMedia(clip) { trailsRow(c) }
            }
        }
    }

    private func speedRow(_ c: RowContext) -> some View {
        let clip = c.clip
        let key = ParameterKey(timelineID: timelineID, parameter: .speed(clipID: clip.id))
        let speed = clip.time.speed
        return labelled(
            ParameterRow(
                name: "Speed",
                indent: EffectsPanelMetrics.controlIndent - 12,
                components: [clip.speed(atSource: c.sourceNow(animated: speed.isAnimated))],
                unit: "%",
                dragRange: { _ in
                    clip.isReversed ? -ClipTime.speedRange.upperBound ... -ClipTime.speedRange.lowerBound : ClipTime.speedRange
                },
                isAnimated: speed.isAnimated,
                isSelected: false,
                keyframeTimes: clip.speedKeyframeTimes().map { clip.timelineTime(forSourceTime: $0) }.sorted(),
                playhead: c.frameTime(animated: speed.isAnimated),
                onReset: clip.isRetimed ? { editTime(c) { $0.speed = AnimatedValue(100) } } : nil,
                onSelect: {},
                onSetComponent: { _, value in
                    // Crossing zero would take forever to play: hold at the
                    // nearest speed in the clip's direction and say why.
                    let crosses = value == 0 || (value < 0) != clip.isReversed
                    speedBlockedClipID = crosses ? clip.id : nil
                    let allowed = crosses ? (clip.isReversed ? -1.0 : 1.0) : value
                    editTime(c) { $0.speed.set(allowed, at: clip.speedTime(c.now.sourceNow)) }
                },
                onToggleAnimated: { editTime(c) { $0.speed.setAnimated(!$0.speed.isAnimated, at: clip.speedTime(c.now.sourceNow)) } },
                onToggleKeyframe: { editTime(c) { $0.speed.toggleKeyframe(at: clip.speedTime(c.now.sourceNow)) } },
                onSeek: onSeek,
                onShowGraph: graphs.map { graphs in { graphs.show(key) } }
            ) {
                Button("Reset") { editTime(c) { $0.speed = AnimatedValue(100) } }
                    .disabled(!clip.isRetimed)
            },
            lane: ParameterLane(
                id: key, marks: speed.marks, geometry: c.geometry.forSpeed, playhead: c.frameTime(animated: speed.isAnimated),
                height: EffectsPanelMetrics.rowHeight, onSeek: onSeek,
                edits: LaneKeyframeEdits { (change: @escaping (inout AnimatedValue<Double>) -> Void) in editTime(c) { change(&$0.speed) } }
            )
        )
        .help("How fast the clip plays, as a percentage of its source's own speed. The clip lasts as long as its source does at that speed; keyframes (in the source's time) make a speed ramp. In a looped clip they repeat in every iteration.")
    }

    private func reverseRow(_ c: RowContext) -> some View {
        labelled(
            ToggleFieldsRow(
                title: "Reverse",
                isOn: c.clip.isReversed,
                help: "Plays the clip backwards: the speed turns negative (100% becomes -100%). A speed can't cross zero, so to play forwards and then backwards, cut the clip with the Blade tool.",
                onToggle: { on in
                    speedBlockedClipID = nil
                    editTime(c) { $0.setReversed(on) }
                },
                fields: []
            ),
            lane: emptyLane(c)
        )
    }

    /// How long each iteration of a looped clip is, in frames: the typed way
    /// to drag its loop points. Clips picked with it that are looped take
    /// the same length.
    private func iterationRow(_ c: RowContext) -> some View {
        let frame = c.timeline.frameDuration.seconds
        let isFramed = project.isFrameLocked(c.clip)
        return labelled(
            ToggleFieldsRow(
                title: "Iteration",
                isOn: true,
                canTurnOff: false,
                help: "How much of its footage a looped clip repeats. The clip keeps its own length, so longer iterations play fewer times. With the Loop tool, drag a loop point.",
                onToggle: { _ in },
                fields: [
                    ToggleField(
                        label: "Length", value: frame > 0 ? c.clip.placedIteration.seconds / frame : 0, unit: " fr", step: 0.1,
                        range: (isFramed ? 1 : 0.01)...100_000, fractionDigits: isFramed ? 0 : 2
                    ) { value in
                        let length = CMTime(seconds: value * frame, preferredTimescale: 240_000)
                        var edited = project
                        for id in [c.clip.id] + otherPickedClips {
                            guard let (clip, layer) = edited.clipAndLayer(id, in: timelineID), clip.loop != nil else { continue }
                            edited.setIteration(of: id, in: timelineID, layer: layer.id, lasting: length, sceneTracks: sceneTracks())
                        }
                        project = edited
                    },
                ]
            ),
            lane: emptyLane(c)
        )
    }

    private func afterItsEndRow(_ c: RowContext) -> some View {
        let mode = c.clip.afterItsEnd ?? .loop
        let choose = { (mode: AfterItsEnd) in
            project.setAfterItsEnd(mode, ofClips: [c.clip.id] + otherPickedClips, in: timelineID)
        }
        return labelled(
            ChoiceRow(
                name: "After Its End",
                indent: EffectsPanelMetrics.controlIndent - 12,
                options: AfterItsEnd.allCases.map { ($0.rawValue, $0.name) },
                selected: mode.rawValue,
                isSelected: false,
                dragHandle: nil,
                onReset: mode == .loop ? nil : { choose(.loop) },
                onSelect: {},
                onChoose: { choose(AfterItsEnd(rawValue: $0) ?? .loop) },
                menu: {
                    Button("Reset") { choose(.loop) }
                        .disabled(mode == .loop)
                }
            ),
            lane: emptyLane(c)
        )
        .help("What plays past the end of the animation, and before its start: it again, its last or first picture, or nothing.")
    }

    private func frameBlendingRow(_ c: RowContext) -> some View {
        let clip = c.clip
        let reset = { editTime(c) { $0.frameBlending = .off } }
        return labelled(
            ChoiceRow(
                name: "Frames",
                indent: EffectsPanelMetrics.controlIndent - 12,
                options: FrameBlending.allCases.map { ($0.rawValue, $0.name) },
                selected: clip.time.frameBlending.rawValue,
                isSelected: false,
                dragHandle: nil,
                onReset: clip.time.frameBlending == .off ? nil : reset,
                onSelect: {},
                onChoose: { choice in
                    editTime(c) { $0.frameBlending = FrameBlending(rawValue: choice) ?? .off }
                },
                menu: {
                    Button("Reset", action: reset)
                        .disabled(clip.time.frameBlending == .off)
                }
            ),
            lane: emptyLane(c)
        )
        .help("Frame Blending: what plays when the speed doesn't land on whole frames. Blend mixes the two nearest frames; Optical Flow builds in-between frames, drawn only in renders and export (the viewer shows Blend until a stretch is rendered).")
    }

    private func echoRow(_ c: RowContext) -> some View {
        let echo = c.clip.time.echo
        let frame = c.timeline.frameDuration
        return labelled(
            ToggleFieldsRow(
                title: "Echo",
                isOn: echo != nil,
                help: "Earlier frames of the footage layered under the current one, each a share as strong as the one in front of it.",
                onToggle: { on in
                    editTime(c) { $0.echo = on ? Echo(count: 4, delay: CMTimeMultiply(frame, multiplier: 2), decay: 0.6) : nil }
                },
                fields: [
                    ToggleField(label: "Copies", value: Double(echo?.count ?? 0), step: 0.1, range: 1...16) { value in
                        editTime(c) { $0.echo?.count = Int(value.rounded()) }
                    },
                    ToggleField(label: "Delay", value: echo.map { frames($0.delay, in: c) } ?? 0, unit: " fr", step: 0.1, range: 1...240) { value in
                        editTime(c) { $0.echo?.delay = time(frames: value, in: c) }
                    },
                    ToggleField(label: "Decay", value: (echo?.decay ?? 0) * 100, unit: "%", step: 1, range: 0...100) { value in
                        editTime(c) { $0.echo?.decay = value / 100 }
                    },
                ]
            ),
            lane: emptyLane(c)
        )
    }

    private func soundRow(_ c: RowContext) -> some View {
        let clip = c.clip
        let reset = { editTime(c) { $0.sound = .keepPitch } }
        return labelled(
            ChoiceRow(
                name: "Sound",
                indent: EffectsPanelMetrics.controlIndent - 12,
                options: SoundMode.allCases.map { ($0.rawValue, $0.name) },
                selected: clip.time.sound.rawValue,
                isSelected: false,
                dragHandle: nil,
                isDimmed: !clip.isRetimed,
                onReset: clip.time.sound == .keepPitch ? nil : reset,
                onSelect: {},
                onChoose: { choice in editTime(c) { $0.sound = SoundMode(rawValue: choice) ?? .keepPitch } },
                menu: {
                    Button("Reset", action: reset)
                        .disabled(clip.time.sound == .keepPitch)
                }
            ),
            lane: emptyLane(c)
        )
        .help("What the sound does while the speed isn't 100%: Keep Pitch plays it at the new speed at its own pitch, Change Pitch like tape, Mute silences it.")
    }

    private func motionBlurRow(_ c: RowContext) -> some View {
        let blur = c.clip.shutter.motionBlur
        return labelled(
            ToggleFieldsRow(
                title: "Motion Blur",
                isOn: blur != nil,
                help: "The finished clip drawn at several moments across the shutter and averaged. The viewer draws two while playing; paused frames, renders and export use them all.",
                onToggle: { on in editClip(c.clip.id) { $0.shutter.motionBlur = on ? MotionBlur() : nil } },
                fields: [
                    ToggleField(label: "Angle", value: blur?.angle ?? 180, unit: "°", step: 1, range: 0...360) { value in
                        editClip(c.clip.id) { $0.shutter.motionBlur?.angle = value }
                    },
                    ToggleField(label: "Samples", value: Double(blur?.samples ?? 8), step: 0.2, range: 2...64) { value in
                        editClip(c.clip.id) { $0.shutter.motionBlur?.samples = Int(value.rounded()) }
                    },
                ]
            ),
            lane: emptyLane(c)
        )
    }

    private func trailsRow(_ c: RowContext) -> some View {
        let trails = c.clip.shutter.trails
        let frame = c.timeline.frameDuration
        return labelled(
            ToggleFieldsRow(
                title: "Trails",
                isOn: trails != nil,
                help: "Copies of the finished clip from earlier moments, movement and all, each a share as strong as the one in front of it.",
                onToggle: { on in
                    editClip(c.clip.id) { $0.shutter.trails = on ? Trails(count: 4, delay: CMTimeMultiply(frame, multiplier: 2), decay: 0.6) : nil }
                },
                fields: [
                    ToggleField(label: "Copies", value: Double(trails?.count ?? 0), step: 0.1, range: 1...16) { value in
                        editClip(c.clip.id) { $0.shutter.trails?.count = Int(value.rounded()) }
                    },
                    ToggleField(label: "Delay", value: trails.map { frames($0.delay, in: c) } ?? 0, unit: " fr", step: 0.1, range: 1...240) { value in
                        editClip(c.clip.id) { $0.shutter.trails?.delay = time(frames: value, in: c) }
                    },
                    ToggleField(label: "Decay", value: (trails?.decay ?? 0) * 100, unit: "%", step: 1, range: 0...100) { value in
                        editClip(c.clip.id) { $0.shutter.trails?.decay = value / 100 }
                    },
                ]
            ),
            lane: emptyLane(c)
        )
    }
}
