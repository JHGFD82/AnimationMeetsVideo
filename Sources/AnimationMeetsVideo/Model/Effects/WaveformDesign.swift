import CoreMedia
import Foundation

/// What the Waveform Designer does to a clip (see
/// docs/waveform-designer.md): styles put on without moving the waveform,
/// and a shape above it to draw along.
extension TimelineClip {
    /// The Waveform the designer works on: the one picked, or the first.
    func designedWaveform(picked: UUID?) -> Effect? {
        let waves = effects.filter { $0.kind == .waveform }
        return waves.first { $0.id == picked } ?? waves.first
    }
}

extension Effect {
    /// Where a Waveform is and how big, which a style leaves alone.
    static let waveformPlacing: Set<ControlKind> = [.waveStart, .waveEnd, .waveCenter, .waveRadius, .waveAngle, .waveSweep, .waveHeight]

    /// Everything else of a Waveform as `style` has it, its keyframes
    /// gone. One along a path stays on it.
    mutating func takeWaveformStyle(_ style: Effect) {
        guard kind == .waveform, style.kind == .waveform else { return }
        let isOnPath = choice(.waveShape, as: WaveformShape.self) == .path
        for control in style.controls where !Self.waveformPlacing.contains(control.kind) && !(isOnPath && control.kind == .waveShape) {
            changeControl(control.kind) { own in
                let id = own.id
                own = control
                own.id = id
            }
        }
    }
}

extension EditingProject {
    /// Sets the numbers of an effect's setting at source time `time`, on:
    /// a keyframe there when it is animated.
    mutating func setNumbers(_ values: [Double], of kind: ControlKind, ofEffect effectID: UUID, clip clipID: UUID, in timelineID: UUID, at time: CMTime) {
        editEffect(effectID, ofClip: clipID, in: timelineID) { effect in
            if effect.control(kind) == nil { effect.addControl(kind) }
            effect.changeControl(kind) { control in
                control.enabled = true
                control.number.set(ComponentValue(values: values), at: time)
            }
        }
    }
}

extension [Effect] {
    /// The shapes a Waveform can be drawn along: those with one outline.
    var followableShapes: [Effect] { filter { EffectKind.combinableShapes.contains($0.kind) } }

    /// The shape the Waveform `id` is drawn along with its Shape set to
    /// Path: the last one above it that draws and isn't text, as the
    /// folding has it (`StackFolding`).
    func shapeFollowed(by id: UUID) -> Effect? {
        guard let index = index(of: id) else { return nil }
        return self[..<index].last { $0.enabled && $0.kind.drawsShape && ![.text, .waveform].contains($0.kind) }
    }

    /// Why a Waveform set to follow a path draws nothing, for a note by its
    /// settings; nil when it does draw.
    func followingNote(for effect: Effect) -> String? {
        guard effect.kind == .waveform, effect.choice(.waveShape, as: WaveformShape.self) == .path, shapeFollowed(by: effect.id) == nil else { return nil }
        return "There is no shape above it to draw along. Add a Path above it in the same clip."
    }

    /// Puts the shape `shapeID` right above the Waveform `id`, which is
    /// drawn along it from now on.
    mutating func drawWaveform(_ id: UUID, along shapeID: UUID) {
        guard let from = index(of: shapeID), index(of: id) != nil else { return }
        if shapeFollowed(by: id)?.id != shapeID {
            let shape = remove(at: from)
            guard let wave = index(of: id) else { return }
            insert(shape, at: wave)
        }
        guard let wave = index(of: id) else { return }
        self[wave].changeControl(.waveShape) {
            $0.enabled = true
            $0.choice = WaveformShape.path.rawValue
        }
    }

    /// Adds a Path with nothing drawn yet above the Waveform `id`, for the
    /// pen, with no fill or stroke, since it is there to be followed.
    /// Returns it.
    mutating func addPathForWaveform(_ id: UUID) -> UUID? {
        guard index(of: id) != nil else { return nil }
        var path = Effect.make(.path, among: self)
        for paint in [ControlKind.fill, .stroke] { path.changeControl(paint) { $0.enabled = false } }
        insert(path, at: 0)
        drawWaveform(id, along: path.id)
        return path.id
    }
}

/// The loudest or quietest stretch of a sound, to set a Waveform up by:
/// what suits one often fails in the other.
enum WaveformStretch: String, CaseIterable, Identifiable, Sendable {
    case loudest, quietest

    var id: Self { self }

    /// Below this many decibels it is a gap, not a quiet part.
    static let silence = -60.0

    /// Where in `levels` (decibels, evenly spaced) a run of `count` is the
    /// loudest or quietest by its average, runs with silence in them left
    /// out for the quietest while there is any other. Nil without a whole
    /// run.
    func start(in levels: [Double], count: Int) -> Int? {
        guard count > 0, levels.count >= count else { return nil }
        var sum = levels[..<count].reduce(0, +)
        var gaps = levels[..<count].count(where: { $0 < Self.silence })
        var means = [sum / Double(count)], sounding = gaps == 0 ? [0] : []
        for index in count..<levels.count {
            let left = levels[index - count]
            sum += levels[index] - left
            gaps += (levels[index] < Self.silence ? 1 : 0) - (left < Self.silence ? 1 : 0)
            if gaps == 0 { sounding.append(means.count) }
            means.append(sum / Double(count))
        }
        switch self {
        case .loudest: return means.indices.max { means[$0] < means[$1] }
        case .quietest:
            return (sounding.isEmpty ? Array(means.indices) : sounding).min { means[$0] < means[$1] }
        }
    }
}
