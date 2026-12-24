import CoreGraphics
import CoreMedia
import Foundation

/// What a layer of a pattern does at the edge of its cell
/// (docs/pattern-designer.md, "Glossary").
enum CellReach: String, CaseIterable, Sendable {
    /// Stops there, as a background does.
    case cutToCell
    /// Reaches whole into the neighboring instances.
    case overhangs

    var name: String {
        switch self {
        case .cutToCell: "Cut to Cell"
        case .overhangs: "Overhangs"
        }
    }
}

/// What makes a timeline a pattern: its layout, and its cell and Offset.
struct PatternSetup: Equatable, Sendable {
    var layout = PatternLayout.grid
    /// The cell's and the Offset's controls (`EffectKind.patternCell`),
    /// keyframed in the timeline's time as a clip's effects are in its own.
    var cell = Effect.newCell
    /// The waves that cross it (`EffectKind.patternRipple`), each on what
    /// those before it made (docs/pattern-ripples.md).
    var ripples: [Effect] = []
    /// How long the pattern lasts while it has no art, and so the art
    /// without an end of its own first put in it (`throughoutPattern`).
    /// With art, it lasts as long as that does.
    /// A new pattern's is one frame (`addPattern`).
    var length = Self.unsavedLength
    /// Drawn for its designer's Art with Neighbors: the instance being edited
    /// where its art is, without the Offset, and those around it dimmed. Only
    /// ever set on what the viewer is given (`viewingPattern`), never saved.
    var dimsNeighbors = false

    init(layout: PatternLayout = .grid, cell: Effect = .newCell) {
        self.layout = layout
        self.cell = cell
    }

    /// The length a project file leaves out, which was a new pattern's when
    /// files began to have one: a pattern saved without a length lasts this
    /// long, so it can't change with what new ones last.
    static let unsavedLength = CMTime(value: 1, timescale: 1)

    /// A new pattern's: Grid, with a cell a quarter of `frame`.
    init(in frame: CGSize) {
        cell.sizeShape(to: frame)
    }

    /// The layout and cell as they are at `time` of the pattern.
    func resolved(at time: CMTime) -> ResolvedPattern {
        ResolvedPattern(layout: layout, cell: cell, at: time)
    }
}

/// A pattern's layout, cell and Offset at one moment.
struct ResolvedPattern: Equatable, Sendable {
    var layout: PatternLayout
    var cell: PatternCell
    /// The cell's Center from the middle of the frame.
    var center: CGPoint
    /// The Offset, about the Center.
    var offset: CGAffineTransform
    /// The room kept round the art by Fit Cell to Art and Follow Art.
    var spacing: Double
    /// Whether the cell is sized to the art of each frame, which `cell`
    /// isn't yet (`following`).
    var followsArt: Bool
    /// What each coloring makes of the art's colors, the first nothing.
    var colorings = [ColorChange.none]

    var geometry: PatternGeometry { PatternGeometry(layout, cell) }

    init(layout: PatternLayout, cell effect: Effect, at time: CMTime) {
        func values(_ kind: ControlKind) -> [Double] {
            guard let control = effect.control(kind), control.enabled else { return kind.defaultValues }
            let values = control.values(at: time)
            return values.count == kind.defaultValues.count ? values.enumerated().map { kind.clamped($1, index: $0) } : kind.defaultValues
        }
        self.layout = layout
        let size = values(.cellSize)
        cell = PatternCell(
            width: size[0], height: size[1], stagger: values(.cellStagger)[0] / 100,
            staggerAxis: effect.choice(.cellStaggerAxis) ?? .rows, lean: values(.cellLean)[0], point: values(.cellPoint)[0] / 100,
            size: values(.cellSide)[0]
        ).limited
        let place = values(.cellCenter)
        center = CGPoint(x: place[0], y: place[1])
        offset = PatternMove(position: values(.offsetPosition), scale: values(.offsetScale), rotation: values(.offsetRotation)[0]).matrix
        spacing = values(.cellSpacing)[0]
        followsArt = effect.choice(.cellFollowsArt) == OnOff.on
        let count = effect.choice(.colorings) ?? ColoringCount.one
        colorings += ControlKind.coloringControls.prefix(count.number - 1).map { kinds in
            let tint = values(kinds[0]), isTinted = effect.control(kinds[0])?.enabled ?? true
            return ColorChange(
                hue: values(kinds[2])[0], saturation: values(kinds[3])[0], tint: tint, amount: isTinted ? values(kinds[1])[0] * tint[3] : 0,
                brightness: values(kinds[4])[0]
            )
        }
    }

