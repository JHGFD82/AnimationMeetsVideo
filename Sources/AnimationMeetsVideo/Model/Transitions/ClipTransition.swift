import CoreGraphics
import CoreMedia
import Foundation
import os

/// The groups the transitions panel shows its kinds in, by what a kind
/// does to the pictures.
enum TransitionCategory: String, CaseIterable, Identifiable {
    /// The two pictures are blended; nothing moves.
    case dissolves
    /// A shape uncovers the next picture; neither picture moves.
    case wipes
    /// The pictures move flat on the screen.
    case moves
    /// The pictures move in space, in perspective.
    case threeD
    /// The pictures themselves are blurred, distorted or broken up.
    case stylized
    /// Sound alone: a sound clip fades in and out, and two crossfade at a
    /// joined cut. They go on clips that make sound and draw no picture.
    case audio

    var id: Self { self }

    var name: String {
        switch self {
        case .dissolves: "Dissolves"
        case .wipes: "Wipes"
        case .moves: "Moves"
        case .threeD: "3D"
        case .stylized: "Stylized"
        case .audio: "Audio"
        }
    }
}

/// The kinds of transition the transitions panel offers. Each one brings a
/// clip in at its leading edge or takes it out at its trailing edge, over
/// whatever is showing underneath it: lower layers, or the outgoing clip's
/// extra frames when two clips on the same layer meet at a cut.
///
/// They sit below the clip's effect stack and act on its result. Cross
/// dissolve, wipe, slide, zoom and spin change the clip's own picture
/// (`EdgeTransitions.Effect`); the film dissolve keys on brightness; the
/// rest are drawn from the whole pictures before and after them
/// (`drawsTwoPictures`). All are drawn by `LayeredCompositor`, which the
/// viewer and export share, so they match.
enum TransitionKind: String, CaseIterable, Identifiable {
    case crossDissolve
    case filmDissolve
    case dipToColor
    case additiveDissolve
    case channelDissolve
    case blurDissolve
    case lightLeak
    case wipe
    case iris
    case clockWipe
    case blinds
    case grid
    case matteWipe
    case halftone
    case slide
    case push
    case split
    case zoom
    case crossZoom
    case spin
    case whipPan
    case slices
    case flip
    case cube
    case pageCurl
    case doors
    case pixelate
    case ripple
    case speedLines
    case glitch
    case morph
    case crossfade
    case equalPowerCrossfade
    case linearCrossfade

    var id: Self { self }

    var name: String {
        switch self {
        case .crossDissolve: "Cross Dissolve"
        case .filmDissolve: "Film Dissolve"
        case .dipToColor: "Dip to Color"
        case .additiveDissolve: "Additive Dissolve"
        case .channelDissolve: "Channel Dissolve"
        case .blurDissolve: "Blur Dissolve"
        case .lightLeak: "Light Leak"
        case .wipe: "Wipe"
        case .iris: "Iris"
        case .clockWipe: "Clock Wipe"
        case .blinds: "Blinds"
        case .grid: "Grid"
        case .matteWipe: "Matte Wipe"
        case .halftone: "Halftone"
        case .slide: "Slide"
        case .push: "Push"
        case .split: "Split"
        case .zoom: "Zoom"
        case .crossZoom: "Cross Zoom"
        case .spin: "Spin"
        case .whipPan: "Whip Pan"
        case .slices: "Slices"
        case .flip: "Flip"
        case .cube: "Cube"
        case .pageCurl: "Page Curl"
        case .doors: "Doors"
        case .pixelate: "Pixelate"
        case .ripple: "Ripple"
        case .speedLines: "Speed Lines"
        case .glitch: "Glitch"
        case .morph: "Morph"
        case .crossfade: "Crossfade"
        case .equalPowerCrossfade: "Equal Power"
        case .linearCrossfade: "Linear"
        }
    }

    /// The shape an audio transition fades its sound with, at an open end
    /// as at a joined cut; nil for the transitions of pictures, whose
    /// sound fades as `AudioFade` says.
    var soundShape: AudioCrossfade? {
        switch self {
        case .crossfade: .sCurve
        case .equalPowerCrossfade: .equalPower
        case .linearCrossfade: .linear
        default: nil
        }
    }

    /// Whether it is a transition of sound, for clips with no picture.
    var isAudio: Bool { category == .audio }

    var category: TransitionCategory {
        switch self {
        case .crossDissolve, .filmDissolve, .dipToColor, .additiveDissolve, .channelDissolve, .blurDissolve, .lightLeak: .dissolves
        case .wipe, .iris, .clockWipe, .blinds, .grid, .matteWipe, .halftone: .wipes
        case .slide, .push, .split, .zoom, .crossZoom, .spin, .whipPan, .slices: .moves
        case .flip, .cube, .pageCurl, .doors: .threeD
        case .pixelate, .ripple, .speedLines, .glitch, .morph: .stylized
        case .crossfade, .equalPowerCrossfade, .linearCrossfade: .audio
        }
    }

    /// What can be set on it besides its length and curve, and its
    /// `numbers`.
    var settings: [TransitionSetting] {
        switch self {
        case .slide, .push, .split, .pageCurl, .doors, .whipPan: [.direction]
        case .wipe, .flip, .cube: [.direction, .color]
        case .slices, .halftone: [.direction, .count]
        case .lightLeak: [.color, .direction, .amount]
        case .speedLines: [.fill, .color, .center, .amount, .bulge]
        case .crossZoom: [.zoomMotion, .center, .amount, .fringing, .bulge]
        case .ripple: [.center, .amount]
        case .pixelate, .glitch, .morph: [.amount]
        case .iris: [.shape, .center]
        case .clockWipe, .zoom, .spin: [.center]
        case .blinds: [.direction, .count]
        case .grid: [.count, .order]
        case .matteWipe: [.matte]
        case .dipToColor: [.color]
        case .blurDissolve: [.amount]
        case .crossDissolve, .filmDissolve, .additiveDissolve, .channelDissolve: []
        case .crossfade, .equalPowerCrossfade, .linearCrossfade: []
        }
    }

    /// What its amount setting controls, in the inspector.
    var amountName: String {
        switch self {
        case .blurDissolve, .crossZoom: "Blur"
        case .pixelate: "Block size"
        case .ripple: "Wave height"
        case .glitch: "Intensity"
        case .morph: "Motion"
        case .lightLeak: "Brightness"
        case .speedLines: "Coverage"
        default: "Amount"
        }
    }

    /// What its count setting counts, in the inspector.
    var countName: String {
        switch self {
        case .grid: "Columns"
        case .halftone: "Dots across"
        case .slices: "Slices"
        default: "Strips"
        }
    }

    /// The settings a newly dropped transition gets.
    var defaultOptions: TransitionOptions {
        var options = TransitionOptions()
        // A morph follows the motion fully unless told otherwise.
        if self == .morph { options.amount = 1 }
        if self == .halftone { options.count = 24 }
        if self == .lightLeak {
            options.color = TransitionColor(red: 1, green: 0.5, blue: 0.15)
            options.amount = 0.7
        }
        if self == .speedLines { options.amount = 0.7 }
        return options
    }

    /// The curve a newly dropped transition gets. Moves start and stop
    /// gently; fades and wipes run evenly.
    var defaultCurve: TransitionCurve {
        switch category {
        case .moves, .threeD: Self.easyEaseCurve
        case .dissolves, .wipes, .stylized, .audio: .linear
        }
    }

    private static let easyEaseCurve = TransitionCurve(preset: .easyEase)

