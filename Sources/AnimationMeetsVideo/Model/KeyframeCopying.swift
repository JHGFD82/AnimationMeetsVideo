import CoreMedia
import Foundation

// Copying keyframes (see docs/parameter-rows.md, "Copying keyframes"):
// keyframes picked in a graph, or in the effects panel's or the timeline's
// lanes, copied with their times apart, their values and their eases, and
// pasted at the playhead onto the same controls of another clip, or onto
// one parameter with as many numbers.

/// Keyframes copied from parameters, each parameter's apart, their times as
/// seconds from the earliest of them all, in the timeline's time.
struct CopiedKeyframes: Equatable, Codable, Sendable {
    struct Keyframe: Equatable, Codable, Sendable {
        var offset: Double
        var values: [Double]
        var easeIn: [Double]?
        var easeOut: [Double]?
        var hold: Bool?
    }

    struct Lane: Equatable, Codable, Sendable {
        /// The control they came from, as the timeline's rows match it;
        /// nil for a parameter that is no effect's control.
        var key: ParameterRowKey?
        /// What a clip or a layer calls it, for its volume, pan and speed
        /// (`AnimatedParameter.sharedName`), which match another's.
        var name: String?
        var keyframes: [Keyframe]
    }

    var lanes: [Lane]

    var count: Int { lanes.reduce(0) { $0 + $1.keyframes.count } }

    /// As text for the pasteboard, which pastes into a text editor too.
    var json: String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// Read back from the pasteboard's text; nil for text that isn't.
    init?(json: String) {
        guard let data = json.data(using: .utf8), let read = try? JSONDecoder().decode(CopiedKeyframes.self, from: data), read.count > 0
        else { return nil }
        self = read
    }

    init(lanes: [Lane]) {
        self.lanes = lanes
    }
}

extension CopiedKeyframes.Keyframe {
    init(_ keyframe: AnimationMeetsVideo.Keyframe<ComponentValue>, offset: Double) {
        func numbers(_ ease: KeyframeEase?) -> [Double]? { ease.map { [$0.influence, $0.speed] } }
        self.init(
            offset: offset, values: keyframe.value.values, easeIn: numbers(keyframe.easeIn), easeOut: numbers(keyframe.easeOut),
            hold: keyframe.hold ? true : nil
        )
    }

    /// The keyframe it makes on `parameter` at `time`, its values limited
    /// to what the parameter allows.
    func made(at time: CMTime, on parameter: AnimatedParameter) -> AnimationMeetsVideo.Keyframe<ComponentValue> {
        func ease(_ numbers: [Double]?) -> KeyframeEase? {
            numbers.flatMap { $0.count == 2 ? KeyframeEase(influence: $0[0], speed: $0[1]) : nil }
        }
        return AnimationMeetsVideo.Keyframe(
            time: time, value: ComponentValue(values: values.enumerated().map { parameter.clamped($1, index: $0) }),
            easeIn: ease(easeIn), easeOut: ease(easeOut), hold: hold ?? false
        )
    }
}

extension AnimatedParameter {
    /// The clip whose it is; nil for a layer's or a pattern's.
    var clipID: UUID? {
        switch self {
        case .layerVolume, .layerPan, .patternCell, .patternRipple: nil
        case .clipVolume(let id), .clipPan(let id), .anchorPoint(let id), .speed(let id): id
        case .control(_, let id, _, _), .textVariation(_, let id, _), .textRun(_, _, let id, _): id
        }
    }

    /// The name its copied keyframes find their place on another clip by,
    /// for a parameter that is no effect's: a layer's volume pastes onto a
    /// clip's. Nil for one only a graph or a picked lane can say.
    var sharedName: String? {
        switch self {
        case .layerVolume, .clipVolume: "volume"
        case .layerPan, .clipPan: "pan"
        case .anchorPoint: "anchorPoint"
        case .speed: "speed"
        case .control, .textVariation, .patternCell, .patternRipple, .textRun: nil
        }
    }

    /// The parameter of `clipID` with that name.
    static func named(_ name: String, ofClip clipID: UUID) -> AnimatedParameter? {
        [.clipVolume(clipID: clipID), .clipPan(clipID: clipID), .anchorPoint(clipID: clipID), .speed(clipID: clipID)]
            .first { $0.sharedName == name }
    }
}

extension EditingProject {
    /// The keyframes at `times` of each parameter in `picked`, in the
    /// parameter's own times; nil when none of them is there.
    func copiedKeyframes(_ picked: [ParameterKey: [CMTime]]) -> CopiedKeyframes? {
        var found: [(lane: CopiedKeyframes.Lane, times: [Double], keyframes: [Keyframe<ComponentValue>])] = []
        for (key, times) in picked {
            guard let axis = timeAxis(of: key), let value = components(of: key) else { continue }
            let wanted = Set(times)
            let keyframes = value.keyframes.filter { wanted.contains($0.time) }
                .map { (time: axis.timelineTime(atKey: $0.time).seconds, keyframe: $0) }
                .sorted { $0.time < $1.time }
            guard !keyframes.isEmpty else { continue }
            found.append((
                CopiedKeyframes.Lane(key: rowKey(of: key), name: key.parameter.sharedName, keyframes: []),
                keyframes.map(\.time), keyframes.map(\.keyframe)
            ))
        }
        guard let earliest = found.compactMap({ $0.times.first }).min() else { return nil }
        let lanes = found.map { entry in
            var lane = entry.lane
            lane.keyframes = zip(entry.times, entry.keyframes).map { CopiedKeyframes.Keyframe($1, offset: $0 - earliest) }
            return lane
        }
        return CopiedKeyframes(lanes: lanes.sorted { Self.order($0) < Self.order($1) })
    }