    /// Follow Art's cell in the frame `art` was found in: the smallest that
    /// holds it. The Center stays where it is set, or art moving across
    /// would seem to stand still. The cell as set where there is no art.
    func followed(_ art: [ArtOutline], cutLayers: Set<UUID>) -> PatternCell {
        guard followsArt else { return cell }
        return PatternFit(layout, cell, around: ArtOutline.sizing(art, cutLayers: cutLayers), spacing: spacing)?.cell ?? cell
    }
}

/// A Position, Scale and Rotation, as the Offset and Contents have.
struct PatternMove {
    var position: [Double]
    var scale: [Double]
    var rotation: Double

    /// Scaled, turned, then moved, as Transform does.
    var matrix: CGAffineTransform {
        turned.concatenating(CGAffineTransform(translationX: position[0], y: position[1]))
    }

    var turned: CGAffineTransform {
        CGAffineTransform(scaleX: Self.kept(scale[0]), y: Self.kept(scale[1])).concatenating(CGAffineTransform(rotationAngle: rotation * .pi / 180))
    }

    /// A pattern of no size can't be undone to find its instances.
    private static func kept(_ percent: Double) -> Double { abs(percent) < 0.01 ? 1e-4 : percent / 100 }
}

/// What Contents' Position counts in.
enum ContentsUnits: String, CaseIterable, Sendable {
    case pixels, strides

    var name: String {
        switch self {
        case .pixels: "Pixels"
        case .strides: "Strides"
        }
    }
}

extension PatternCell.StaggerAxis {
    var name: String {
        switch self {
        case .rows: "Rows"
        case .columns: "Columns"
        }
    }
}

/// Where a pattern clip puts its pattern: the size of its bounds and its
/// Contents, at one moment.
struct ResolvedPlacement: Equatable, Sendable {
    /// Nil while they are the frame's.
    var size: CGSize?
    var units = ContentsUnits.pixels
    var position = [0.0, 0.0]
    var scale = [100.0, 100.0]
    var rotation = 0.0

    init() {}

    /// Read from a clip's Pattern group, at `time` of the clip.
    init(_ effect: Effect?, at time: CMTime) {
        guard let effect else { return }
        func values(_ kind: ControlKind) -> [Double]? {
            guard let control = effect.control(kind), control.enabled else { return nil }
            let values = control.values(at: time)
            return values.count == kind.defaultValues.count ? values : nil
        }
        size = values(.patternSize).map { CGSize(width: max(0, $0[0]), height: max(0, $0[1])) }
        units = effect.choice(.contentsUnits) ?? .pixels
        position = values(.contentsPosition) ?? position
        scale = values(.contentsScale) ?? scale
        rotation = values(.contentsRotation)?[0] ?? rotation
    }

    /// The move, about the middle of the bounds. A Position in strides is
    /// of those the pattern has there before Contents' Scale and Rotation,
    /// so that a whole number of them changes nothing.
    func matrix(strides: [CGVector]) -> CGAffineTransform {
        let move = PatternMove(position: position, scale: scale, rotation: rotation)
        guard units == .strides, strides.count == 2 else { return move.matrix }
        return CGAffineTransform(
            translationX: strides[0].dx * position[0] + strides[1].dx * position[1],
            y: strides[0].dy * position[0] + strides[1].dy * position[1]
        ).concatenating(move.turned)
    }
}

extension Timeline {
    var isPattern: Bool { pattern != nil }

    /// A pattern's cell, Offset and ripples as a clip as long as it is, which
    /// draws and animates them by a clip's rules. Its ID is the pattern's. Nil
    /// for a plain timeline.
    var cellClip: TimelineClip? {
        guard let pattern else { return nil }
        var clip = TimelineClip(id: id, source: .graphic, startOffset: .zero, trimStart: .zero, trimEnd: duration, streams: .video)
        clip.effects = pattern.effects
        return clip
    }

    /// The layers of a pattern whose colors stay the same in every instance.
    var plainLayers: Set<UUID> { Set(layers.filter(\.keepsColors).map(\.id)) }