    var systemImage: String {
        switch self {
        case .crossDissolve: "circle.lefthalf.filled"
        case .filmDissolve: "sun.max"
        case .dipToColor: "circle.fill"
        case .additiveDissolve: "plus.circle"
        case .channelDissolve: "camera.filters"
        case .blurDissolve: "aqi.medium"
        case .lightLeak: "sun.haze"
        case .wipe: "arrow.right.to.line"
        case .iris: "circle.dashed"
        case .clockWipe: "clock"
        case .blinds: "blinds.vertical.open"
        case .grid: "square.grid.3x3"
        case .matteWipe: "circle.hexagongrid"
        case .halftone: "circle.grid.3x3.fill"
        case .slide: "rectangle.righthalf.inset.filled.arrow.right"
        case .push: "rectangle.portrait.arrowtriangle.2.outward"
        case .split: "rectangle.split.2x1"
        case .zoom: "arrow.up.left.and.arrow.down.right"
        case .crossZoom: "scope"
        case .spin: "arrow.trianglehead.2.clockwise.rotate.90"
        case .whipPan: "wind"
        case .slices: "line.3.horizontal"
        case .flip: "arrow.left.and.right.righttriangle.left.righttriangle.right"
        case .cube: "cube"
        case .pageCurl: "book.pages"
        case .doors: "door.left.hand.open"
        case .pixelate: "squareshape.split.3x3"
        case .ripple: "drop.circle"
        case .speedLines: "rays"
        case .glitch: "tv.badge.wifi"
        case .morph: "wand.and.rays"
        case .crossfade: "waveform.path"
        case .equalPowerCrossfade: "speaker.wave.2"
        case .linearCrossfade: "line.diagonal"
        }
    }

    /// Whether it is drawn from the two whole pictures, the one before it
    /// and the one after, by `TransitionRenderer`. The rest change the
    /// clip's own picture: its opacity, position and crop
    /// (`EdgeTransitions.Effect`), or for the film dissolve its key
    /// (`LumaReveal`); a wipe's and a zoom's settings can need both
    /// pictures all the same (`drawsTwoPictures(with:)`).
    var drawsTwoPictures: Bool {
        switch self {
        case .crossDissolve, .filmDissolve, .wipe, .slide, .zoom, .spin: false
        case .push, .split, .crossZoom, .whipPan, .slices: true
        case .flip, .cube, .pageCurl, .doors: true
        case .pixelate, .ripple, .speedLines, .glitch, .morph: true
        case .dipToColor, .additiveDissolve, .channelDissolve, .blurDissolve, .lightLeak: true
        case .iris, .clockWipe, .blinds, .grid, .matteWipe, .halftone: true
        // Sound alone: the picture is left as it is.
        case .crossfade, .equalPowerCrossfade, .linearCrossfade: false
        }
    }

    /// Whether a transition of this kind set to `options` is drawn from the
    /// two whole pictures: a wipe with more than a plain upright edge, and
    /// a zoom that blurs or moves the other picture, are.
    func drawsTwoPictures(with options: TransitionOptions) -> Bool {
        switch self {
        case .wipe: options.numbers.keys.contains { numbers.contains($0) }
        case .zoom: options.value(.blur, on: self) > 0 || options.value(.beforeZoom, on: self) > 0
        default: drawsTwoPictures
        }
    }

    /// The settings this kind starts with when it replaces `previous`:
    /// the same kind keeps all of them, another keeps those both offer.
    func options(replacing previous: ClipTransition) -> TransitionOptions {
        guard previous.kind != self else { return previous.options }
        var options = defaultOptions
        for number in numbers where previous.kind.numbers.contains(number) {
            if let value = previous.options.numbers[number] { options.set(number, to: value, on: self) }
        }
        // Each kind has at most five or so settings, too few to be worth a set.
        let mine = settings, theirs = previous.kind.settings
        func shared(_ setting: TransitionSetting) -> Bool { mine.contains(setting) && theirs.contains(setting) }
        let old = previous.options
        if shared(.direction) { options.direction = old.direction }
        if shared(.color) { options.color = old.color }
        if shared(.center) { options.center = old.center }
        if shared(.shape) { options.shape = old.shape }
        if shared(.count) { options.count = old.count }
        if shared(.order) { options.order = old.order }
        if shared(.amount) { options.amount = old.amount }
        if shared(.matte) { options.matte = old.matte }
        if shared(.zoomMotion) { options.zoomMotion = old.zoomMotion }
        if shared(.fringing) { options.fringing = old.fringing }
        if shared(.bulge) { options.bulge = old.bulge }
        if shared(.fill) {
            options.fill = old.fill
            options.secondColor = old.secondColor
            options.gradientRun = old.gradientRun
        }
        return options
    }

    /// Every name a saved kind may have: this version's, and the
    /// directional ones of before (`saved`).
    static let savedNames: [String] =
        allCases.map(\.rawValue) + ["wipeLeft", "wipeRight", "wipeUp", "wipeDown", "slideLeft", "slideRight"]

    /// Reads a saved kind, including those saved before a wipe's or
    /// slide's direction became a setting (`"wipeLeft"` is a wipe to the
    /// left). Nil for a kind this version doesn't know.
    static func saved(_ name: String) -> (kind: TransitionKind, direction: TransitionDirection?)? {
        if let kind = TransitionKind(rawValue: name) { return (kind, nil) }
        for kind in [TransitionKind.wipe, .slide] where name.hasPrefix(kind.rawValue) {
            let rest = name.dropFirst(kind.rawValue.count).lowercased()
            if let direction = TransitionDirection(rawValue: String(rest)) { return (kind, direction) }
        }
        return nil
    }
}

/// Which end of a clip a transition sits on.
enum TransitionEdge: Hashable {
    case leading, trailing
}

struct ClipTransition: Equatable {
    var kind: TransitionKind
    var duration: CMTime
    /// How it progresses over its length.
    var curve: TransitionCurve = .linear
    /// For a way in that joins the clip to the one before it: how much of
    /// `duration` plays before the cut, over the end of that clip. Ignored
    /// when the clip joins none.
    var lead: CMTime = .zero
    /// Its settings; only those its kind offers are used.
    var options = TransitionOptions()
    /// For a transition joining two clips: the shape the sound attached to
    /// them crossfades with, or nil to follow the project's
    /// (`EditingProject.jointAudioCrossfade`).
    var audioCrossfade: AudioCrossfade?

    /// What a transition is given when it is first dropped on a clip.
    static let defaultDuration = CMTime(value: 1, timescale: 1)
    /// The longest one is where a looped clip plays in it: a loop never
    /// runs out of footage, which is what limits the others.
    static let longestOnLoop = CMTime(value: 2, timescale: 1)
}

extension TimelineClip {
    func transition(at edge: TransitionEdge) -> ClipTransition? {
        switch edge {
        case .leading: transitionIn
        case .trailing: transitionOut
        }
    }

    mutating func setTransition(_ transition: ClipTransition?, at edge: TransitionEdge) {
        switch edge {
        case .leading: transitionIn = transition
        case .trailing: transitionOut = transition
        }
    }

    /// The lengths the transitions play for inside the clip. `lead` is the
    /// part of the way in played before the clip's start, when it joins
    /// the clip before. A trim can leave the stored lengths longer than the
    /// clip; then they share it in proportion, so the two never overlap.
    func effectiveTransitionDurations(lead: CMTime = .zero) -> (leading: CMTime, trailing: CMTime) {
        let total = placedDuration
        let leading = transitionIn.map { CMTimeMinimum(CMTimeMaximum(.zero, CMTimeSubtract($0.duration, lead)), total) } ?? .zero
        let trailing = transitionOut.map { CMTimeMinimum($0.duration, total) } ?? .zero
        let sum = CMTimeAdd(leading, trailing)
        guard sum > total, sum.seconds > 0 else { return (leading, trailing) }
        let share = total.seconds / sum.seconds
        return (
            CMTimeMultiplyByFloat64(leading, multiplier: share),
            CMTimeMultiplyByFloat64(trailing, multiplier: share)
        )
    }
}

// MARK: - Editing

