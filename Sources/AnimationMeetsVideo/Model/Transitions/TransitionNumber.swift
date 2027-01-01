import Foundation

/// A setting of a transition that is one number, or a switch (0 or 1).
/// What each is called, its range and its unit are here, and which a kind
/// offers in `TransitionKind.numbers`; the inspector, the project file, the
/// render key and the clamping all go by these, so a new one is a case here
/// and what draws it.
///
/// Only those set to something else than the kind's default
/// (`TransitionKind.standard`) are kept and saved, so a default must not
/// change: it is what saved transitions mean by leaving it out. Its raw
/// value is its name in the project file.
enum TransitionNumber: String, CaseIterable, Identifiable, Sendable {
    // Moves
    case startSize, fade, turns, overshoot, blur, beforeZoom, settle, alternate
    // Edges
    case softness, tilt, border, reversed, stagger, startAngle, hands, cellFade, grain
    // Dissolves
    case hold, spread, glow
    // In space
    case depth, pullBack, curl
    // Stylized
    case waveWidth, lines, gradientAngle, footageStart
    case noise, edges, tears, tearHeight, tearDistance, blocks, wobble, colorSplit, splitAngle, scanLines, roll, colorCrush, flash, rate
    case seed

    var id: Self { self }

    enum Unit: Sendable {
        case percent, degrees, whole, turns, toggle, seconds
    }

    var unit: Unit {
        switch self {
        case .turns: .turns
        case .tilt, .startAngle, .splitAngle, .gradientAngle: .degrees
        case .footageStart: .seconds
        case .hands, .lines, .tears, .blocks, .rate, .seed: .whole
        case .alternate, .reversed: .toggle
        default: .percent
        }
    }

    var range: ClosedRange<Double> {
        switch self {
        case .startSize: 0...3
        case .turns: -4...4
        case .tilt: -60...60
        case .startAngle, .gradientAngle: -180...180
        case .footageStart: 0...86_400
        case .splitAngle: 0...360
        case .hands: 1...8
        case .cellFade: 0.05...1
        case .hold: 0...0.9
        case .lines: 8...200
        case .tears: 0...40
        case .blocks: 0...60
        case .rate: 1...60
        case .seed: 0...9999
        default: 0...1
        }
    }

    var name: String {
        switch self {
        case .startSize: "Start size"
        case .fade: "Fade"
        case .turns: "Turns"
        case .overshoot: "Overshoot"
        case .blur: "Blur"
        case .beforeZoom: "Before zooms"
        case .settle: "Next settles"
        case .alternate: "Alternate ways"
        case .softness: "Soft edge"
        case .tilt: "Tilt"
        case .border: "Edge line"
        case .reversed: "Reverse"
        case .stagger: "Stagger"
        case .startAngle: "Start angle"
        case .hands: "Hands"
        case .cellFade: "Cell fade"
        case .grain: "Grain size"
        case .hold: "Hold"
        case .spread: "Spread"
        case .glow: "Glow"
        case .depth: "Perspective"
        case .pullBack: "Pull back"
        case .curl: "Curl size"
        case .waveWidth: "Wave width"
        case .lines: "Lines"
        case .gradientAngle: "Gradient angle"
        case .footageStart: "Starts at"
        case .noise: "Noise"
        case .edges: "Edge distortion"
        case .tears: "Tears"
        case .tearHeight: "Tear height"
        case .tearDistance: "Tear distance"
        case .blocks: "Blocks"
        case .wobble: "Wobble"
        case .colorSplit: "Color split"
        case .splitAngle: "Split angle"
        case .scanLines: "Scan lines"
        case .roll: "Vertical roll"
        case .colorCrush: "Color crush"
        case .flash: "Flashes"
        case .rate: "Changes"
        case .seed: "Seed"
        }
    }

    var help: String {
        switch self {
        case .startSize: "How big it is where it comes in, or gets to as it leaves: 0% grows from a point, over 100% settles from larger"
        case .fade: "How far it fades: 0% keeps it solid all the way"
        case .turns: "How many times it turns on the way; under 0 the other way round"
        case .overshoot: "How far it goes past its place before it settles"
        case .blur: "How much the movement blurs, most in the middle"
        case .beforeZoom: "How much the other picture grows meanwhile, about the same point"
        case .settle: "How much larger the next picture starts, settling as it is uncovered"
        case .alternate: "Every other slice goes the opposite way"
        case .softness: "How soft the edge between the pictures is"
        case .tilt: "How far its edge leans"
        case .border: "How wide a line of the color runs along the edge"
        case .reversed: "The other way round"
        case .stagger: "How much later each one starts than the one before"
        case .startAngle: "Where the hand starts, clockwise from twelve o'clock"
        case .hands: "How many hands sweep at once"
        case .cellFade: "How long each cell takes, of the whole transition"
        case .grain: "How large the noise's specks are"
        case .hold: "How long it stays at its middle"
        case .spread: "How far apart the colors cross over"
        case .glow: "How much the middle brightens"
        case .depth: "How strong the perspective is"
        case .pullBack: "How far it moves away as it turns"
        case .curl: "How wide the page rolls up"
        case .waveWidth: "How wide the rings are"
        case .lines: "How many lines there are"
        case .gradientAngle: "Which way the gradient runs, clockwise from left to right"
        case .footageStart: "How far into the video it plays from, in seconds"
        case .noise: "How much static covers the picture"
        case .edges: "How far the picture's own outlines are torn out of place"
        case .tears: "How many bands are torn sideways at once"
        case .tearHeight: "How tall the torn bands are"
        case .tearDistance: "How far the bands are torn"
        case .blocks: "How many blocks show the wrong part of a picture, as in a damaged video"
        case .wobble: "How far rows of the picture swing from side to side"
        case .colorSplit: "How far red and blue part"
        case .splitAngle: "Which way red and blue part"
        case .scanLines: "How dark the lines of an old screen are"
        case .roll: "How far the picture jumps up or down, coming round again"
        case .colorCrush: "How few shades are left of each color"
        case .flash: "How often and how strongly it flashes or turns negative"
        case .rate: "How many times the breaks change over the transition"
        case .seed: "Another number gives another pattern; the same number always gives the same one"
        }
    }