    /// The layers of a pattern that its ripples leave as they are.
    var stillLayers: Set<UUID> { Set(layers.filter(\.holdsStill).map(\.id)) }

    /// The layers of a pattern that end at the cell.
    var cutLayers: Set<UUID> {
        Set(layers.filter { $0.cellReach == .cutToCell }.map(\.id))
    }
}

extension TimelineClip {
    /// A pattern clip's Pattern group, the first of its effects.
    var patternPlacement: Effect? { effects.first { $0.kind == .patternClip } }

    /// Keeps the Pattern group a pattern clip's own after an edit of its
    /// effects: first of them, once, and never taken away or put on
    /// another clip, whatever was pasted, moved or deleted. `placement` is
    /// what it was before, nil for a clip that places no pattern.
    mutating func keepPatternGroup(_ placement: Effect?) {
        // One that plays only the pattern's sound has none.
        let placement = streams == .audio ? nil : placement
        let groups = effects.count { $0.kind == .patternClip }
        guard placement != nil || groups > 0 else { return }
        if placement != nil, groups == 1, effects.first?.kind == .patternClip { return }
        let own = placement.flatMap { before in effects.first { $0.id == before.id } ?? before }
        effects.removeAll { $0.kind == .patternClip }
        if let own { effects.insert(own, at: 0) }
    }

    /// Puts the keyframes of a pattern clip's Pattern group back where they
    /// were on the timeline in `old`, the clip before it was retimed: its
    /// speed is its pattern's, and Contents move no faster for it.
    mutating func keepPatternPlacement(where old: TimelineClip, frame: CMTime) {
        guard let index = effects.firstIndex(where: { $0.kind == .patternClip }) else { return }
        let clip = self, turned = old.isReversed != isReversed
        for c in effects[index].controls.indices where effects[index].controls[c].isAnimated {
            let number = effects[index].controls[c].number
            var keyframes = number.keyframes.map { keyframe in
                var moved = keyframe
                moved.time = clip.shownSourceTime(atTimelineTime: old.timelineTime(forShownSourceTime: keyframe.time, frame: frame), frame: frame)
                if turned { (moved.easeIn, moved.easeOut) = (keyframe.easeOut, keyframe.easeIn) }
                return moved
            }
            if turned {
                // A hold is on the side of it that is later on the timeline.
                for k in keyframes.indices { keyframes[k].hold = k > 0 && number.keyframes[k - 1].hold }
            }
            effects[index].controls[c].number = AnimatedValue(number.value, keyframes: keyframes)
        }
    }

    /// Whether its picture is the same at every moment its source plays:
    /// nothing on it is keyframed or moves by itself.
    fileprivate var holdsStill: Bool {
        transitionIn == nil && transitionOut == nil && !anchorPoint.isAnimated && !effects.contains { effect in
            guard effect.enabled else { return false }
            return effect.changesOnItsOwn || !effect.animatedRanges.isEmpty || effect.input != nil || !effect.missing.isNil
        }
    }
}

extension Timeline {
    /// Whether it is a pattern of a single frame: one picture, with no time
    /// to show, play or loop.
    var isOnePicture: Bool { isPattern && durationInFrames <= 1 }

    /// Whether anything in it, or its cell, is keyframed.
    var hasKeyframes: Bool {
        pattern?.effects.contains { $0.controls.contains(where: \.isAnimated) } == true || layers.contains { layer in
            layer.clips.contains { clip in
                clip.anchorPoint.isAnimated || clip.effects.contains { effect in
                    effect.kind.isKeyframing || effect.controls.contains(where: \.isAnimated) || !effect.animatedRanges.isEmpty
                }
            }
        }
    }
}

private extension Optional {
    var isNil: Bool { self == nil }
}

extension EditingProject {
    /// The pattern `clip` places; nil for any other clip.
    func pattern(of clip: TimelineClip) -> Timeline? {
        guard case .timeline(let id) = clip.source, let timeline = timeline(id: id), timeline.isPattern else { return nil }
        return timeline
    }

    /// Whether the picture of `timeline` doesn't depend on time, so that as
    /// a pattern it has no end: nothing in it moves, plays or sounds, and
    /// every clip lasts from its first frame to its last. A pattern of a
    /// single frame has one picture whatever is in it, and is held rather
    /// than gone round again at every frame.
    func isStill(_ timeline: Timeline) -> Bool {
        var visited: Set<UUID> = []
        return isStill(timeline, visited: &visited)
    }