/// Which transitions a clip takes: those of pictures on a clip that draws
/// one, those of sound (`TransitionKind.isAudio`) on a clip that only
/// makes sound, and none on the rest.
enum TransitionsTaken: Equatable {
    case none, picture, sound

    func takes(_ kind: TransitionKind) -> Bool {
        switch self {
        case .none: false
        case .picture: !kind.isAudio
        case .sound: kind.isAudio
        }
    }
}

extension EditingProject {
    func transitionsTaken(by clip: TimelineClip) -> TransitionsTaken {
        if playsVideo(clip) { return .picture }
        return playsAudio(clip) ? .sound : .none
    }

    /// Puts a transition on one end of a clip, where
    /// `landing(ofTransition:…)` says it goes; false, changing nothing,
    /// where it can't.
    @discardableResult
    mutating func setTransition(
        _ kind: TransitionKind, at edge: TransitionEdge, of clipID: UUID, in timelineID: UUID, layer layerID: UUID,
        sceneTracks: [UUID: ChangeScoreTrack]? = nil
    ) -> Bool {
        guard case .placed(let placed)? = landing(
            ofTransition: kind, at: edge, of: clipID, in: timelineID, layer: layerID, sceneTracks: sceneTracks
        ) else { return false }
        updateClip(placed.clipID, in: timelineID, layer: layerID) { $0.setTransition(placed.transition, at: placed.edge) }
        return true
    }

    /// Sets a transition's length, on the timeline's frames and no longer
    /// than the clip leaves beside the other end's transition.
    mutating func setTransitionDuration(
        _ duration: CMTime, at edge: TransitionEdge, of clipID: UUID, in timelineID: UUID, layer layerID: UUID,
        sceneTracks: [UUID: ChangeScoreTrack]? = nil
    ) {
        guard let timeline = timeline(id: timelineID),
              let layer = timeline.layer(id: layerID),
              let clip = layer.clips.first(id: clipID),
              var transition = clip.transition(at: edge)
        else {
            return
        }
        // A joining transition keeps its share before the cut.
        if edge == .leading, let previous = predecessor(joining: clip, among: layer.clips) {
            let duration = CMTimeMinimum(duration, longestJoint(previous, clip, in: timeline) ?? .positiveInfinity)
            let share = transition.duration.seconds > 0 ? transition.lead.seconds / transition.duration.seconds : 0.5
            let lead = CMTimeMultiplyByFloat64(duration, multiplier: share)
            if let fit = fittedJoint(duration: duration, lead: lead, outgoing: previous, incoming: clip, in: timeline, sceneTracks: sceneTracks) {
                transition.duration = fit.duration
                transition.lead = fit.lead
                updateClip(clipID, in: timelineID, layer: layerID) { $0.setTransition(transition, at: edge) }
                return
            }
            // It plays footage past the clips' scenes, with none to spare
            // in them: no length would keep to them.
            if joinedLead(of: clip, among: layer.clips) != nil { return }
        }
        let other = clip.transition(at: edge == .leading ? .trailing : .leading)?.duration ?? .zero
        var room = CMTimeMaximum(timeline.frameDuration, CMTimeSubtract(clip.placedDuration, other))
        if clip.loop != nil { room = CMTimeMinimum(room, ClipTransition.longestOnLoop) }
        let snapped = timeline.frameAligned(CMTimeMinimum(duration, room), .nearest)
        transition.duration = CMTimeMaximum(timeline.frameDuration, snapped)
        updateClip(clipID, in: timelineID, layer: layerID) { $0.setTransition(transition, at: edge) }
    }

    mutating func setTransitionCurve(_ curve: TransitionCurve, at edge: TransitionEdge, of clipID: UUID, in timelineID: UUID, layer layerID: UUID) {
        updateClip(clipID, in: timelineID, layer: layerID) { clip in
            guard var transition = clip.transition(at: edge) else { return }
            transition.curve = curve
            clip.setTransition(transition, at: edge)
        }
    }

    /// Changes a transition's settings, clamped to what each allows.
    mutating func setTransitionOptions(_ options: TransitionOptions, at edge: TransitionEdge, of clipID: UUID, in timelineID: UUID, layer layerID: UUID) {
        updateClip(clipID, in: timelineID, layer: layerID) { clip in
            guard var transition = clip.transition(at: edge) else { return }
            transition.options = options.clamped
            clip.setTransition(transition, at: edge)
        }
    }

    mutating func removeTransition(at edge: TransitionEdge, of clipID: UUID, in timelineID: UUID, layer layerID: UUID) {
        updateClip(clipID, in: timelineID, layer: layerID) { $0.setTransition(nil, at: edge) }
    }
}

// MARK: - Joining clips

/// A transition joining two clips at a cut, with what it can draw on.
struct TransitionJoint: Equatable {
    var layerID: UUID
    var outgoing: TimelineClip
    var incoming: TimelineClip
    var transition: ClipTransition
    /// The part played before the cut, as it actually plays.
    var lead: CMTime
    /// Footage past the outgoing clip's out point.
    var spareTail: CMTime
    /// Footage before the incoming clip's in point.
    var spareHead: CMTime

    var cut: CMTime { incoming.startOffset }
    var start: CMTime { CMTimeSubtract(cut, lead) }
    var end: CMTime { CMTimeAdd(start, transition.duration) }
}

/// A change made in a joint's footage editor.
enum JointEdit: Equatable {
    /// Moves the cut, trimming one clip as much as the other is extended
    /// (a roll edit), so the transition draws on different footage.
    case roll(CMTime)
    /// Sets the transition's length and how much of it plays before the cut.
    case place(duration: CMTime, lead: CMTime)
    /// Moves one end of the transition by a distance (later when positive),
    /// the other staying where it is.
    case resize(TransitionEdge, CMTime)
    /// Lengthens the transition by twice a distance (shortens it, when
    /// negative), half on each side, so its center stays where it is.
    case widen(CMTime)
    /// Slips the outgoing clip's footage (positive plays later footage),
    /// which changes what the transition has after the cut.
    case slipOut(CMTime)
    /// Slips the incoming clip's footage, which changes what the transition
    /// has before the cut.
    case slipIn(CMTime)
    /// Sets the shape the two clips' attached sound crossfades with, or nil
    /// to follow the project's. Its timing is the transition's and can't
    /// change on its own.
    case soundCrossfade(AudioCrossfade?)
}

extension EditingProject {
    /// Media and nested timelines with pictures or sound join; adjustments
    /// and shapes have no footage beyond their ends. A retimed one joins
    /// too: its spare footage plays on at its speed at that end
    /// (`spareFootage`), and is placed that way (F165).
    private func isJoinable(_ clip: TimelineClip) -> Bool {
        switch clip.source {
        case .media, .timeline: playsVideo(clip) || playsAudio(clip)
        case .adjustment, .graphic: false
        }
    }

    /// Whether a transition can join `a` and `b` at a cut: both with
    /// pictures, blended over their spare footage, or both of sound alone,
    /// crossfaded over their spare sound (transitions.md, "Sound"). Sound
    /// clips never joined, so a Crossfade between two faded one out to
    /// silence and cut the next in (F98). A picture and a sound don't join:
    /// they take transitions of different kinds. A disabled clip joins
    /// nothing: it plays as a gap, so the transition beside it plays at an
    /// open end in the viewer and the export alike, as the timeline now
    /// draws it too (F103). Enabled again, the joint is back.
    private func canJoin(_ a: TimelineClip, _ b: TimelineClip) -> Bool {
        a.enabled && b.enabled && isJoinable(a) && isJoinable(b) && playsVideo(a) == playsVideo(b)
    }