    /// `value` as this can hold it: in range, whole where it counts, and
    /// never -0, which would be told apart from 0 in a render's key.
    func clamped(_ value: Double) -> Double? {
        guard value.isFinite else { return nil }
        let held = value.clamped(between: range.lowerBound, and: range.upperBound)
        return (unit == .whole || unit == .toggle ? held.rounded() : held) + 0
    }

    /// `value` as the inspector shows it.
    func text(_ value: Double) -> String {
        switch unit {
        case .percent: "\(Int((value * 100).rounded()))%"
        case .degrees: "\(Int(value.rounded()))°"
        case .whole: "\(Int(value.rounded()))"
        case .turns: value.formatted(.number.precision(.fractionLength(0...2)))
        case .toggle: value > 0.5 ? "On" : "Off"
        case .seconds: value.formatted(.number.precision(.fractionLength(0...2))) + " s"
        }
    }
}

extension TransitionKind {
    /// The numbers that can be set on it, in the inspector's order.
    var numbers: [TransitionNumber] {
        switch self {
        case .crossDissolve, .morph: []
        case .filmDissolve: [.softness, .reversed]
        case .dipToColor: [.hold]
        case .additiveDissolve, .blurDissolve: [.glow]
        case .channelDissolve: [.spread, .reversed]
        case .lightLeak: [.softness, .seed]
        case .wipe: [.tilt, .softness, .border]
        case .iris: [.softness, .turns, .reversed]
        case .clockWipe: [.startAngle, .hands, .softness, .reversed]
        case .blinds: [.stagger, .softness]
        case .grid: [.cellFade, .seed]
        case .matteWipe: [.softness, .grain, .seed, .reversed]
        case .halftone: [.stagger]
        case .slide: [.overshoot, .fade]
        case .push: [.blur]
        case .split: [.settle]
        case .zoom: [.startSize, .fade, .turns, .overshoot, .blur, .beforeZoom]
        case .crossZoom: []
        case .spin: [.turns, .startSize, .fade, .overshoot]
        case .whipPan: [.blur]
        case .slices: [.stagger, .alternate]
        case .flip, .cube: [.depth, .pullBack]
        case .pageCurl: [.curl, .tilt]
        case .doors: [.depth, .reversed]
        case .pixelate: [.hold]
        case .ripple: [.waveWidth]
        case .speedLines: [.lines, .blur, .gradientAngle, .footageStart, .seed]
        case .glitch: [
            .colorSplit, .splitAngle, .tears, .tearHeight, .tearDistance, .blocks, .edges, .wobble, .roll, .noise, .scanLines, .colorCrush, .flash,
            .rate, .seed,
        ]
        case .crossfade, .equalPowerCrossfade, .linearCrossfade: []
        }
    }

    /// What `number` is on this kind until it is set: what it drew as
    /// before it had it.
    func standard(_ number: TransitionNumber) -> Double {
        switch number {
        case .fade: self == .slide ? 0 : 1
        case .turns: self == .spin ? 1 : 0
        case .blur: self == .whipPan ? 0.6 : 0
        case .stagger: self == .blinds ? 0 : 0.5
        case .alternate, .hands: 1
        case .cellFade: 0.3
        case .grain, .spread, .depth, .curl, .waveWidth, .tearHeight, .tearDistance, .colorSplit: 0.5
        case .lines: 60
        case .tears: 6
        case .rate: 24
        case .startSize, .overshoot, .beforeZoom, .settle, .softness, .tilt, .border, .reversed, .startAngle, .hold, .glow, .pullBack,
             .noise, .edges, .blocks, .wobble, .splitAngle, .scanLines, .roll, .colorCrush, .flash, .seed, .gradientAngle, .footageStart: 0
        }
    }
}

extension TransitionOptions {
    /// `number` as it is on a transition of `kind`.
    func value(_ number: TransitionNumber, on kind: TransitionKind) -> Double {
        // Most have none set, and this is read for every frame.
        if numbers.isEmpty { return kind.standard(number) }
        return numbers[number] ?? kind.standard(number)
    }

    /// Sets `number`; at the kind's default it is left out.
    mutating func set(_ number: TransitionNumber, to value: Double, on kind: TransitionKind) {
        let held = number.clamped(value)
        numbers[number] = held == kind.standard(number) ? nil : held
    }
}