    /// Whether it would be without its own ripples, which some things about
    /// a pattern don't go by.
    func isStillAtRest(_ timeline: Timeline) -> Bool {
        var timeline = timeline
        timeline.pattern?.ripples = []
        return isStill(timeline)
    }

    private func isStill(_ timeline: Timeline, visited: inout Set<UUID>) -> Bool {
        guard visited.insert(timeline.id).inserted else { return true }
        if timeline.isPattern, timeline.duration <= timeline.frameDuration { return true }
        if let pattern = timeline.pattern, pattern.effects.contains(where: { effect in
            // A ripple's waves move without a keyframe.
            effect.hasMovingWaves || effect.enabled && effect.controls.contains { $0.enabled && $0.isAnimated }
        }) { return false }
        let end = timeline.duration
        return timeline.layers.allSatisfy { layer in
            layer.clips.allSatisfy { clip in
                guard layer.plays(clip) else { return true }
                guard layer.kind == .video, clip.holdsStill, clip.startOffset == .zero,
                      CMTimeAbsoluteValue(CMTimeSubtract(clip.endOffset, end)) < Timeline.abutmentTolerance
                else { return false }
                switch clip.source {
                case .graphic, .adjustment: return true
                case .media(let id): return mediaClip(id: id)?.kind == .image
                case .timeline(let id):
                    guard let inside = self.timeline(id: id) else { return true }
                    return isStill(inside, visited: &visited)
                }
            }
        }
    }

    /// Whether `clip` places a pattern whose picture never changes.
    func isStillPattern(_ clip: TimelineClip) -> Bool {
        pattern(of: clip).map(isStill) ?? false
    }

    /// How the source time of a clip placing `pattern` falls in it; nil
    /// while it is still, when it has no end.
    func patternFold(of clip: TimelineClip, in pattern: Timeline) -> SourceFold? {
        guard pattern.duration > .zero, !isStill(pattern) else { return nil }
        return SourceFold.looping(clip.loop, over: SourceFold(mode: clip.afterItsEnd ?? .loop, length: pattern.duration))
    }

    /// Adds a pattern, empty and one frame long, the settings of `like` its
    /// own.
    @discardableResult
    mutating func addPattern(name: String, like timeline: Timeline) -> UUID {
        let id = addTimeline(name: name, frameSize: timeline.frameSize, frameRate: timeline.frameRate, colorSpace: timeline.colorSpace)
        updateTimeline(id) {
            var pattern = PatternSetup(in: $0.frameSize)
            pattern.length = $0.frameDuration
            $0.pattern = pattern
        }
        return id
    }

    /// A name no timeline has: "Pattern", "Pattern 2".
    func newPatternName() -> String {
        timelines.contains { $0.name == "Pattern" } ? numberedName(like: "Pattern") : "Pattern"
    }

    /// `name` with the first number from 2 after it that no timeline has,
    /// in place of one it ends in.
    func numberedName(like name: String, besides others: Set<String> = []) -> String {
        let taken = Set(timelines.map(\.name)).union(others)
        var words = name.split(separator: " ", omittingEmptySubsequences: false)
        if words.count > 1, Int(words[words.count - 1]) != nil { words.removeLast() }
        let base = words.joined(separator: " ")
        return (2...).lazy.map { "\(base) \($0)" }.first { !taken.contains($0) } ?? base
    }

    /// Changes a pattern's layout, cell or Offset.
    mutating func editPattern(_ timelineID: UUID, _ change: (inout PatternSetup) -> Void) {
        updateTimeline(timelineID) { timeline in
            guard let before = timeline.pattern else { return }
            let layout = before.layout
            change(&timeline.pattern!)
            timeline.pattern?.keepLooping(as: before)
            // Another layout has other lines.
            if timeline.pattern?.layout != layout { timeline.releaseJoins() }
        }
    }