    /// The clip just before `clip` on its layer when they meet at a cut and
    /// a transition can join them (`canJoin`).
    /// They meet within `Timeline.abutmentTolerance`, as the timeline takes
    /// clips to meet everywhere else: edges worked out from source times in
    /// other timescales, or rounded onto frames, can be a sliver apart, and
    /// a transition dropped between two clips that look butted together then
    /// stayed on one of them instead of joining them.
    func predecessor(joining clip: TimelineClip, among clips: [TimelineClip]) -> TimelineClip? {
        guard isJoinable(clip) else { return nil }
        return clips.first { $0.id != clip.id && Self.meet($0.endOffset, clip.startOffset) && canJoin($0, clip) }
    }

    /// The clip just after `clip` that a transition at its end would join.
    func successor(joining clip: TimelineClip, among clips: [TimelineClip]) -> TimelineClip? {
        guard isJoinable(clip) else { return nil }
        return clips.first { $0.id != clip.id && Self.meet(clip.endOffset, $0.startOffset) && canJoin(clip, $0) }
    }

    /// Whether an end and a start are the same cut.
    static func meet(_ end: CMTime, _ start: CMTime) -> Bool {
        CMTimeAbsoluteValue(CMTimeSubtract(start, end)) < Timeline.abutmentTolerance
    }

    /// Footage past the outgoing clip's out point and before the incoming
    /// clip's in point: what a joining transition plays besides the clips,
    /// as lengths of timeline time. A retimed clip's plays on at its speed
    /// at that end (the speed integral holds the edge keyframe's speed past
    /// it), and a backwards clip's runs on toward its file's start after
    /// its end and toward its file's end before its start.
    /// A still is the same picture before its in point as after it, so it
    /// has as much as anyone wants on either side, as a source that runs
    /// on has.
    /// Given `footage`, only what is in each clip's part of it counts.
    func spareFootage(
        outgoing: TimelineClip, incoming: TimelineClip, within footage: (outgoing: CMTimeRange?, incoming: CMTimeRange?) = (nil, nil)
    ) -> (tail: CMTime, head: CMTime) {
        let tail = outgoing.spareFootage(sourceLength: sourceDuration(of: outgoing) ?? outgoing.trimEnd, within: footage.outgoing).tail
        let head = isStill(incoming) || sourceFold(of: incoming) != nil
            ? Self.unboundedLength
            : incoming.spareFootage(sourceLength: sourceDuration(of: incoming) ?? incoming.trimEnd, within: footage.incoming).head
        return (tail, head)
    }

    /// `spareFootage` within the clips' scenes, given the assets' scores.
    func spareFootage(
        outgoing: TimelineClip, incoming: TimelineClip, frame: CMTime, sceneTracks: [UUID: ChangeScoreTrack]?
    ) -> (tail: CMTime, head: CMTime) {
        spareFootage(outgoing: outgoing, incoming: incoming, within: (
            jointFootage(of: outgoing, frame: frame, sceneTracks: sceneTracks),
            jointFootage(of: incoming, frame: frame, sceneTracks: sceneTracks)
        ))
    }

    /// The footage a transition at a cut may play of a clip: from the
    /// start of the scene its first picture is in to the end of the scene
    /// its last is in, so the shot before or after it in the file never
    /// shows. Told by the pictures it shows, `frame` apart, rather than by
    /// its trims: a clip rounded up to whole frames ends up to half a frame
    /// past its scene, which would let in all of the next one. Nil, for
    /// all of the source, without `sceneTracks`, and for anything but a
    /// video's picture.
    func jointFootage(of clip: TimelineClip, frame: CMTime, sceneTracks: [UUID: ChangeScoreTrack]?) -> CMTimeRange? {
        guard let sceneTracks, clip.streams != .audio, case .media(let id) = clip.source, mediaClip(id: id)?.kind == .video, sourceFold(of: clip) == nil else { return nil }
        let scenes = scenes(ofAsset: id, track: sceneTracks[id])
        let opening = clip.shownSourceTime(atTimelineTime: clip.startOffset, frame: frame)
        let closing = clip.shownSourceTime(atTimelineTime: CMTimeSubtract(clip.endOffset, frame), frame: frame)
        // A retimed clip's times are rounded, so one on a cut can fall just
        // off it: each looks a millisecond into the clip.
        let sliver = CMTime(value: 1, timescale: 1000)
        let lowest = CMTimeAdd(CMTimeMinimum(opening, closing), sliver)
        let highest = CMTimeMaximum(lowest, CMTimeSubtract(CMTimeMaximum(opening, closing), sliver))
        guard let first = scenes.last(where: { $0.start <= lowest }), let last = scenes.last(where: { $0.start <= highest }) else { return nil }
        return CMTimeRange(start: first.start, end: last.end)
    }

    /// Whether the clip shows a still.
    func isStill(_ clip: TimelineClip) -> Bool {
        if case .media(let media) = resolvedInfo(for: clip.source) { media.kind == .image } else { false }
    }

    /// The length and lead a joining transition can have. Before the cut
    /// the incoming clip plays its spare head, so the lead is at most that
    /// (and leaves the outgoing clip room for its own way in); after the
    /// cut the outgoing clip plays its spare tail, so the rest is at most
    /// that (and leaves room for the incoming clip's way out, or the lead
    /// of a joint at its end). Both land on frames. Nil when there is less
    /// than a frame of spare footage.
    ///
    /// A joint at the far end of either clip counts: on a short middle
    /// clip, a joint widened over the next one's lead blended three clips
    /// at once, and the middle clip's sound faded twice (F101).
    ///
    /// Given the assets' scores, the spare footage ends at the clips' own
    /// scenes (`jointFootage`). With a looped clip on either side it is
    /// `ClipTransition.longestOnLoop` at most.
    func fittedJoint(
        duration: CMTime,
        lead: CMTime,
        outgoing: TimelineClip,
        incoming: TimelineClip,
        in timeline: Timeline,
        sceneTracks: [UUID: ChangeScoreTrack]? = nil
    ) -> (duration: CMTime, lead: CMTime)? {
        let (before, after) = jointRoom(outgoing: outgoing, incoming: incoming, in: timeline, sceneTracks: sceneTracks)
        let longest = CMTimeMinimum(CMTimeAdd(before, after), longestJoint(outgoing, incoming, in: timeline) ?? .positiveInfinity)
        let frame = timeline.frameDuration
        guard longest >= frame else { return nil }
        let fitted = CMTimeMinimum(CMTimeMaximum(timeline.frameAligned(duration, .nearest), frame), longest)
        let lowest = CMTimeMaximum(.zero, CMTimeSubtract(fitted, after))
        let highest = CMTimeMinimum(before, fitted)
        let wanted = timeline.frameAligned(lead, .nearest)
        return (fitted, CMTimeMinimum(CMTimeMaximum(wanted, lowest), highest))
    }

    /// The longest a transition joining the clips may be whatever footage
    /// they have, in whole frames; nil for no such limit.
    private func longestJoint(_ outgoing: TimelineClip, _ incoming: TimelineClip, in timeline: Timeline) -> CMTime? {
        guard outgoing.loop != nil || incoming.loop != nil else { return nil }
        return CMTimeMaximum(timeline.frameDuration, timeline.frameAligned(ClipTransition.longestOnLoop, .down))
    }