    /// Copied lanes go effects' first, by effect and control, so the same
    /// keyframes always copy as the same text.
    private static func order(_ lane: CopiedKeyframes.Lane) -> (Int, String, Int, String) {
        guard let key = lane.key else { return (1, lane.name ?? "", 0, "") }
        return (0, key.effectKind, key.ordinal, key.control)
    }

    /// How the timeline's rows match a control of a clip's effects; nil for
    /// any other parameter.
    private func rowKey(of key: ParameterKey) -> ParameterRowKey? {
        guard case .control(_, let clipID, let effectID, let controlID) = key.parameter else { return nil }
        return clipAndLayer(clipID, in: key.timelineID)?.clip.parameterKey(effect: effectID, control: controlID)
    }

    /// The keyframes at `times` (source times) of each control of `clipID`
    /// in `picked`, by effect and control ID; nil with none, or none that
    /// can be a row.
    func copiedKeyframes(_ picked: [UUID: [UUID: [CMTime]]], ofClip clipID: UUID, in timelineID: UUID) -> CopiedKeyframes? {
        guard let clip = clipAndLayer(clipID, in: timelineID)?.clip else { return nil }
        var keys: [ParameterKey: [CMTime]] = [:]
        for (effectID, controls) in picked {
            for (controlID, times) in controls {
                guard let control = clip.effect(id: effectID)?.controls.first(id: controlID), control.isDrivable else { continue }
                keys[ParameterKey(
                    timelineID: timelineID, parameter: .control(control.kind, clipID: clipID, effectID: effectID, controlID: controlID)
                )] = times
            }
        }
        return copiedKeyframes(keys)
    }

    /// Pastes `copied` on `clipID` with its earliest keyframe at timeline
    /// `time`, each lane onto the same parameter of the clip (a control
    /// matched as the timeline's rows match it), or, with `onto` and one
    /// lane copied, onto that control when it has as many numbers. Pasted
    /// keyframes replace any at the same times. Returns how many were
    /// pasted.
    @discardableResult
    mutating func pasteKeyframes(
        _ copied: CopiedKeyframes, onClip clipID: UUID, in timelineID: UUID, at time: CMTime,
        onto: (effectID: UUID, controlID: UUID)? = nil
    ) -> Int {
        guard let clip = clipAndLayer(clipID, in: timelineID)?.clip else { return 0 }
        func control(_ effectID: UUID, _ controlID: UUID) -> AnimatedParameter? {
            guard let control = clip.effect(id: effectID)?.controls.first(id: controlID), control.isDrivable else { return nil }
            return .control(control.kind, clipID: clipID, effectID: effectID, controlID: controlID)
        }
        let hasSound = playsAudio(clip)
        var pasted = 0
        for lane in copied.lanes {
            let target: AnimatedParameter? = if let onto, copied.lanes.count == 1 {
                control(onto.effectID, onto.controlID)
            } else if let key = lane.key {
                clip.parameter(key).flatMap { control($0.effect.id, $0.control.id) }
            } else {
                lane.name.flatMap { ["volume", "pan"].contains($0) && !hasSound ? nil : AnimatedParameter.named($0, ofClip: clipID) }
            }
            guard let target else { continue }
            pasted += paste(lane, onto: ParameterKey(timelineID: timelineID, parameter: target), at: time).count
        }
        return pasted
    }

    /// Pastes `copied` onto one parameter, whatever its keyframes came
    /// from, with its earliest keyframe at timeline `time`: the one lane
    /// copied, or of several the one from the same parameter. Returns the
    /// parameter's times they were pasted at, none when it has another
    /// count of numbers than they do.
    @discardableResult
    mutating func pasteKeyframes(_ copied: CopiedKeyframes, onto key: ParameterKey, at time: CMTime) -> [CMTime] {
        let row = rowKey(of: key), name = key.parameter.sharedName
        let same = copied.lanes.first { lane in lane.key.map { $0 == row } ?? (lane.name != nil && lane.name == name) }
        guard let lane = copied.lanes.count == 1 ? copied.lanes.first : same else { return [] }
        return paste(lane, onto: key, at: time)
    }

    private mutating func paste(_ lane: CopiedKeyframes.Lane, onto key: ParameterKey, at time: CMTime) -> [CMTime] {
        guard let axis = timeAxis(of: key), let value = components(of: key), let timeline = timeline(id: key.timelineID) else { return [] }
        let width = value.value.values.count
        // A looped clip's speed is keyed in one of its iterations, wherever
        // in the loop the playhead is.
        let start = axis.looped == nil ? time : axis.timelineTime(atKey: axis.playheadKeyTime(atTimeline: time))
        let made = lane.keyframes.filter { $0.values.count == width }.map { frame in
            // On the frame nearest, as every keyframe is: offsets are
            // seconds, and cut down to a tick 234 of 995 frame-spaced ones
            // at 23.976 came out a tick early, so a later edit at that
            // frame made a second keyframe beside it (F94).
            let offset = CMTimeAdd(start, CMTime(seconds: frame.offset, preferredTimescale: ParameterTimeAxis.timescale))
            return frame.made(at: axis.keyTime(atTimeline: timeline.snappedToFrame(offset)), on: key.parameter)
        }
        guard !made.isEmpty else { return [] }
        let times = Set(made.map(\.time))
        editComponents(of: key) { number in
            let kept = number.keyframes.filter { !times.contains($0.time) }
            number = AnimatedValue(number.value, keyframes: (kept + made).sorted { $0.time < $1.time })
        }
        return made.map(\.time)
    }
}