    /// Gives every clip that places a pattern its Pattern group, first of
    /// its effects, and takes it from every clip that doesn't.
    mutating func settlePatternClips() {
        let patterns = Set(timelines.filter(\.isPattern).map(\.id))
        for t in timelines.indices {
            for l in timelines[t].layers.indices {
                for c in timelines[t].layers[l].clips.indices {
                    let clip = timelines[t].layers[l].clips[c]
                    var places = false
                    // One that plays only a pattern's sound shows none of it.
                    if case .timeline(let id) = clip.source, clip.streams != .audio { places = patterns.contains(id) }
                    guard places || clip.patternPlacement != nil else { continue }
                    if places, clip.effects.first?.kind == .patternClip, clip.effects.count(where: { $0.kind == .patternClip }) == 1 { continue }
                    var effects = clip.effects.filter { $0.kind != .patternClip }
                    if places { effects.insert(clip.patternPlacement ?? .patternPlacement(in: timelines[t].frameSize), at: 0) }
                    timelines[t].layers[l].clips[c].effects = effects
                }
            }
        }
    }

    /// A new clip for a layer of `timeline` with nothing else on it: in a
    /// pattern, one with no end of its own lasts from the pattern's first
    /// frame to its last, so that the pattern stays still.
    func throughoutPattern(_ clip: TimelineClip, in timeline: Timeline) -> TimelineClip {
        guard timeline.isPattern, hasEndlessSource(clip) else { return clip }
        var clip = clip
        clip.startOffset = .zero
        if timeline.duration > .zero { clip = clip.lasting(timeline.duration) }
        return clip
    }

    /// A new layer of stills or footage for the pattern `timeline`, each
    /// picture made small enough to be whole inside the cell, whatever its
    /// shape: it is fitted to the frame, and the frame to the cell.
    func fittedToCell(_ layer: TimelineLayer, in timeline: Timeline) -> TimelineLayer {
        guard let pattern = timeline.pattern, layer.kind == .video else { return layer }
        var layer = layer
        if layer.clips.count == 1 { layer.clips = [throughoutPattern(layer.clips[0], in: timeline)] }
        let resolved = pattern.resolved(at: .zero)
        let corners = resolved.geometry.corners
        let room = CGSize(
            width: (corners.map(\.x).max() ?? 0) - (corners.map(\.x).min() ?? 0), height: (corners.map(\.y).max() ?? 0) - (corners.map(\.y).min() ?? 0)
        )
        let scale = (100 * PatternDraw.fit(timeline.frameSize, in: room) * 100).rounded(.down) / 100
        guard scale > 0, scale < 100 else { return layer }
        for index in layer.clips.indices {
            var transform = Effect(kind: .transform)
            transform.changeControl(.scale) { $0.number = AnimatedValue(ComponentValue(values: [scale, scale])) }
            transform.changeControl(.position) { $0.number = AnimatedValue(ComponentValue(values: [Double(resolved.center.x), Double(resolved.center.y)])) }
            layer.clips[index].effects.append(transform)
        }
        return layer
    }

    /// Whether `index` of a pattern's layers is where a new layer would go
    /// that an empty one already there can stand in for, such as those a
    /// new pattern starts with: the first that does the same at the cell's
    /// edge. Its position; nil for none.
    func emptyLayer(for layer: TimelineLayer, at index: Int = 0, in timeline: Timeline) -> Int? {
        guard timeline.isPattern, index == 0, layer.kind == .video else { return nil }
        return timeline.layers.firstIndex {
            $0.kind == .video && $0.clips.isEmpty && $0.cellReach == layer.cellReach && !$0.isHidden && $0.mask == nil
        }
    }

    /// The clips of `pattern` that reach its end and can go on past it, as
    /// shapes, text and stills can: those its length is changed by.
    private func clipsSettingLength(of pattern: Timeline) -> Set<UUID> {
        let end = pattern.duration
        func goesOn(_ clip: TimelineClip) -> Bool {
            if case .timeline(let id) = clip.source { return timeline(id: id).map(isStill) ?? false }
            return hasEndlessSource(clip)
        }
        return Set(pattern.layers.filter { $0.kind == .video }.flatMap(\.clips).filter { clip in
            CMTimeAbsoluteValue(CMTimeSubtract(clip.endOffset, end)) < Timeline.abutmentTolerance && goesOn(clip)
        }.map(\.id))
    }

    /// How many frames to offer a pattern of one that has keyframes, which
    /// a single frame can't show: a second's worth. Nil for any other, and
    /// where its length can't be set.
    func framesToOffer(_ pattern: Timeline) -> Int? {
        guard pattern.isOnePicture, pattern.hasKeyframes, shortestLength(of: pattern) != nil else { return nil }
        return framesInASecond(of: pattern)
    }