    /// The most a transition joining the clips can play before the cut and
    /// after it, in whole frames (see `fittedJoint`).
    private func jointRoom(
        outgoing: TimelineClip, incoming: TimelineClip, in timeline: Timeline, sceneTracks: [UUID: ChangeScoreTrack]?
    ) -> (before: CMTime, after: CMTime) {
        let spare = spareFootage(outgoing: outgoing, incoming: incoming, frame: timeline.frameDuration, sceneTracks: sceneTracks)
        let clips = timeline.layers.first { $0.clips.contains { $0.id == incoming.id } }?.clips ?? []
        // The outgoing clip's own way in, the part of it inside the clip.
        let outgoingWayIn = outgoing.transitionIn.map {
            CMTimeMaximum(.zero, CMTimeSubtract($0.duration, joinedLead(of: outgoing, among: clips) ?? .zero))
        } ?? .zero
        let beforeRoom = CMTimeSubtract(CMTimeSubtract(outgoing.placedDuration, outgoingWayIn), outgoing.transitionOut?.duration ?? .zero)
        let before = timeline.frameAligned(CMTimeMinimum(spare.head, CMTimeMaximum(.zero, beforeRoom)), .down)
        // The incoming clip's way out, or the lead of the joint after it.
        let nextLead = successor(joining: incoming, among: clips).flatMap { joinedLead(of: $0, among: clips) } ?? .zero
        let insideRoom = CMTimeSubtract(CMTimeSubtract(incoming.placedDuration, incoming.transitionOut?.duration ?? .zero), nextLead)
        let after = timeline.frameAligned(CMTimeMinimum(spare.tail, CMTimeMaximum(.zero, insideRoom)), .down)
        return (CMTimeMaximum(.zero, before), CMTimeMaximum(.zero, after))
    }

    /// How much of `clip`'s way in plays before its start, over the clip
    /// it joins; nil when it joins none, or there is no spare footage.
    func joinedLead(of clip: TimelineClip, among clips: [TimelineClip]) -> CMTime? {
        guard let transition = clip.transitionIn, let previous = predecessor(joining: clip, among: clips) else { return nil }
        return joinedLead(of: transition, previous: previous, spare: spareFootage(outgoing: previous, incoming: clip))
    }

    /// `joinedLead` for a way in whose clip before and spare footage are
    /// already known.
    private func joinedLead(of transition: ClipTransition, previous: TimelineClip, spare: (tail: CMTime, head: CMTime)) -> CMTime? {
        guard spare.tail > .zero || spare.head > .zero else { return nil }
        return CMTimeMaximum(.zero, CMTimeMinimum(CMTimeMinimum(transition.lead, spare.head), CMTimeMinimum(previous.placedDuration, transition.duration)))
    }

    /// The joint at the start of `incomingID`, if its way in joins it to
    /// the clip before. Given the assets' scores, its spare footage is
    /// what the clips' scenes have.
    func joint(
        at incomingID: UUID, in timelineID: UUID, layer layerID: UUID, sceneTracks: [UUID: ChangeScoreTrack]? = nil
    ) -> TransitionJoint? {
        timeline(id: timelineID).flatMap { joint(at: incomingID, in: $0, layer: layerID, sceneTracks: sceneTracks) }
    }

    private func joint(
        at incomingID: UUID, in timeline: Timeline, layer layerID: UUID, sceneTracks: [UUID: ChangeScoreTrack]?
    ) -> TransitionJoint? {
        guard let layer = timeline.layer(id: layerID),
              let incoming = layer.clips.first(id: incomingID),
              let transition = incoming.transitionIn,
              let outgoing = predecessor(joining: incoming, among: layer.clips)
        else {
            return nil
        }
        let spare = spareFootage(outgoing: outgoing, incoming: incoming)
        guard let lead = joinedLead(of: transition, previous: outgoing, spare: spare) else { return nil }
        let own = sceneTracks == nil ? spare : spareFootage(
            outgoing: outgoing, incoming: incoming, frame: timeline.frameDuration, sceneTracks: sceneTracks
        )
        return TransitionJoint(
            layerID: layerID, outgoing: outgoing, incoming: incoming, transition: transition,
            lead: lead, spareTail: own.tail, spareHead: own.head
        )
    }

    mutating func applyJointEdit(
        _ edit: JointEdit, at incomingID: UUID, in timelineID: UUID, layer layerID: UUID,
        sceneTracks: [UUID: ChangeScoreTrack]? = nil
    ) {
        guard let timeline = timeline(id: timelineID),
              let joint = joint(at: incomingID, in: timeline, layer: layerID, sceneTracks: sceneTracks)
        else {
            return
        }
        switch edit {
        case .place(let duration, let lead):
            guard let fit = fittedJoint(duration: duration, lead: lead, outgoing: joint.outgoing, incoming: joint.incoming, in: timeline, sceneTracks: sceneTracks) else { return }
            var transition = joint.transition
            transition.duration = fit.duration
            transition.lead = fit.lead
            updateClip(incomingID, in: timelineID, layer: layerID) { $0.setTransition(transition, at: .leading) }
        case .resize(let edge, let delta):
            var room = jointRoom(outgoing: joint.outgoing, incoming: joint.incoming, in: timeline, sceneTracks: sceneTracks)
            let frame = timeline.frameDuration
            var before = CMTimeMinimum(joint.lead, room.before)
            var after = CMTimeMinimum(CMTimeMaximum(.zero, CMTimeSubtract(joint.transition.duration, joint.lead)), room.after)
            if let longest = longestJoint(joint.outgoing, joint.incoming, in: timeline) {
                // What the other side leaves of it.
                if edge == .leading {
                    room.before = CMTimeMinimum(room.before, CMTimeMaximum(.zero, CMTimeSubtract(longest, after)))
                } else {
                    room.after = CMTimeMinimum(room.after, CMTimeMaximum(.zero, CMTimeSubtract(longest, before)))
                }
            }
            // To the footage there is on that side, and no less than a
            // frame in all; an end can come up to the cut but not cross it.
            switch edge {
            case .leading:
                let wanted = timeline.frameAligned(CMTimeSubtract(before, delta), .nearest)
                before = CMTimeMinimum(CMTimeMaximum(wanted, CMTimeMaximum(.zero, CMTimeSubtract(frame, after))), room.before)
            case .trailing:
                let wanted = timeline.frameAligned(CMTimeAdd(after, delta), .nearest)
                after = CMTimeMinimum(CMTimeMaximum(wanted, CMTimeMaximum(.zero, CMTimeSubtract(frame, before))), room.after)
            }
            var transition = joint.transition
            transition.duration = CMTimeAdd(before, after)
            transition.lead = before
            guard transition.duration >= frame else { return }
            updateClip(incomingID, in: timelineID, layer: layerID) { $0.setTransition(transition, at: .leading) }
        case .widen(var delta):
            if let longest = longestJoint(joint.outgoing, joint.incoming, in: timeline) {
                delta = CMTimeMinimum(delta, CMTimeMultiplyByRatio(CMTimeSubtract(longest, joint.transition.duration), multiplier: 1, divisor: 2))
            }
            let duration = CMTimeAdd(joint.transition.duration, CMTimeMultiply(delta, multiplier: 2))
            let lead = CMTimeAdd(joint.lead, delta)
            guard duration > .zero,
                  let fit = fittedJoint(duration: duration, lead: lead, outgoing: joint.outgoing, incoming: joint.incoming, in: timeline, sceneTracks: sceneTracks)
            else {
                return
            }
            var transition = joint.transition
            transition.duration = fit.duration
            transition.lead = fit.lead
            updateClip(incomingID, in: timelineID, layer: layerID) { $0.setTransition(transition, at: .leading) }
        case .roll(let delta):
            rollCut(joint, by: delta, in: timeline, sceneTracks: sceneTracks)
        case .slipOut(let delta):
            slipClip(joint.outgoing.id, in: timelineID, layer: layerID, by: delta, sceneTracks: sceneTracks)
        case .slipIn(let delta):
            slipClip(joint.incoming.id, in: timelineID, layer: layerID, by: delta, sceneTracks: sceneTracks)
        case .soundCrossfade(let shape):
            var transition = joint.transition
            transition.audioCrossfade = shape
            updateClip(incomingID, in: timelineID, layer: layerID) { $0.setTransition(transition, at: .leading) }
        }
    }

    /// A roll edit: the cut moves by `delta` (onto a frame), the outgoing
    /// clip's out point and the incoming clip's in point with it, so the
    /// two still meet and nothing else on the layer moves. Each clip keeps
    /// at least a frame and can't reveal footage the joint doesn't have. The
    /// transition is then fitted to the spare footage left.
    private mutating func rollCut(_ joint: TransitionJoint, by delta: CMTime, in timeline: Timeline, sceneTracks: [UUID: ChangeScoreTrack]?) {
        let frame = timeline.frameDuration
        let earliest = CMTimeAdd(joint.outgoing.startOffset, frame)
        let latest = CMTimeSubtract(joint.incoming.endOffset, frame)
        let lowest = CMTimeMaximum(earliest, CMTimeSubtract(joint.cut, joint.spareHead))
        let highest = CMTimeMinimum(latest, CMTimeAdd(joint.cut, joint.spareTail))
        guard highest >= lowest else { return }
        let wanted = timeline.frameAligned(CMTimeAdd(joint.cut, delta), .nearest)
        let newCut = CMTimeMinimum(CMTimeMaximum(wanted, timeline.frameAligned(lowest, .up)), timeline.frameAligned(highest, .down))
        let shift = CMTimeSubtract(newCut, joint.cut)
        guard shift != .zero else { return }

        // Each clip's edge moves to the new cut through its own time map,
        // so a retimed clip's trim moves by as much source as plays in
        // the shift at its speed (for an unretimed one, the shift itself).
        var outgoing = joint.outgoing
        outgoing.setTrailingEdge(at: newCut)
        var incoming = joint.incoming
        incoming.setLeadingEdge(at: newCut)
        if var transition = incoming.transitionIn,
           let fit = fittedJoint(duration: transition.duration, lead: transition.lead, outgoing: outgoing, incoming: incoming, in: timeline, sceneTracks: sceneTracks) {
            transition.duration = fit.duration
            transition.lead = fit.lead
            incoming.transitionIn = transition
        }
        guard let tIndex = timelines.firstIndex(id: timeline.id),
              let lIndex = timelines[tIndex].layers.firstIndex(id: joint.layerID)
        else {
            return
        }
        // Written through in place: a copy of the clips taken out and put
        // back would share the layer's storage and copy it all on write.
        if let index = timelines[tIndex].layers[lIndex].clips.firstIndex(id: outgoing.id) {
            timelines[tIndex].layers[lIndex].clips[index] = outgoing
        }
        if let index = timelines[tIndex].layers[lIndex].clips.firstIndex(id: incoming.id) {
            timelines[tIndex].layers[lIndex].clips[index] = incoming
        }
    }
}

// MARK: - Rendering

/// A clip's transitions placed in the time of the timeline it is on, for
/// rendering.
struct EdgeTransitions: Sendable {
    /// One of the clip's transitions as it plays.
    struct Placed: Sendable {
        let kind: TransitionKind
        let duration: CMTime
        let curve: TransitionCurve
        let options: TransitionOptions
    }

    let start: CMTime
    let end: CMTime
    let leading: Placed?
    let trailing: Placed?
    /// Where the way in starts: before the clip when it joins the clip
    /// before, by `lead`.
    let leadingStart: CMTime
    /// The frame of the timeline the clip is on.
    let frameSize: CGSize

    let hasWipe: Bool
    let hasLumaReveal: Bool
    let drawsTwoPictures: Bool

    // Worked out once, as these are read for every frame drawn. The ends
    // of each transition stay times, so whether a frame is in one is
    // decided exactly; the fraction passed inside it is in seconds.
    private let leadingEnd: CMTime
    private let trailingStart: CMTime
    private let leadingStartSeconds: Double
    private let endSeconds: Double
    private let leadingInverseDuration: Double
    private let trailingInverseDuration: Double
    /// Whether each transition changes the clip's own picture (`apply`);
    /// the others are drawn from two pictures, or are sound alone.
    private let leadingChangesPicture: Bool
    private let trailingChangesPicture: Bool
    let changesPicture: Bool
    private let leadingDrawsTwoPictures: Bool
    private let trailingDrawsTwoPictures: Bool
    private let frameRect: CGRect
    private let halfWidth: CGFloat
    private let halfHeight: CGFloat

    init?(clip: TimelineClip, frameSize: CGSize, lead: CMTime = .zero) {
        let durations = clip.effectiveTransitionDurations(lead: lead)
        var leading: Placed?
        var trailing: Placed?
        if let transition = clip.transitionIn, CMTimeAdd(durations.leading, lead) > .zero {
            leading = Placed(
                kind: transition.kind, duration: CMTimeAdd(durations.leading, lead),
                curve: transition.curve, options: transition.options
            )
        }
        if let transition = clip.transitionOut, durations.trailing > .zero {
            trailing = Placed(kind: transition.kind, duration: durations.trailing, curve: transition.curve, options: transition.options)
        }
        guard leading != nil || trailing != nil else { return nil }
        self.leading = leading
        self.trailing = trailing
        let end = clip.endOffset
        let leadingStart = CMTimeSubtract(clip.startOffset, lead)
        start = clip.startOffset
        self.end = end
        self.leadingStart = leadingStart
        self.frameSize = frameSize

        let leadingDraws = leading.map { $0.kind.drawsTwoPictures(with: $0.options) } ?? false
        let trailingDraws = trailing.map { $0.kind.drawsTwoPictures(with: $0.options) } ?? false
        hasWipe = leading?.kind == .wipe && !leadingDraws || trailing?.kind == .wipe && !trailingDraws
        hasLumaReveal = leading?.kind == .filmDissolve || trailing?.kind == .filmDissolve
        drawsTwoPictures = leadingDraws || trailingDraws

        leadingEnd = leading.map { CMTimeAdd(leadingStart, $0.duration) } ?? leadingStart
        trailingStart = trailing.map { CMTimeSubtract(end, $0.duration) } ?? end
        leadingStartSeconds = leadingStart.seconds
        endSeconds = end.seconds
        leadingInverseDuration = leading.map { 1 / $0.duration.seconds } ?? 0
        trailingInverseDuration = trailing.map { 1 / $0.duration.seconds } ?? 0
        leadingChangesPicture = leading.map { !leadingDraws && !$0.kind.isAudio } ?? false
        trailingChangesPicture = trailing.map { !trailingDraws && !$0.kind.isAudio } ?? false
        changesPicture = leadingChangesPicture || trailingChangesPicture
        leadingDrawsTwoPictures = leadingDraws
        trailingDrawsTwoPictures = trailingDraws
        frameRect = CGRect(origin: .zero, size: frameSize)
        halfWidth = frameSize.width / 2
        halfHeight = frameSize.height / 2
    }

    /// The fraction of the way in passed at `time`, when it is before the
    /// way in's end.
    private func leadingElapsed(at time: CMTime) -> Double? {
        guard time < leadingEnd else { return nil }
        return (time.seconds - leadingStartSeconds) * leadingInverseDuration
    }

    /// The fraction of the way out passed at `time`, when it is after the
    /// way out's start.
    private func trailingElapsed(at time: CMTime) -> Double? {
        guard time > trailingStart else { return nil }
        return 1 - (endSeconds - time.seconds) * trailingInverseDuration
    }

    /// What the transitions do to the clip at `time`, in its timeline's
    /// frame: how opaque it is, how it is moved, and the part of the frame
    /// it may show (nil when it isn't wiped).
    struct Effect: Equatable, Sendable {
        var opacity: Double = 1
        var transform: CGAffineTransform = .identity
        var visibleRect: CGRect?
        var lumaReveal: LumaReveal?
    }