    /// The frames a pattern of one is given to move in.
    func framesInASecond(of pattern: Timeline) -> Int { max(2, Int(pattern.frameRate.rounded())) }

    /// The shortest `pattern` can be made by its length alone: a frame, or
    /// as long as what in it stays where it is. Nil where its length can't
    /// be set, since footage, sound or a section ends it.
    func shortestLength(of pattern: Timeline) -> CMTime? {
        let setting = clipsSettingLength(of: pattern), frame = pattern.frameDuration
        var shortest = frame
        for clip in pattern.layers.flatMap(\.clips) {
            shortest = CMTimeMaximum(shortest, setting.contains(clip.id) ? CMTimeAdd(clip.startOffset, frame) : clip.endOffset)
        }
        for section in pattern.sections { shortest = CMTimeMaximum(shortest, section.end) }
        guard pattern.hasContent, setting.isEmpty else { return pattern.frameAligned(shortest, .up) }
        return nil
    }

    /// Puts the end of a pattern, and of the clips that reach it, at
    /// `length`, or as near as `shortestLength(of:)` allows. Whether it is
    /// still or animated, keyframes stay at their times, but for those of
    /// the cell and the Offset at its end, which close a loop
    /// (`moveClosingKeyframes`).
    mutating func setLength(ofPattern timelineID: UUID, to length: CMTime) {
        guard let pattern = timeline(id: timelineID), pattern.isPattern, let shortest = shortestLength(of: pattern) else { return }
        let length = CMTimeMaximum(shortest, pattern.frameAligned(length, .nearest)), setting = clipsSettingLength(of: pattern)
        updateTimeline(timelineID) { timeline in
            timeline.pattern?.length = length
            timeline.pattern?.moveClosingKeyframes(from: pattern.duration, to: length)
            for l in timeline.layers.indices {
                for c in timeline.layers[l].clips.indices where setting.contains(timeline.layers[l].clips[c].id) {
                    let clip = timeline.layers[l].clips[c]
                    timeline.layers[l].clips[c] = clip.lasting(CMTimeSubtract(length, clip.startOffset))
                }
            }
        }
    }

    /// Sets the Contents' Scale of the pattern clips to the one that undoes
    /// the fit, so that a pixel of the pattern is one of the timeline: at
    /// the moment `time` gives for each where it is keyframed.
    mutating func setActualSize(ofPatternClips ids: some Sequence<UUID>, in timelineID: UUID, at time: (TimelineClip) -> CMTime) {
        guard let frame = timeline(id: timelineID)?.frameSize else { return }
        for id in ids {
            guard let clip = clipAndLayer(id, in: timelineID)?.clip, let pattern = pattern(of: clip), let placement = clip.patternPlacement else { continue }
            let scale = 100 / PatternDraw.fit(pattern.frameSize, in: frame)
            let at = time(clip)
            editEffect(placement.id, ofClip: id, in: timelineID) { effect in
                effect.changeControl(.contentsScale) { control in
                    control.enabled = true
                    control.number.set(ComponentValue(values: [scale, scale]), at: at)
                }
            }
        }
    }

    /// The box of a pattern clip's bounds in a frame of `frameSize`, before
    /// its Transform.
    func patternBounds(of clip: TimelineClip, frameSize: CGSize, at sourceTime: CMTime) -> CGRect {
        let size = ResolvedPlacement(clip.patternPlacement, at: sourceTime).size ?? frameSize
        return CGRect(x: (frameSize.width - size.width) / 2, y: (frameSize.height - size.height) / 2, width: size.width, height: size.height)
    }
}

extension Effect {
    /// A new pattern clip's Pattern group, its Size the frame's until it is
    /// switched on.
    static func patternPlacement(in frame: CGSize) -> Effect {
        var effect = Effect(kind: .patternClip)
        effect.sizeShape(to: frame)
        return effect
    }

    /// Gives a pattern clip's bounds a size of their own, starting at the
    /// frame's, or has them follow the frame again.
    mutating func setPatternSize(isOwn: Bool, in frame: CGSize) {
        changeControl(.patternSize) { control in
            control.enabled = isOwn
            control.number = AnimatedValue(ComponentValue(values: [Double(frame.width), Double(frame.height)]))
        }
    }
}