    /// The transition drawn from two whole pictures playing at `time`, if
    /// any. Its progress runs from the picture before to the picture after:
    /// on a way in from what's under the clip to the clip over it, on a way
    /// out the other way round.
    func transitionFrame(at time: CMTime) -> TransitionFrame? {
        guard drawsTwoPictures else { return nil }
        // Each edge is bound only once a frame is known to be in it: a
        // `Placed` holds its curve's points, and binding one retains them.
        if leadingDrawsTwoPictures, let elapsed = leadingElapsed(at: time), let leading {
            return TransitionFrame(
                kind: leading.kind, options: leading.options,
                progress: leading.curve.value(at: max(elapsed, 0)), entering: true, seconds: max(elapsed, 0) * leading.duration.seconds
            )
        }
        if trailingDrawsTwoPictures, let elapsed = trailingElapsed(at: time), let trailing {
            return TransitionFrame(
                kind: trailing.kind, options: trailing.options,
                progress: trailing.curve.value(at: min(elapsed, 1)), entering: false, seconds: max(elapsed, 0) * trailing.duration.seconds
            )
        }
        return nil
    }

    /// Whether there is a `transitionFrame` at `time`, without working out
    /// how far it has got.
    func playsTwoPictures(at time: CMTime) -> Bool {
        (leadingDrawsTwoPictures && time < leadingEnd) || (trailingDrawsTwoPictures && time > trailingStart)
    }

    /// Whether a transition that changes the clip's own picture (`effect`)
    /// plays at `time`.
    func playsOnPicture(at time: CMTime) -> Bool {
        (leadingChangesPicture && time < leadingEnd) || (trailingChangesPicture && time > trailingStart)
    }

    /// Each transition's curve maps the fraction of its length that has
    /// passed to how far it has got; a way in shows more of the clip as it
    /// goes, a way out less. Transitions that leave the clip's own picture
    /// alone are skipped, so a frame works out each curve once, here or in
    /// `transitionFrame`.
    func effect(at time: CMTime) -> Effect {
        var effect = Effect()
        // Wipes and film dissolves change the picture, so neither needs
        // anything below when there are none.
        guard changesPicture else { return effect }
        if leadingChangesPicture, let elapsed = leadingElapsed(at: time), let leading {
            apply(leading, visibility: leading.curve.value(at: elapsed), edge: .leading, to: &effect)
        }
        if trailingChangesPicture, let elapsed = trailingElapsed(at: time), let trailing {
            apply(trailing, visibility: 1 - trailing.curve.value(at: elapsed), edge: .trailing, to: &effect)
        }
        if hasWipe, effect.visibleRect == nil {
            effect.visibleRect = frameRect
        }
        return effect
    }

    /// The times the transitions are changing, in the clip's timeline.
    var animatedRanges: [CMTimeRange] {
        var ranges: [CMTimeRange] = []
        if let leading { ranges.append(CMTimeRange(start: leadingStart, duration: leading.duration)) }
        if let trailing { ranges.append(CMTimeRange(start: CMTimeSubtract(end, trailing.duration), end: end)) }
        return ranges
    }

    /// `visibility` runs from 0 (the clip is not shown) to 1 (fully shown).
    /// A transition at the leading edge plays it upward, one at the trailing
    /// edge downward, so the motion keeps its direction: a slide to the right
    /// comes in from the left and leaves to the right.
    private func apply(_ transition: Placed, visibility: Double, edge: TransitionEdge, to effect: inout Effect) {
        let v = visibility.clamped(between: 0, and: 1)
        let width = frameSize.width, height = frameSize.height
        let entering = edge == .leading
        let direction = transition.options.direction
        func value(_ number: TransitionNumber) -> Double { transition.options.value(number, on: transition.kind) }
        /// Faded to `v` by as much as Fade says.
        func fade() {
            let amount = value(.fade)
            effect.opacity *= amount == 1 ? v : 1 - amount * (1 - v)
        }
        switch transition.kind {
        case .crossfade, .equalPowerCrossfade, .linearCrossfade:
            // A transition of sound leaves the picture as it is.
            break
        case .crossDissolve:
            effect.opacity *= v
        case .filmDissolve:
            // What comes next shows through brightest first: the clip itself
            // on the way in, whatever is under it on the way out.
            effect.lumaReveal = LumaReveal(
                progress: entering ? v : 1 - v, keysIncoming: entering,
                softness: LumaReveal.softness(value(.softness)), darkestFirst: value(.reversed) > 0.5
            )
        case .wipe:
            // The wipe's edge moves in its direction both ways: it uncovers
            // the clip as it comes in and covers it as it leaves.
            let forward = direction == .right || direction == .down
            let shownFromStart = entering == forward
            var rect = frameRect
            if direction.isHorizontal {
                rect.size.width = width * v
                if !shownFromStart { rect.origin.x = width * (1 - v) }
            } else {
                rect.size.height = height * v
                if !shownFromStart { rect.origin.y = height * (1 - v) }
            }
            effect.visibleRect = effect.visibleRect.map { $0.intersection(rect) } ?? rect
        case .slide:
            let step = direction.step
            let away = 1 - v - Self.past(value(.overshoot), at: v)
            let dx = width * away * step.dx, dy = height * away * step.dy
            effect.transform = effect.transform.concatenating(
                CGAffineTransform(translationX: entering ? -dx : dx, y: entering ? -dy : dy)
            )
            fade()
        case .dipToColor, .additiveDissolve, .channelDissolve, .blurDissolve,
             .iris, .clockWipe, .blinds, .grid, .matteWipe, .push, .split, .crossZoom,
             .flip, .cube, .pageCurl, .pixelate, .ripple, .glitch, .morph,
             .lightLeak, .halftone, .whipPan, .slices, .doors, .speedLines:
            // Drawn from the two pictures by `TransitionRenderer`; the clip
            // itself is placed as usual.
            break
        case .zoom, .spin:
            // Scaled and turned about its center, which stays put: a zoom
            // grows from there. Turned, then scaled, clockwise both ways.
            let place = Self.growing(transition.kind, transition.options, visibility: v, entering: entering)
            let x = Double(transition.options.center.x) * width, y = Double(transition.options.center.y) * height
            if place.angle == 0 {
                effect.transform = effect.transform.concatenating(
                    CGAffineTransform(a: place.scale, b: 0, c: 0, d: place.scale, tx: x * (1 - place.scale), ty: y * (1 - place.scale))
                )
            } else {
                let cosine = place.scale * cos(place.angle), sine = place.scale * sin(place.angle)
                effect.transform = effect.transform.concatenating(
                    CGAffineTransform(a: cosine, b: sine, c: -sine, d: cosine, tx: x - (cosine * x - sine * y), ty: y - (sine * x + cosine * y))
                )
            }
            fade()
        }
    }

    /// How large a zoom's or a spin's clip is with `v` of it shown, and how
    /// far it is turned, clockwise.
    static func growing(_ kind: TransitionKind, _ options: TransitionOptions, visibility v: Double, entering: Bool) -> (scale: Double, angle: Double) {
        let start = options.value(.startSize, on: kind)
        let scale = max(start + (1 - start) * v + past(options.value(.overshoot, on: kind), at: v), 0.001)
        return (scale, (entering ? -1 : 1) * 2 * Double.pi * (1 - v) * options.value(.turns, on: kind))
    }

    /// How far past its place something is with `v` of the way gone, of all
    /// the way: most near the end, and nothing at both ends.
    static func past(_ overshoot: Double, at v: Double) -> Double {
        overshoot == 0 ? 0 : overshoot * 0.6 * sin(.pi * v) * v
    }
}

/// A film dissolve at one moment: the following picture shows wherever it
/// is brighter than a threshold that falls from white to black as
/// `progress` goes from 0 to 1, with a soft edge.
struct LumaReveal: Equatable, Sendable {
    var progress: Double
    /// True when the clip itself is the following picture (its way in);
    /// false when what is under it is (its way out).
    var keysIncoming: Bool

    /// Width of the soft edge, in brightness.
    var softness = Self.plain
    /// Whether the darkest parts show first, rather than the brightest.
    var darkestFirst = false

    /// The soft edge a film dissolve has unless told otherwise, and at most.
    static let plain = 0.1, softest = 0.5

    /// The soft edge for a Soft edge setting of `amount`.
    static func softness(_ amount: Double) -> Double { amount == 0 ? plain : plain + (softest - plain) * amount }

    /// The mask is `clamp(gain * luma + bias)`: nothing at progress 0 and
    /// everything at 1, even for pure white and pure black.
    var gainAndBias: (gain: Double, bias: Double) {
        let s = softness
        let threshold = (1 + s) - progress.clamped(between: 0, and: 1) * (1 + 2 * s)
        let gain = 1 / (2 * s), bias = (s - threshold) / (2 * s)
        // Of 1 - luma instead.
        return darkestFirst ? (-gain, gain + bias) : (gain, bias)
    }
}

/// A transition drawn from two whole pictures, at one moment.
struct TransitionFrame: Equatable, Sendable {
    let kind: TransitionKind
    let options: TransitionOptions
    /// How far it has got: at 0 only the picture before shows, at 1 only
    /// the picture after.
    let progress: Double

    func value(_ number: TransitionNumber) -> Double { options.value(number, on: kind) }

    /// True on a way in, where the picture after is the clip over what's
    /// under it; false on a way out, where it is what's under the clip.
    let entering: Bool
    /// How long it has played, which footage filling its lines goes by: it
    /// runs at its own speed, whatever the curve.
    var seconds = 0.0

    /// Everything that decides how it draws, for the render cache's key.
    /// It names cached renders on disk, so its text must not change.
    var key: String {
        let played = options.fillFootage(on: kind) == nil ? "" : " \(Self.fiveDecimals(seconds))"
        return "\(kind.rawValue) \(Self.fiveDecimals(progress)) \(entering) \(Self.optionsKey(options))\(played)"
    }

    /// The part of `key` that a transition's settings decide. Making it
    /// takes several `String(format:)` calls and every frame of a
    /// transition shares it, so those of the settings seen lately are
    /// kept; a frame itself carries no string.
    static func optionsKey(_ options: TransitionOptions) -> String {
        let identity = OptionsIdentity(options: options)
        if let known = optionsKeys.withLock({ $0[identity] }) { return known }
        let key = formattedOptionsKey(options)
        optionsKeys.withLock { keys in
            // A project uses few; this only stops them piling up.
            if keys.count >= optionsKeyLimit { keys.removeAll(keepingCapacity: true) }
            keys[identity] = key
        }
        return key
    }

    private static let optionsKeyLimit = 256
    private static let optionsKeys = OSAllocatedUnfairLock(initialState: [OptionsIdentity: String]())

    /// Settings told apart as their text tells them apart: each number by
    /// its bits. `TransitionOptions`' own == can't be used, since it takes
    /// 0 and -0 to be equal, which print differently, and NaN to equal
    /// nothing, not even itself.
    private struct OptionsIdentity: Hashable, Sendable {
        let options: TransitionOptions

        private var bits: (UInt64, UInt64, UInt64, UInt64, UInt64, UInt64) {
            let o = options
            return (
                o.color.red.bitPattern, o.color.green.bitPattern, o.color.blue.bitPattern,
                Double(o.center.x).bitPattern, Double(o.center.y).bitPattern, o.amount.bitPattern
            )
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            let a = lhs.options, b = rhs.options
            return lhs.bits == rhs.bits && a.direction == b.direction && a.shape == b.shape
                && a.count == b.count && a.order == b.order && a.matte == b.matte
                && a.zoomMotion == b.zoomMotion && a.fringing.bitPattern == b.fringing.bitPattern
                && a.bulge.bitPattern == b.bulge.bitPattern && a.numbers == b.numbers
                && a.fill == b.fill && a.secondColor == b.secondColor && a.gradientRun == b.gradientRun
        }

        func hash(into hasher: inout Hasher) {
            let (red, green, blue, x, y, amount) = bits
            hasher.combine(red)
            hasher.combine(green)
            hasher.combine(blue)
            hasher.combine(x)
            hasher.combine(y)
            hasher.combine(amount)
            hasher.combine(options.direction)
            hasher.combine(options.shape)
            hasher.combine(options.count)
            hasher.combine(options.order)
            hasher.combine(options.matte)
            hasher.combine(options.zoomMotion)
            hasher.combine(options.fringing.bitPattern)
            hasher.combine(options.bulge.bitPattern)
            hasher.combine(options.numbers)
            hasher.combine(options.fill)
        }
    }

    private static func formattedOptionsKey(_ o: TransitionOptions) -> String {
        let center = String(format: "%.4f,%.4f", Double(o.center.x), Double(o.center.y))
        let color = String(format: "%.4f,%.4f,%.4f", o.color.red, o.color.green, o.color.blue)
        let matte: String
        switch o.matte {
        case .noise: matte = "noise"
        case .clip(let id): matte = id.uuidString
        }
        // Named only when set, so renders cached before a cross zoom had
        // these keep their names. The 2 tells them from renders of how it
        // was first drawn, when its bulge swelled the shrunk picture too.
        let zoom = o.zoomMotion == .inAndOut && o.fringing == 0 && o.bulge == 0
            ? "" : " \(o.zoomMotion.rawValue) \(String(format: "%.4f,%.4f", o.fringing, o.bulge)) 2"
        let fill = switch o.fill {
        case .color: ""
        case .gradient: " gradient \(o.gradientRun.rawValue) " + String(format: "%.4f,%.4f,%.4f", o.secondColor.red, o.secondColor.green, o.secondColor.blue)
        case .otherPicture, .footage: " \(o.fill.rawValue)"
        }
        // Likewise only those set, in an order of their own.
        let numbers = o.numbers.map { " \($0.key.rawValue)=\(String(format: "%.4f", $0.value))" }.sorted().joined()
        return "\(o.direction.rawValue) \(color) \(center) \(o.shape.rawValue) \(o.count) \(o.order.rawValue) \(String(format: "%.4f", o.amount)) \(matte)\(zoom)\(numbers)\(fill)"
    }

    /// `String(format: "%.5f", value)`, mostly without the formatter.
    static func fiveDecimals(_ value: Double) -> String {
        fiveDecimalsWithoutFormatter(value) ?? String(format: "%.5f", value)
    }

    /// `fiveDecimals` worked out with integers, or nil where that can't be
    /// sure of matching the formatter.
    ///
    /// "%.5f" rounds the exact value of `value` × 10⁵ to a whole number,
    /// halves to even. Here that product is first rounded to a double,
    /// which moves it by at most half an ulp: under 2⁻⁵³ × 10⁹ ≈ 1.2e-7
    /// while it is below 10⁹. Taking off its whole part and then 0.5 is
    /// exact (both subtractions are of numbers within a factor of two of
    /// each other, or the result is over 0.25 from a half anyway), so the
    /// distance to a half is known to within that error. A product more
    /// than 1e-6 from a half, over eight times the error, rounds the way
    /// the exact one does. Those closer, exact halves among them, and
    /// products of 10⁹ or more or not finite, are left to the formatter:
    /// about two values in a million in 0...1.
    static func fiveDecimalsWithoutFormatter(_ value: Double) -> String? {
        let scaled = abs(value) * 100_000
        guard scaled < 1e9, abs(scaled - scaled.rounded(.down) - 0.5) > 1e-6 else { return nil }
        let n = Int(scaled.rounded())
        let fraction = String(n % 100_000)
        let padding = String(repeating: "0", count: 5 - fraction.count)
        // Like the formatter, a negative value that rounds to zero keeps its
        // sign, as does negative zero.
        return "\(value.sign == .minus ? "-" : "")\(n / 100_000).\(padding)\(fraction)"
    }
}
