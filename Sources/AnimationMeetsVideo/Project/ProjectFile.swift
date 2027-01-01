import CoreMedia
import Foundation

/// On-disk shape of `project.json`. Everything is referenced by stable ID,
/// times are exact rationals, and the encoder is deterministic, so saving an
/// unchanged project produces byte-identical output.
struct ProjectFile: Codable {
    static let currentVersion = 2

    /// Exact rational time written as `"value/timescale s"` with no space,
    /// for example `"1001/24000s"`. A whole number of seconds may be written
    /// as `"5s"`.
    struct TimeEntry: Codable {
        var time: CMTime

        init(_ time: CMTime) {
            self.time = time
        }

        init(from decoder: Decoder) throws {
            let text = try decoder.singleValueContainer().decode(String.self)
            guard text.hasSuffix("s") else {
                throw ProjectStoreError.invalidTime(text)
            }
            let body = text.dropLast()
            let parts = body.split(separator: "/", omittingEmptySubsequences: false)
            switch parts.count {
            case 1:
                guard let value = Int64(parts[0]) else { throw ProjectStoreError.invalidTime(text) }
                time = CMTime(value: value, timescale: 1)
            case 2:
                guard let value = Int64(parts[0]), let timescale = Int32(parts[1]), timescale > 0 else {
                    throw ProjectStoreError.invalidTime(text)
                }
                time = CMTime(value: value, timescale: timescale)
            default:
                throw ProjectStoreError.invalidTime(text)
            }
            // Beyond any project (about 31 years), and short of where frame
            // and timecode arithmetic overflows: a hand-edited trim of
            // 2×10^17 s trapped aligning it to frames on opening.
            guard abs(time.seconds) <= Self.farthestSeconds else { throw ProjectStoreError.invalidTime(text) }
        }

        static let farthestSeconds = 1e9

        /// Throws for an invalid, indefinite or infinite time rather than
        /// writing a rational that wouldn't read back, or would read back as
        /// a real moment.
        func encode(to encoder: Encoder) throws {
            guard time.isNumeric else {
                throw EncodingError.invalidValue(time, EncodingError.Context(
                    codingPath: encoder.codingPath,
                    debugDescription: "A project time must be numeric, not \(time)."
                ))
            }
            var container = encoder.singleValueContainer()
            try container.encode("\(time.value)/\(time.timescale)s")
        }
    }

    struct SourceEntry: Codable {
        enum Kind: String, Codable { case media, timeline, adjustment, graphic }
        var kind: Kind
        /// The asset or timeline; absent for an adjustment or shape clip.
        var id: UUID?
    }

    struct ClipEntry: Codable {
        var id: UUID
        var source: SourceEntry
        var startOffset: TimeEntry
        var trimStart: TimeEntry
        var trimEnd: TimeEntry
        var autoMatteEnabled: Bool
        /// `"video"` or `"audio"` once a video's sound is detached; absent
        /// while the clip plays everything its file has.
        var streams: String?
        var transitionIn: TransitionEntry?
        var transitionOut: TransitionEntry?
        /// Offset from the center of the picture; absent while (0, 0) and
        /// not animated.
        var anchorPoint: PropertyEntry<[Double]>?
        /// Absent while the stack is empty.
        var effects: [EffectEntry]?
        /// The sound's effects; absent while there are none.
        var audioEffects: [EffectEntry]?
        /// Decibels; absent while at 0 and not animated.
        var volume: PropertyEntry<Double>?
        /// −100 (left) to 100 (right); absent while centered and not
        /// animated.
        var pan: PropertyEntry<Double>?
        /// Nested timelines only; absent unless set.
        var passThrough: Bool?
        /// A PDF's page, from 1; absent for the first.
        var page: Int?
        /// `hold` or `stop`, for an animated picture; absent to loop.
        var afterItsEnd: String?
        /// The part of its source a looped clip repeats; absent otherwise.
        var loop: LoopEntry?
        /// Absent while the clip plays at its source's own speed with nothing
        /// else done to time.
        var time: ClipTimeEntry?
        /// Absent while there is no motion blur and no trails.
        var shutter: ShutterEntry?
        /// The lowest layer an adjustment clip reaches; absent for every
        /// layer below it.
        var reach: UUID?
        /// `false` for a clip turned off; absent while it plays.
        var enabled: Bool?
        /// `true` for a clip whose sound is muted; absent while it sounds.
        var soundMuted: Bool?
        /// The song the clip follows; absent while it follows none.
        var music: MusicEntry?
        /// `false` for a clip set not to follow the music; absent while it
        /// does.
        var followsMusic: Bool? = nil
        /// `"#RRGGBB"`, the color the person gave it; absent for its tone.
        var color: String? = nil
        /// In its source time; absent while it has none.
        var markers: [MarkerEntry]? = nil
        /// The clip a piece of shapes was cut from; absent for others.
        var splitFrom: UUID? = nil
        /// What older versions wrote in its place, for copies as well as for
        /// pieces. Only read, to tell the pieces (`linkingPieces`).
        var copyOf: UUID? = nil
    }

    /// A marker (`TimelineMarker`), in the time of what it is on.
    struct MarkerEntry: Codable {
        var id: UUID
        var time: TimeEntry
        /// Absent for one without a name.
        var name: String?

        /// Nil for no markers, which are left out of the file.
        static func entries(_ markers: [TimelineMarker]) -> [MarkerEntry]? {
            markers.isEmpty ? nil : markers.map { MarkerEntry(id: $0.id, time: TimeEntry($0.time), name: $0.name.isEmpty ? nil : $0.name) }
        }

        /// In order; ones without a time, as only a hand edit leaves, go.
        static func markers(_ entries: [MarkerEntry]?) -> [TimelineMarker] {
            (entries ?? []).filter { $0.time.time.isNumeric }
                .map { TimelineMarker(id: $0.id, time: $0.time.time, name: $0.name ?? "") }
                .sorted { $0.time < $1.time }
        }

        static let shape = JSONShape.array(.object(ShapeKit.object([
            .required("id", .uuid), .required("time", .time), .optional("name", .string),
        ])))
    }

    /// The part of its source a looped clip repeats (see `ClipLoop`).
    struct LoopEntry: Codable {
        var start: TimeEntry
        var length: TimeEntry

        init(_ loop: ClipLoop) {
            start = TimeEntry(loop.start)
            length = TimeEntry(loop.length)
        }

        /// Nil for a length nothing can repeat.
        var loop: ClipLoop? {
            guard start.time.isNumeric, length.time.isNumeric, length.time > .zero else { return nil }
            return ClipLoop(start: start.time, length: length.time)
        }
    }

    /// Where a clip is tied to a song (see `MusicAttachment`).
    struct MusicEntry: Codable {
        /// The song's clip.
        var song: UUID
        var asset: UUID
        /// The moment of the song, in its source time.
        var time: TimeEntry
        /// The frame of the clip the person chose; absent for its first.
        var frame: TimeEntry?

        init(_ attachment: MusicAttachment) {
            song = attachment.songClipID
            asset = attachment.assetID
            time = TimeEntry(attachment.songTime)
            frame = attachment.frame.map(TimeEntry.init)
        }

        var attachment: MusicAttachment {
            MusicAttachment(songClipID: song, assetID: asset, songTime: time.time, frame: frame?.time)
        }
    }

    /// Echo or trails: `count` copies, `delay` apart, each `decay` as strong
    /// as the one in front.
    struct EchoEntry: Codable {
        var count: Int
        var delay: TimeEntry
        var decay: Double

        init(count: Int, delay: CMTime, decay: Double) {
            self.count = count
            self.delay = TimeEntry(delay)
            self.decay = decay
        }
    }

    struct MotionBlurEntry: Codable {
        var angle: Double
        var samples: Int
    }

    /// What a clip does to time, written only for what isn't at its default.
    struct ClipTimeEntry: Codable {
        var speed: PropertyEntry<Double>?
        /// `"blend"` or `"opticalFlow"`.
        var frameBlending: String?
        var echo: EchoEntry?
        /// `"changePitch"` or `"mute"`.
        var sound: String?
        /// The motion designer's points; absent while it has written none.
        var design: MotionDesignEntry?

        init?(_ time: ClipTime) {
            guard !time.isDefault else { return nil }
            speed = time.speed == AnimatedValue(100.0) ? nil : PropertyEntry(time.speed) { $0 }
            frameBlending = time.frameBlending == .off ? nil : time.frameBlending.rawValue
            echo = time.echo.map { EchoEntry(count: $0.count, delay: $0.delay, decay: $0.decay) }
            sound = time.sound == .keepPitch ? nil : time.sound.rawValue
            design = time.design.map(MotionDesignEntry.init)
        }

        var time: ClipTime {
            var time = ClipTime()
            if let speed {
                time.speed = speed.property(default: 100.0) { ClipTime.clampedSpeed($0) }
            }
            time.frameBlending = frameBlending.flatMap(FrameBlending.init(rawValue:)) ?? .off
            time.echo = echo.map { Echo(count: $0.count, delay: $0.delay.time, decay: $0.decay).clamped }
            time.sound = sound.flatMap(SoundMode.init(rawValue:)) ?? .keepPitch
            time.design = design?.design
            return time
        }
    }

    /// The motion designer's points on a clip (`MotionDesign`), with the
    /// speed they were written as.
    struct MotionDesignEntry: Codable {
        struct Point: Codable {
            var source: TimeEntry
            /// `"hit"`, `"marker"` or `"pace"`.
            var kind: String?
            var locked: Bool?
            /// A pace marker's speed after it, as a percentage.
            var pace: Double?
            var easeIn: EaseEntry?
            var easeOut: EaseEntry?
            /// `true` while its handles stay in line; absent otherwise.
            var smooth: Bool?
        }

        var points: [Point]
        /// The handles of the keyframes on the clip's first and last frames.
        var startEase: EaseEntry?
        var endEase: EaseEntry?
        var speed: PropertyEntry<Double>

        init(_ design: MotionDesign) {
            points = design.points.map { point in
                return Point(
                    source: TimeEntry(point.source), locked: point.locked ? true : nil,
                    easeIn: point.easeIn.map(EaseEntry.init), easeOut: point.easeOut.map(EaseEntry.init),
                    smooth: point.smooth ? true : nil
                )
            }
            startEase = design.startEase.map(EaseEntry.init)
            endEase = design.endEase.map(EaseEntry.init)
            speed = PropertyEntry(design.speed) { $0 }
        }

        var design: MotionDesign {
            MotionDesign(
                points: points.enumerated().map { index, point in
                    MotionDesign.Point(
                        source: point.source.time, locked: point.locked == true || point.kind == "hit",
                        easeIn: index > 0 && points[index - 1].kind == "pace" ? nil : point.easeIn?.ease,
                        easeOut: point.kind == "pace" ? nil : point.easeOut?.ease,
                        smooth: point.smooth ?? false
                    )
                },
                startEase: startEase?.ease, endEase: endEase?.ease,
                speed: speed.property(default: 100.0) { ClipTime.clampedSpeed($0) }
            )
        }
    }

    /// What a clip does with its finished picture.
    struct ShutterEntry: Codable {
        var motionBlur: MotionBlurEntry?
        var trails: EchoEntry?

        init?(_ shutter: ClipShutter) {
            guard !shutter.isOff else { return nil }
            motionBlur = shutter.motionBlur.map { MotionBlurEntry(angle: $0.angle, samples: $0.samples) }
            trails = shutter.trails.map { EchoEntry(count: $0.count, delay: $0.delay, decay: $0.decay) }
        }

        var shutter: ClipShutter {
            ClipShutter(
                motionBlur: motionBlur.map { MotionBlur(angle: $0.angle, samples: $0.samples).clamped },
                trails: trails.map { Trails(count: $0.count, delay: $0.delay.time, decay: $0.decay).clamped }
            )
        }
    }

    /// A transition at one end of a clip. `kind` is a `TransitionKind`
    /// name such as `"crossDissolve"`; an unknown kind is dropped on load.
    /// `curve` is absent for a linear one, `lead` (the part played before
    /// the cut by a way in joining two clips) when it is zero. The settings
    /// after them are written only for kinds that offer them: `color` is
    /// `[r, g, b]` from 0 to 1, `center` `[x, y]` as fractions of the frame
    /// from its top left, `matte` `"noise"` or the ID of a clip whose frame
    /// is the map, or fills the lines. `fill` is a `TransitionFill` name,
    /// `secondColor` what a gradient goes to and `gradient` a `GradientRun`
    /// name, each absent at its default. `settings` holds the numbers set to something else than
    /// their default, by name (`TransitionNumber`). Kinds saved before a wipe's or slide's direction was a
    /// setting (`"wipeLeft"`, `"slideRight"`) are read with that direction.
    /// `audioCrossfade` is an `AudioCrossfade` name, absent when the
    /// transition follows the project's.
    struct TransitionEntry: Codable {
        var kind: String
        var duration: TimeEntry
        var curve: [CurvePointEntry]?
        var lead: TimeEntry?
        var direction: String?
        var color: [Double]?
        var center: [Double]?
        var shape: String?
        var count: Int?
        var order: String?
        var amount: Double?
        var matte: String?
        var zoomMotion: String?
        var fringing: Double?
        var bulge: Double?
        var fill: String?
        var secondColor: [Double]?
        var gradient: String?
        var settings: [String: Double]?
        var audioCrossfade: String?

        init(_ transition: ClipTransition) {
            kind = transition.kind.rawValue
            duration = TimeEntry(transition.duration)
            curve = transition.curve == .linear ? nil : transition.curve.points.map(CurvePointEntry.init)
            lead = transition.lead == .zero ? nil : TimeEntry(transition.lead)
            audioCrossfade = transition.audioCrossfade?.rawValue
            let options = transition.options
            let numbers = transition.kind.numbers.compactMap { number in options.numbers[number].map { (number.rawValue, $0) } }
            settings = numbers.isEmpty ? nil : Dictionary(uniqueKeysWithValues: numbers)
            for setting in transition.kind.settings {
                switch setting {
                case .direction: direction = options.direction.rawValue
                case .color: color = [options.color.red, options.color.green, options.color.blue]
                case .center: center = [Double(options.center.x), Double(options.center.y)]
                case .shape: shape = options.shape.rawValue
                case .count: count = options.count
                case .order: order = options.order.rawValue
                case .amount: amount = options.amount
                case .zoomMotion: zoomMotion = options.zoomMotion.rawValue
                case .fringing: fringing = options.fringing
                case .bulge: bulge = options.bulge
                case .matte:
                    switch options.matte {
                    case .noise: matte = "noise"
                    case .clip(let id): matte = id.uuidString
                    }
                // Each part only when it is set.
                case .fill:
                    let standard = TransitionOptions()
                    if options.fill != standard.fill { fill = options.fill.rawValue }
                    if options.secondColor != standard.secondColor {
                        secondColor = [options.secondColor.red, options.secondColor.green, options.secondColor.blue]
                    }
                    if options.gradientRun != standard.gradientRun { gradient = options.gradientRun.rawValue }
                    if case .clip(let id) = options.matte { matte = id.uuidString }
                }
            }
        }

        /// A curve that doesn't run from 0 to 1 is read as linear; a
        /// setting that can't be read keeps the kind's default.
        var transition: ClipTransition? {
            guard let saved = TransitionKind.saved(kind), duration.time > .zero else { return nil }
            let points = curve?.map(\.point)
            var options = saved.kind.defaultOptions
            if let direction = saved.direction { options.direction = direction }
            let offered = Set(saved.kind.settings)
            if offered.contains(.direction), let value = direction.flatMap(TransitionDirection.init(rawValue:)) {
                options.direction = value
            }
            if offered.contains(.color), let value = color, value.count == 3 {
                options.color = TransitionColor(red: value[0], green: value[1], blue: value[2])
            }
            if offered.contains(.center), let value = center, value.count == 2 {
                options.center = CGPoint(x: value[0], y: value[1])
            }
            if offered.contains(.shape), let value = shape.flatMap(IrisShape.init(rawValue:)) { options.shape = value }
            if offered.contains(.count), let count { options.count = count }
            if offered.contains(.order), let value = order.flatMap(GridOrder.init(rawValue:)) { options.order = value }
            if offered.contains(.amount), let amount { options.amount = amount }
            if offered.contains(.zoomMotion), let value = zoomMotion.flatMap(ZoomMotion.init(rawValue:)) { options.zoomMotion = value }
            if offered.contains(.fringing), let fringing { options.fringing = fringing }
            if offered.contains(.bulge), let bulge { options.bulge = bulge }
            if offered.contains(.fill) {
                if let value = fill.flatMap(TransitionFill.init(rawValue:)) { options.fill = value }
                if let value = secondColor, value.count == 3 {
                    options.secondColor = TransitionColor(red: value[0], green: value[1], blue: value[2])
                }
                if let value = gradient.flatMap(GradientRun.init(rawValue:)) { options.gradientRun = value }
            }
            if offered.contains(.matte) || offered.contains(.fill), let matte {
                options.matte = UUID(uuidString: matte).map(MatteSource.clip) ?? .noise
            }
            for number in saved.kind.numbers {
                if let value = settings?[number.rawValue] { options.set(number, to: value, on: saved.kind) }
            }
            return ClipTransition(
                kind: saved.kind,
                duration: duration.time,
                curve: points.flatMap(TransitionCurve.init(points:)) ?? .linear,
                lead: CMTimeMaximum(.zero, CMTimeMinimum(lead?.time ?? .zero, duration.time)),
                options: options.clamped,
                audioCrossfade: audioCrossfade.flatMap(AudioCrossfade.init(rawValue:))
            )
        }
    }

    /// One point of a transition curve, in fractions of the transition.
    /// Handles are `[dx, dy]` offsets from the point; absent for none.
    struct CurvePointEntry: Codable {
        var time: Double
        var value: Double
        var `in`: [Double]?
        var out: [Double]?

        init(_ point: TransitionCurve.Point) {
            time = point.time
            value = point.value
            `in` = point.inHandle.map { [Double($0.dx), Double($0.dy)] }
            out = point.outHandle.map { [Double($0.dx), Double($0.dy)] }
        }

        var point: TransitionCurve.Point {
            func vector(_ pair: [Double]?) -> CGVector? {
                guard let pair, pair.count == 2 else { return nil }
                return CGVector(dx: pair[0], dy: pair[1])
            }
            return TransitionCurve.Point(time: time, value: value, inHandle: vector(`in`), outHandle: vector(out))
        }
    }

    /// One keyframe. Vector values are written as `[x, y]`. Eases are
    /// absent on linear sides.
    struct KeyframeEntry<Value: Codable>: Codable {
        var time: TimeEntry
        var value: Value
        var easeIn: EaseEntry?
        var easeOut: EaseEntry?
        /// The Keyframing effect that wrote it; absent for one set by hand.
        var generatedBy: UUID?
        /// `true` for a hold keyframe; absent otherwise.
        var hold: Bool?
        /// Paths only: which each of its points is (`PathPoints`), empty when
        /// they are matched to the keyframe before by shape; absent when they
        /// go by number.
        var points: [UUID]?

        init<V>(_ keyframe: Keyframe<V>, value: Value) {
            time = TimeEntry(keyframe.time)
            self.value = value
            easeIn = keyframe.easeIn.map(EaseEntry.init)
            easeOut = keyframe.easeOut.map(EaseEntry.init)
            generatedBy = keyframe.generatedBy
            hold = keyframe.hold ? true : nil
        }

        func keyframe<V>(_ value: V) -> Keyframe<V> {
            Keyframe(time: time.time, value: value, easeIn: easeIn?.ease, easeOut: easeOut?.ease, generatedBy: generatedBy, hold: hold ?? false)
        }
    }

    /// A keyframe side's temporal ease (`KeyframeEase`).
    struct EaseEntry: Codable {
        var influence: Double
        var speed: Double

        init(_ ease: KeyframeEase) {
            influence = ease.influence
            speed = ease.speed
        }

        var ease: KeyframeEase { KeyframeEase(influence: influence, speed: speed) }
    }

    /// A property's value, or its keyframes when animated.
    struct PropertyEntry<Value: Codable>: Codable {
        var value: Value?
        var keyframes: [KeyframeEntry<Value>]?

        init<V: Interpolatable>(_ property: AnimatedValue<V>, encode: (V) -> Value) {
            if property.isAnimated {
                keyframes = property.keyframes.map { KeyframeEntry($0, value: encode($0.value)) }
            } else {
                value = encode(property.value)
            }
        }

        func property<V: Interpolatable>(default fallback: V, decode: (Value) -> V?) -> AnimatedValue<V> {
            let frames = (keyframes ?? []).compactMap { entry in decode(entry.value).map(entry.keyframe) }
            return AnimatedValue(value.flatMap(decode) ?? frames.first?.value ?? fallback, keyframes: frames)
        }
    }

    /// A control's value: a number, a list of numbers (position, scale) or
    /// the name of the option picked (a blend mode).
    enum ControlValueEntry: Codable, Equatable {
        case number(Double)
        case numbers([Double])
        /// A path's vertices, six numbers each (`FreePath`).
        case vertices([[Double]])
        case text(String)

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let number = try? container.decode(Double.self) {
                self = .number(number)
            } else if let numbers = try? container.decode([Double].self) {
                self = .numbers(numbers)
            } else if let vertices = try? container.decode([[Double]].self) {
                self = .vertices(vertices)
            } else {
                self = .text(try container.decode(String.self))
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .number(let number): try container.encode(number)
            case .numbers(let numbers): try container.encode(numbers)
            case .vertices(let vertices): try container.encode(vertices)
            case .text(let text): try container.encode(text)
            }
        }

        /// A path's numbers as its vertices.
        init(path components: ComponentValue) {
            let n = FreePath.numbersPerVertex
            let values = components.values
            self = .vertices(stride(from: 0, to: values.count - n + 1, by: n).map { Array(values[$0..<($0 + n)]) })
        }

        init(_ components: ComponentValue) {
            self = components.values.count == 1 ? .number(components.values[0]) : .numbers(components.values)
        }

        var components: ComponentValue? {
            switch self {
            case .number(let number): ComponentValue(values: [number])
            case .numbers(let numbers): ComponentValue(values: numbers)
            case .vertices(let vertices): ComponentValue(values: vertices.flatMap { $0 })
            case .text: nil
            }
        }
    }

    /// A package effect's control as read, or nil for one that doesn't
    /// read as a control.
    struct LossyControlEntry: Decodable {
        var entry: ControlEntry?

        init(from decoder: Decoder) throws {
            entry = try? ControlEntry(from: decoder)
        }
    }

    /// What holds a path's point to its pattern's layout (`PatternJoin`).
    struct JoinEntry: Codable {
        var point: UUID
        /// The instance whose move holds it: the move's place in the
        /// layout's table, and how many periods across and down.
        var instance: [Int]
        /// The point it is the image of; absent for its own.
        var source: UUID?
        /// The effect whose path that is a point of; absent for the same one.
        var path: UUID?
        /// Whether its handles are its source's too; absent when not.
        var handles: Bool?

        init(_ join: PatternJoin) {
            point = join.point
            instance = [join.instance.move, join.instance.across, join.instance.down]
            source = join.source
            path = join.path
            handles = join.linksHandles ? true : nil
        }

        var join: PatternJoin {
            let n = instance.count == 3 ? instance : [0, 0, 0]
            return PatternJoin(point: point, instance: PatternInstance(move: n[0], across: n[1], down: n[2]), source: source, path: path, linksHandles: handles ?? false)
        }

        static let shape = JSONObjectShape(fields: [
            .required("point", .uuid), .required("instance", .numbers(count: 3)), .optional("source", .uuid), .optional("path", .uuid), .optional("handles", .bool),
        ])
    }

    /// What holds a piece of a pattern's art to its layout (`PatternHold`).
    struct HoldEntry: Codable {
        /// As a `JoinEntry`'s.
        var instance: [Int]
        var place: [Double]
        /// Absent when it is the place's own image.
        var of: [Double]?

        init(_ hold: PatternHold) {
            instance = [hold.instance.move, hold.instance.across, hold.instance.down]
            place = [Double(hold.place.x), Double(hold.place.y)]
            of = hold.of == hold.place ? nil : [Double(hold.of.x), Double(hold.of.y)]
        }

        var hold: PatternHold {
            let n = instance.count == 3 ? instance : [0, 0, 0], p = place.count == 2 ? place : [0, 0], q = of ?? p
            return PatternHold(
                instance: PatternInstance(move: n[0], across: n[1], down: n[2]), place: CGPoint(x: p[0], y: p[1]),
                of: q.count == 2 ? CGPoint(x: q[0], y: q[1]) : CGPoint(x: p[0], y: p[1])
            )
        }

        static let shape = JSONObjectShape(fields: [
            .required("instance", .numbers(count: 3)), .required("place", .numbers(count: 2)), .optional("of", .numbers(count: 2)),
        ])
    }

    /// One control of an effect: its value, or its keyframes when animated.
    struct ControlEntry: Codable {
        var id: UUID
        var kind: String
        /// Absent while enabled.
        var enabled: Bool?
        /// Scale and shape size only; absent while as a new control's.
        var linked: Bool?
        /// Corners only; absent unless squircle.
        var squircle: Bool?
        /// Paths only; absent while open.
        var closed: Bool?
        /// Paths only; absent without Joins: the points' IDs, one for each,
        /// which another path's Joins may go by, and what holds some of them
        /// to a pattern's layout.
        var points: [UUID]?
        var joins: [JoinEntry]?
        /// Positions only; absent unless what holds the art to a pattern's
        /// layout.
        var holds: [HoldEntry]?
        /// Fill and Stroke only: the gradient it paints, its numbers then
        /// the gradient's; absent while it paints one color.
        var paint: PaintEntry?
        var value: ControlValueEntry?
        var keyframes: [KeyframeEntry<ControlValueEntry>]?

        /// Whether a Join can hold what a control of `kind` places.
        static func isHeld(_ kind: ControlKind) -> Bool { kind == .position || kind == .shapePosition }

        init(_ control: EffectControl) {
            id = control.id
            kind = control.kind.savedName
            enabled = control.enabled ? nil : false
            linked = control.kind.isLinkable && control.linked != control.kind.linksByDefault ? control.linked : nil
            squircle = control.kind == .cornerRadius && control.squircle ? true : nil
            closed = control.kind.isPath && control.closed ? true : nil
            points = control.pointIDs.isEmpty ? nil : control.pointIDs
            joins = control.joins.isEmpty ? nil : control.joins.map(JoinEntry.init)
            holds = control.holds.isEmpty ? nil : control.holds.map(HoldEntry.init)
            paint = control.kind.takesGradient ? control.paint.map(PaintEntry.init) : nil
            if control.kind.isChoice {
                value = .text(control.choice ?? control.kind.defaultChoice ?? "")
            } else if control.kind.isPath {
                if control.number.isAnimated {
                    keyframes = control.number.keyframes.map { keyframe in
                        var entry = KeyframeEntry(keyframe, value: ControlValueEntry(path: keyframe.value))
                        entry.points = keyframe.value.points?.ids
                        return entry
                    }
                } else {
                    value = ControlValueEntry(path: control.number.value)
                }
            } else if control.number.isAnimated {
                keyframes = control.number.keyframes.map { KeyframeEntry($0, value: ControlValueEntry($0.value)) }
            } else {
                value = ControlValueEntry(control.number.value)
            }
        }

        /// The control, saved under its name within effects of `effect`'s
        /// kind. Nil only for a kind that effect doesn't list, which loading
        /// has already refused.
        func control(in effect: EffectKind) -> EffectControl? {
            guard let kind = effect.controlKind(savedAs: self.kind) else { return nil }
            var control = EffectControl(id: id, kind: kind, enabled: enabled ?? true)
            control.linked = linked ?? kind.linksByDefault
            control.squircle = squircle ?? false
            control.closed = kind.isPath && closed == true
            if ControlEntry.isHeld(kind) { control.holds = (holds ?? []).prefix(2).map(\.hold) }
            if kind.isPath, let points {
                // Only between points it has, and no more than two each.
                let known = Set(points)
                var counts: [UUID: Int] = [:]
                control.joins = (joins ?? []).map(\.join).filter { join in
                    guard known.contains(join.point), join.path != nil || join.source.map(known.contains) ?? true, counts[join.point, default: 0] < 2 else { return false }
                    counts[join.point, default: 0] += 1
                    return true
                }
                control.pointIDs = points
            }
            if kind.isChoice {
                if case .text(let name) = value { control.choice = name }
                return control
            }
            control.number = number(default: control.number.value)
            // One saved when a path with another number of points was jumped
            // to goes on doing so.
            if kind.isPath { control.holdJumps(turning: effect == .pathMask || effect == .subjectMask) }
            if kind.takesGradient {
                // A gradient's numbers, or a color's four: whichever its
                // paint says, else a new control's.
                let fits: (ComponentValue) -> Bool = paint == nil
                    ? { $0.values.count == kind.defaultValues.count }
                    : { PaintGradient(values: $0.values) != nil }
                if fits(control.number.value), control.number.keyframes.allSatisfy({ fits($0.value) }) {
                    control.paint = paint?.style
                    // One saved before gradients had a turn has a number
                    // fewer; its keyframes are to have as many as new ones.
                    control.editGradientEverywhere { $0 }
                } else {
                    control.number = AnimatedValue(ComponentValue(values: kind.defaultValues))
                }
            }
            return control
        }

        /// Its numbers, keyframed or not, or `fallback` when it has none.
        func number(default fallback: ComponentValue) -> AnimatedValue<ComponentValue> {
            let frames = (keyframes ?? []).compactMap { entry -> Keyframe<ComponentValue>? in
                guard var value = entry.value.components else { return nil }
                if let ids = entry.points {
                    // As many as it has points, each its own; else by shape.
                    let fits = ids.count * FreePath.numbersPerVertex == value.values.count && Set(ids).count == ids.count
                    value.points = PathPoints(ids: fits ? ids : [], closed: closed == true)
                }
                return entry.keyframe(value)
            }
            return AnimatedValue(value?.components ?? frames.first?.value ?? fallback, keyframes: frames)
        }
    }

    /// How a color paints a gradient (`PaintStyle`), each absent at its
    /// default: linear, holding its ends, in the timeline's values, over
    /// the item.
    struct PaintEntry: Codable {
        var kind: String?
        var repeats: String?
        var blend: String?
        var space: String?

        init(_ style: PaintStyle) {
            kind = style.kind == .linear ? nil : style.kind.rawValue
            repeats = style.repeats == .hold ? nil : style.repeats.rawValue
            blend = style.blend == .values ? nil : style.blend.rawValue
            space = style.space == .item ? nil : style.space.rawValue
        }

        var style: PaintStyle {
            PaintStyle(
                kind: kind.flatMap(GradientKind.init(rawValue:)) ?? .linear,
                repeats: repeats.flatMap(GradientRepeat.init(rawValue:)) ?? .hold,
                blend: blend.flatMap(GradientBlend.init(rawValue:)) ?? .values,
                space: space.flatMap(GradientSpace.init(rawValue:)) ?? .item
            )
        }

        static let shape = JSONObjectShape(fields: [
            .optional("kind", .choice(GradientKind.allCases.map(\.rawValue), noun: "gradient kind")),
            .optional("repeats", .choice(GradientRepeat.allCases.map(\.rawValue), noun: "gradient repeat")),
            .optional("blend", .choice(GradientBlend.allCases.map(\.rawValue), noun: "gradient blend")),
            .optional("space", .choice(GradientSpace.allCases.map(\.rawValue), noun: "gradient space")),
        ])
    }

    /// The picture an effect takes: an asset or a timeline of the project,
    /// where it starts, and whether it loops.
    struct InputEntry: Codable {
        var asset: UUID?
        var timeline: UUID?
        /// Absent while it starts at its own start.
        var offset: TimeEntry?
        /// Absent unless it loops.
        var loops: Bool?

        init(_ input: EffectInput) {
            switch input.source {
            case .asset(let id): asset = id
            case .timeline(let id): timeline = id
            }
            offset = input.offset == .zero ? nil : TimeEntry(input.offset)
            loops = input.loops ? true : nil
        }

        /// Nil for one that names neither, which loading has refused.
        var input: EffectInput? {
            guard let source: EffectInput.Source = asset.map({ .asset($0) }) ?? timeline.map({ .timeline($0) }) else { return nil }
            return EffectInput(source: source, offset: offset?.time ?? .zero, loops: loops ?? false)
        }
    }

    /// What a Keyframing effect writes to and how (`KeyframingSetup`).
    struct KeyframingEntry: Codable {
        /// The control's effect and ID, or `volume`; absent with no target.
        var effect: UUID?
        var control: UUID?
        var volume: Bool?
        /// Absent while it drives every component.
        var component: Int?
        /// Absent for Add.
        var combine: String?
        /// Absent for the whole clip.
        var start: TimeEntry?
        var end: TimeEntry?
        /// Absent until it has written.
        var base: PropertyEntry<ControlValueEntry>?
        var beatLayer: UUID?
        /// Audio Keys: `mix`, or the layer or clip it listens to.
        var listensToMix: Bool?
        var listensToLayer: UUID?
        var listensToClip: UUID?
        /// The fingerprints as hexadecimal, since JSON numbers lose 64-bit
        /// precision; absent until it has written.
        var readPrint: String?
        var writtenPrint: String?
        /// Expression only: what its last run read; absent when nothing.
        var reads: [ReadEntry]?
        /// Strobe Keys only: its pattern; absent when empty.
        var pattern: String?

        init(_ setup: KeyframingSetup) {
            switch setup.target {
            case .control(let effectID, let controlID)?:
                effect = effectID
                control = controlID
            case .volume?: volume = true
            case nil: break
            }
            component = setup.component
            combine = setup.combine == .add ? nil : setup.combine.rawValue
            start = setup.range.map { TimeEntry($0.start) }
            end = setup.range.map { TimeEntry($0.end) }
            base = setup.base.map { PropertyEntry($0, encode: { ControlValueEntry($0) }) }
            beatLayer = setup.beatLayer
            switch setup.audioSource {
            case .mix?: listensToMix = true
            case .layer(let id)?: listensToLayer = id
            case .clip(let id)?: listensToClip = id
            case nil: break
            }
            readPrint = setup.readPrint.map { String($0, radix: 16) }
            writtenPrint = setup.writtenPrint.map { String($0, radix: 16) }
            reads = setup.reads.isEmpty ? nil : setup.reads.map(ReadEntry.init)
            pattern = setup.pattern.isEmpty ? nil : setup.pattern
        }

        var setup: KeyframingSetup {
            var setup = KeyframingSetup()
            if let effect, let control {
                setup.target = .control(effectID: effect, controlID: control)
            } else if volume == true {
                setup.target = .volume
            }
            setup.component = component
            setup.combine = combine.flatMap(KeyframingCombine.init(rawValue:)) ?? .add
            if let start, let end { setup.range = CMTimeRange(start: start.time, end: end.time) }
            setup.base = base?.property(default: ComponentValue(values: [])) { $0.components }
            setup.beatLayer = beatLayer
            setup.audioSource = listensToLayer.map { .layer($0) } ?? listensToClip.map { .clip($0) } ?? (listensToMix == true ? .mix : nil)
            setup.readPrint = readPrint.flatMap { UInt64($0, radix: 16) }
            setup.writtenPrint = writtenPrint.flatMap { UInt64($0, radix: 16) }
            setup.reads = (reads ?? []).compactMap(\.read)
            setup.pattern = pattern ?? ""
            return setup
        }
    }

    /// One thing an expression read: its timeline, and one of a control
    /// (with its effect and clip), a clip's volume, a clip, a layer, the
    /// timeline's settings, its layers' names, what Audio Keys would hear,
    /// or a layer's beats.
    struct ReadEntry: Codable {
        var timeline: UUID
        var clip: UUID?
        var effect: UUID?
        var control: UUID?
        var volume: UUID?
        var layer: UUID?
        var settings: Bool?
        var layerNames: Bool?
        var heardMix: Bool?
        var heardLayer: UUID?
        var heardClip: UUID?
        var beats: UUID?

        init(_ read: KeyframingRead) {
            timeline = read.timeline
            switch read.kind {
            case .control(let clip, let effect, let control):
                self.clip = clip
                self.effect = effect
                self.control = control
            case .volume(let clip): volume = clip
            case .clip(let id): clip = id
            case .layer(let id): layer = id
            case .settings: settings = true
            case .layerNames: layerNames = true
            case .heard(.mix): heardMix = true
            case .heard(.layer(let id)): heardLayer = id
            case .heard(.clip(let id)): heardClip = id
            case .beats(let id): beats = id
            }
        }

        var read: KeyframingRead? {
            let kind: KeyframingRead.Kind
            if let clip, let effect, let control {
                kind = .control(clip: clip, effect: effect, control: control)
            } else if let volume {
                kind = .volume(clip: volume)
            } else if let clip {
                kind = .clip(clip)
            } else if let layer {
                kind = .layer(layer)
            } else if settings == true {
                kind = .settings
            } else if layerNames == true {
                kind = .layerNames
            } else if heardMix == true {
                kind = .heard(.mix)
            } else if let heardLayer {
                kind = .heard(.layer(heardLayer))
            } else if let heardClip {
                kind = .heard(.clip(heardClip))
            } else if let beats {
                kind = .beats(layer: beats)
            } else {
                return nil
            }
            return KeyframingRead(timeline: timeline, kind: kind)
        }

        static let shape = JSONShape.object(JSONObjectShape(fields: [
            .required("timeline", .uuid), .optional("clip", .uuid), .optional("effect", .uuid), .optional("control", .uuid),
            .optional("volume", .uuid), .optional("layer", .uuid), .optional("settings", .bool), .optional("layerNames", .bool),
            .optional("heardMix", .bool), .optional("heardLayer", .uuid), .optional("heardClip", .uuid), .optional("beats", .uuid),
        ]))
    }

    /// A Text effect's words, the PostScript name of its font, and its
    /// styled runs.
    /// An SVG effect's drawing (`VectorArt`): each area's outline as path
    /// data, with its paint.
    struct VectorEntry: Codable {
        struct ItemEntry: Codable {
            var d: String
            var fill: [Double]?
            var evenOdd: Bool?
            var stroke: StrokeEntry?
            var fillGradient: GradientEntry?
            var strokeGradient: GradientEntry?
        }

        /// A `VectorGradient`: its place on the canvas, and each stop as
        /// its color's four numbers and its location.
        struct GradientEntry: Codable {
            var radial: Bool?
            var start: [Double]
            var end: [Double]?
            var axes: [Double]?
            var focal: [Double]?
            var spread: String?
            var stops: [[Double]]

            static let shape: JSONShape = .object(ShapeKit.object([
                .optional("radial", .bool), .required("start", .numbers(count: 2)), .optional("end", .numbers(count: 2)),
                .optional("axes", .numbers(count: 4)), .optional("focal", .numbers(count: 2)),
                .optional("spread", .choice(GradientRepeat.allCases.map(\.rawValue), noun: "gradient repeat")),
                .required("stops", .array(.numbers(count: 5))),
            ]))

            init(_ g: VectorGradient) {
                radial = g.radial ? true : nil
                start = [g.start.x, g.start.y].map { Double($0) }
                end = g.radial ? nil : [g.end.x, g.end.y].map { Double($0) }
                axes = g.radial ? [g.axes.a, g.axes.b, g.axes.c, g.axes.d].map { Double($0) } : nil
                focal = g.radial ? [g.focal.x, g.focal.y].map { Double($0) } : nil
                spread = g.spread == .hold ? nil : g.spread.rawValue
                stops = g.stops.map { $0.color + [$0.location] }
            }

            func gradient() -> VectorGradient? {
                let numbers = start + (end ?? []) + (axes ?? []) + (focal ?? []) + stops.flatMap { $0 }
                guard numbers.allSatisfy({ $0.isFinite }), stops.count >= 2 else { return nil }
                func point(_ v: [Double]?) -> CGPoint { v.map { CGPoint(x: $0[0], y: $0[1]) } ?? .zero }
                let a = axes ?? [1, 0, 0, 1]
                return VectorGradient(
                    radial: radial ?? false, start: point(start), end: point(end),
                    axes: CGAffineTransform(a: a[0], b: a[1], c: a[2], d: a[3], tx: 0, ty: 0), focal: point(focal),
                    spread: spread.flatMap(GradientRepeat.init(rawValue:)) ?? .hold,
                    stops: stops.map { PaintGradient.Stop(color: Array($0[0..<4]).map { min(1, max(0, $0)) }, location: min(1, max(0, $0[4]))) }
                )
            }
        }

        struct StrokeEntry: Codable {
            var color: [Double]
            var width: Double
            var join: String
            var cap: String
            var miterLimit: Double?
            var dashes: [Double]?
            var dashOffset: Double?
        }

        var name: String
        var width: Double
        var height: Double
        var items: [ItemEntry]
        /// Absent when everything in the file was drawn.
        var leftOut: [String]?

        static let shape: JSONShape = {
            let stroke = ShapeKit.object([
                .required("color", .numbers(count: 4)), .required("width", .number),
                .required("join", .choice(StrokeJoin.allCases.map(\.rawValue), noun: "stroke join")),
                .required("cap", .choice(StrokeCap.allCases.map(\.rawValue), noun: "stroke cap")),
                .optional("miterLimit", .number), .optional("dashes", .numbers(count: nil)), .optional("dashOffset", .number),
            ])
            let item = ShapeKit.object([
                .required("d", .string), .optional("fill", .numbers(count: 4)), .optional("evenOdd", .bool),
                .optional("stroke", .object(stroke)), .optional("fillGradient", GradientEntry.shape),
                .optional("strokeGradient", GradientEntry.shape),
            ])
            return .object(ShapeKit.object([
                .required("name", .string), .required("width", .number), .required("height", .number),
                .required("items", .array(.object(item))), .optional("leftOut", .array(.string)),
            ]))
        }()

        init(_ art: VectorArt) {
            name = art.name
            width = Double(art.size.width)
            height = Double(art.size.height)
            items = art.items.map { item in
                ItemEntry(
                    d: item.path.text, fill: item.fill, evenOdd: item.evenOdd ? true : nil,
                    stroke: item.stroke.map { s in
                        StrokeEntry(
                            color: s.color, width: s.width, join: s.join.rawValue, cap: s.cap.rawValue,
                            miterLimit: s.miterLimit == 4 ? nil : s.miterLimit, dashes: s.dashes.isEmpty ? nil : s.dashes,
                            dashOffset: s.dashOffset == 0 ? nil : s.dashOffset
                        )
                    },
                    fillGradient: item.fillGradient.map(GradientEntry.init), strokeGradient: item.strokeGradient.map(GradientEntry.init)
                )
            }
            leftOut = art.leftOut.isEmpty ? nil : art.leftOut
        }

        /// The drawing, or an error naming what a hand edit broke: path data
        /// the app didn't write, a number that isn't finite, a canvas with
        /// no size, or more areas than a drawing may hold.
        func art() throws -> VectorArt {
            func bad(_ what: String) -> ProjectStoreError { .invalidFile("An SVG drawing (\u{201C}\(name)\u{201D}) has \(what).") }
            guard width.isFinite, height.isFinite, width > 0, height > 0 else { throw bad("no size") }
            guard items.count <= VectorArt.mostItems else { throw bad("more than \(VectorArt.mostItems) shapes") }
            func color(_ values: [Double]) throws -> [Double] {
                guard values.count == 4, values.allSatisfy({ $0.isFinite }) else { throw bad("a color that isn't four numbers") }
                return values.map { min(1, max(0, $0)) }
            }
            let read = try items.map { entry -> VectorArt.Item in
                guard let path = VectorPath(text: entry.d) else { throw bad("an outline that can't be read") }
                var item = VectorArt.Item(path: path, fill: try entry.fill.map(color), evenOdd: entry.evenOdd ?? false)
                for (saved, keyPath) in [(entry.fillGradient, \VectorArt.Item.fillGradient), (entry.strokeGradient, \VectorArt.Item.strokeGradient)] {
                    guard let saved else { continue }
                    guard let gradient = saved.gradient() else { throw bad("a gradient that can't be read") }
                    item[keyPath: keyPath] = gradient
                }
                if let s = entry.stroke {
                    let numbers = [s.width, s.miterLimit ?? 4, s.dashOffset ?? 0] + (s.dashes ?? [])
                    guard numbers.allSatisfy({ $0.isFinite }), s.width >= 0, (s.dashes ?? []).allSatisfy({ $0 >= 0 }) else {
                        throw bad("a stroke with a number out of range")
                    }
                    item.stroke = VectorArt.Stroke(
                        color: try color(s.color), width: s.width, join: StrokeJoin(rawValue: s.join) ?? .miter,
                        cap: StrokeCap(rawValue: s.cap) ?? .butt, miterLimit: max(1, s.miterLimit ?? 4),
                        dashes: s.dashes ?? [], dashOffset: s.dashOffset ?? 0
                    )
                }
                return item
            }
            return VectorArt(name: name, size: CGSize(width: width, height: height), items: read, leftOut: leftOut ?? [])
        }
    }

    struct TextEntry: Codable {
        var string: String
        var font: String
        /// Absent while no letters are styled apart.
        var runs: [TextRunEntry]?
        /// Absent while the font sits at its default on every axis.
        var variations: [VariationEntry]?

        init(_ content: TextContent) {
            string = content.string
            font = content.fontName
            runs = content.runs.isEmpty ? nil : content.runs.map(TextRunEntry.init)
            variations = content.variations.isEmpty ? nil : content.variations.map(VariationEntry.init)
        }

        /// Refuses a styled run outside the words, as only a hand edit
        /// makes: one starting past their end, or of negative length,
        /// trapped at the first letter typed or styled.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            string = try container.decode(String.self, forKey: .string)
            font = try container.decode(String.self, forKey: .font)
            runs = try container.decodeIfPresent([TextRunEntry].self, forKey: .runs)
            variations = try container.decodeIfPresent([VariationEntry].self, forKey: .variations)
            let length = string.utf16.count
            for entry in runs ?? [] {
                let run = entry.run
                guard run.start >= 0, run.length >= 0, run.length <= length, run.start <= length - run.length else {
                    throw ProjectStoreError.invalidFile("A text's styled letters (\(run.start) to \(run.start &+ run.length)) lie outside its \(length).")
                }
            }
        }

        var content: TextContent {
            TextContent(
                string: string, fontName: font, runs: (runs ?? []).map(\.run),
                variations: (variations ?? []).map(\.variation)
            )
        }
    }

    /// Where a variable font sits along one axis, by its tag, keyframed or
    /// not.
    struct VariationEntry: Codable {
        var axis: String
        var value: PropertyEntry<Double>

        init(_ variation: TextVariation) {
            axis = variation.axis
            value = PropertyEntry(variation.value) { $0 }
        }

        var variation: TextVariation {
            TextVariation(axis: axis, value: value.property(default: 0) { $0 })
        }
    }

    /// Letters styled apart from the block: where they start and how many
    /// UTF-16 code units they span, and each setting they override, its
    /// numbers and colors as a value or keyframes like a control's.
    struct TextRunEntry: Codable {
        var start: Int
        var length: Int
        var font: String?
        var size: PropertyEntry<Double>?
        var tracking: PropertyEntry<Double>?
        var baselineShift: PropertyEntry<Double>?
        var horizontalScale: PropertyEntry<Double>?
        var verticalScale: PropertyEntry<Double>?
        /// A `TextCase` name.
        var textCase: String?
        var underline: Bool?
        var strikethrough: Bool?
        var fill: PropertyEntry<[Double]>?
        var stroke: PropertyEntry<[Double]>?
        /// Thousandths of an em after the run's letters, set by hand.
        var kerning: PropertyEntry<Double>?
        /// A `TextPosition` name.
        var position: String?
        var strokeWidth: PropertyEntry<Double>?
        var leading: PropertyEntry<Double>?
        var characterRotation: PropertyEntry<Double>?
        /// Pixels the letters move right and down from where they are set.
        var offsetX: PropertyEntry<Double>?
        var offsetY: PropertyEntry<Double>?

        init(_ run: TextRun) {
            func number(_ value: AnimatedValue<Double>?) -> PropertyEntry<Double>? { value.map { PropertyEntry($0) { $0 } } }
            func color(_ value: AnimatedValue<ComponentValue>?) -> PropertyEntry<[Double]>? { value.map { PropertyEntry($0) { $0.values } } }
            start = run.start
            length = run.length
            let style = run.style
            font = style.fontName
            size = number(style.size)
            tracking = number(style.tracking)
            baselineShift = number(style.baselineShift)
            horizontalScale = number(style.horizontalScale)
            verticalScale = number(style.verticalScale)
            textCase = style.textCase?.rawValue
            underline = style.underline
            strikethrough = style.strikethrough
            fill = color(style.fill)
            stroke = color(style.stroke)
            kerning = number(style.kerning)
            position = style.position?.rawValue
            strokeWidth = number(style.strokeWidth)
            leading = number(style.leading)
            characterRotation = number(style.characterRotation)
            offsetX = number(style.offsetX)
            offsetY = number(style.offsetY)
        }

        var run: TextRun {
            func number(_ entry: PropertyEntry<Double>?) -> AnimatedValue<Double>? { entry.map { $0.property(default: 0) { $0 } } }
            func color(_ entry: PropertyEntry<[Double]>?) -> AnimatedValue<ComponentValue>? {
                entry.map { $0.property(default: ComponentValue(values: [1, 1, 1, 1])) { ComponentValue(values: $0) } }
            }
            var style = TextRunStyle()
            style.fontName = font
            style.size = number(size)
            style.tracking = number(tracking)
            style.baselineShift = number(baselineShift)
            style.horizontalScale = number(horizontalScale)
            style.verticalScale = number(verticalScale)
            style.textCase = textCase.flatMap(TextCase.init(rawValue:))
            style.underline = underline
            style.strikethrough = strikethrough
            style.fill = color(fill)
            style.stroke = color(stroke)
            style.kerning = number(kerning)
            style.position = position.flatMap(TextPosition.init(rawValue:))
            style.strokeWidth = number(strokeWidth)
            style.leading = number(leading)
            style.characterRotation = number(characterRotation)
            style.offsetX = number(offsetX)
            style.offsetY = number(offsetY)
            return TextRun(start: start, length: length, style: style)
        }

        static var shape: JSONShape {
            let number = ShapeKit.property(.number), color = ShapeKit.property(.numbers(count: 4))
            return .object(JSONObjectShape(fields: [
                .required("start", .integer), .required("length", .integer),
                .optional("font", .string), .optional("size", number), .optional("tracking", number),
                .optional("baselineShift", number), .optional("horizontalScale", number), .optional("verticalScale", number),
                .optional("textCase", .choice(TextCase.allCases.map(\.rawValue), noun: "case")),
                .optional("underline", .bool), .optional("strikethrough", .bool),
                .optional("fill", color), .optional("stroke", color), .optional("kerning", number),
                .optional("position", .choice(TextPosition.allCases.map(\.rawValue), noun: "position")),
                .optional("strokeWidth", number), .optional("leading", number), .optional("characterRotation", number),
                .optional("offsetX", number), .optional("offsetY", number),
            ]))
        }
    }

    /// A Subject Mask's fix (`SubjectFix`): the footage and frame of its
    /// file clicked, where as fractions of the picture from its top left,
    /// and what it does; for the brush, its stroke's points as `[x, y]`
    /// pairs in the same terms, and its radius as a fraction of the
    /// picture's height.
    struct SubjectFixEntry: Codable {
        var asset: UUID
        var frame: Int
        var x: Double
        var y: Double
        var kind: String
        var stroke: [[Double]]?
        var radius: Double?

        init(_ fix: SubjectFix) {
            asset = fix.assetID
            frame = fix.frame
            x = fix.x
            y = fix.y
            kind = fix.kind.rawValue
            stroke = fix.stroke.map { $0.points.map { [$0.x, $0.y] } }
            radius = fix.stroke?.radius
        }

        var fix: SubjectFix {
            let kind = SubjectEdit.Kind(rawValue: kind) ?? .remove
            let points = (stroke ?? []).compactMap { $0.count == 2 ? SIMD2($0[0], $0[1]) : nil }
            let stroke = kind.isBrush ? SubjectStroke(points: points.isEmpty ? [SIMD2(x, y)] : points, radius: radius ?? 0) : nil
            return SubjectFix(assetID: asset, frame: frame, x: x, y: y, kind: kind, stroke: stroke)
        }

        static let shape = JSONShape.object(JSONObjectShape(fields: [
            .required("asset", .uuid), .required("frame", .integer), .required("x", .number), .required("y", .number),
            .required("kind", .choice(SubjectEdit.Kind.allCases.map(\.rawValue), noun: "subject fix")),
            .optional("stroke", .array(.array(.number))), .optional("radius", .number),
        ]))
    }

    /// The group a shape is in, the same on each shape of it.
    struct ShapeGroupEntry: Codable {
        var id: UUID
        var name: String

        init(_ group: ShapeGroup) {
            id = group.id
            name = group.name
        }

        var group: ShapeGroup { ShapeGroup(id: id, name: name) }

        static var shape: JSONShape { .object(ShapeKit.object([.required("id", .uuid), .required("name", .string)])) }
    }

    /// What makes an effect a part of a Combined Mask.
    struct MaskPartEntry: Codable {
        var mask: UUID
        var mode: String
        var within: UUID?

        init(_ part: MaskPart) {
            mask = part.mask
            mode = part.mode.rawValue
            within = part.within
        }

        var part: MaskPart { MaskPart(mask: mask, mode: MaskCombining(rawValue: mode) ?? .add, within: within) }

        var json: JSONValue {
            .object(["mask": .string(mask.uuidString), "mode": .string(mode), "within": within.map { .string($0.uuidString) }].compactMapValues { $0 })
        }

        static var shape: JSONShape {
            .object(ShapeKit.object([
                .required("mask", .uuid), .required("mode", .choice(MaskCombining.allCases.map(\.rawValue), noun: "way to combine")),
                .optional("within", .uuid),
            ]))
        }
    }

    /// One effect of a clip's stack. `kind` is an `EffectKind` name such as
    /// `"transform"`.
    struct EffectEntry: Codable {
        var id: UUID
        var kind: String
        /// Absent while it has the kind's plain name.
        var name: String?
        /// Absent while enabled.
        var enabled: Bool?
        /// Transform only; absent while it moves the anchor.
        var movesAnchor: Bool?
        /// Blending only: the ID of the effect it blends against. Absent for
        /// the backdrop.
        var against: UUID?
        /// For an effect that takes a picture, the one dropped on it.
        var input: InputEntry?
        /// For a Keyframing effect, what it writes to.
        var keyframing: KeyframingEntry?
        /// For a Text effect, its words and font.
        var text: TextEntry?
        /// For an SVG effect, its drawing.
        var vector: VectorEntry?
        /// For an Expression, its Python code.
        var expression: String?
        /// For a Waveform, the layer or clip it listens to; neither for the
        /// whole mix.
        var listensToLayer: UUID?
        var listensToClip: UUID?
        /// Absent unless some are unresolved.
        var pasteChanges: [PasteChangeRecord]?
        /// For a Subject Mask, the person's fixes; absent while none.
        var subjectFixes: [SubjectFixEntry]?
        /// For a part of a Combined Mask, which it belongs to and how.
        var part: MaskPartEntry?
        /// For a shape in a group, which.
        var shapeGroup: ShapeGroupEntry?
        /// Presets only: what the effect's input and Against were called
        /// when it was saved, since neither comes along.
        var inputName: String?
        var againstName: String?
        var controls: [ControlEntry]
        /// An effect from a package, as it was read; for a missing effect,
        /// what is written back.
        var saved: JSONValue?

        private enum CodingKeys: String, CodingKey {
            case id, kind, name, enabled, movesAnchor, against, input, keyframing, text, vector, expression, listensToLayer, listensToClip
            case pasteChanges, subjectFixes, part, shapeGroup, inputName, againstName, controls
        }

        init(_ effect: Effect) {
            if let missing = effect.missing {
                // As it was saved, but moved or turned off since.
                var saved = missing.saved
                saved["id"] = .string(effect.id.uuidString)
                saved["enabled"] = effect.enabled ? nil : .bool(false)
                saved["part"] = effect.part.map { MaskPartEntry($0).json }
                self.saved = saved
                id = effect.id
                kind = missing.kind
                controls = []
                return
            }
            id = effect.id
            kind = effect.kind.rawValue
            name = effect.name
            enabled = effect.enabled ? nil : false
            movesAnchor = effect.kind == .transform && !effect.movesAnchor ? false : nil
            against = effect.kind.readsAgainst ? effect.against : nil
            input = effect.kind.takesInput ? effect.input.map(InputEntry.init) : nil
            keyframing = effect.keyframing.map(KeyframingEntry.init)
            text = effect.kind == .text ? effect.text.map(TextEntry.init) : nil
            vector = effect.kind == .svg ? effect.vector.map(VectorEntry.init) : nil
            expression = effect.kind == .expression ? effect.expression ?? "" : nil
            if effect.kind == .waveform {
                switch effect.listensTo {
                case .layer(let id)?: listensToLayer = id
                case .clip(let id)?: listensToClip = id
                case .mix?, nil: break
                }
            }
            pasteChanges = effect.pasteChanges.isEmpty ? nil : effect.pasteChanges.map(PasteChangeRecord.init)
            subjectFixes = effect.kind == .subjectMask && !effect.subjectFixes.isEmpty ? effect.subjectFixes.map(SubjectFixEntry.init) : nil
            part = effect.part.map(MaskPartEntry.init)
            shapeGroup = EffectKind.combinableShapes.contains(effect.kind) ? effect.shapeGroup.map(ShapeGroupEntry.init) : nil
            // A control its package stopped listing while the app ran is
            // left out, as the package no longer reads it (see
            // `EffectRegistry.reloading`). One a project was saved with that
            // the package doesn't list loads the effect as missing instead,
            // so it never gets here.
            let listed = effect.kind.definition.package == nil ? nil : Set(effect.kind.controlKinds)
            controls = effect.controls.filter { listed?.contains($0.kind) ?? true }.map(ControlEntry.init)
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(UUID.self, forKey: .id)
            kind = try container.decode(String.self, forKey: .kind)
            name = try container.decodeIfPresent(String.self, forKey: .name)
            enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled)
            let fromPackage = kind.contains(".")
            if fromPackage { saved = try JSONValue(from: decoder) }
            guard !fromPackage || EffectKind(rawValue: kind) != nil else {
                // Not installed: only what it is and whether it's on are
                // read, and the Combined Mask it is a part of.
                part = try? container.decodeIfPresent(MaskPartEntry.self, forKey: .part)
                controls = []
                return
            }
            movesAnchor = try container.decodeIfPresent(Bool.self, forKey: .movesAnchor)
            against = try container.decodeIfPresent(UUID.self, forKey: .against)
            input = try container.decodeIfPresent(InputEntry.self, forKey: .input)
            keyframing = try container.decodeIfPresent(KeyframingEntry.self, forKey: .keyframing)
            text = try container.decodeIfPresent(TextEntry.self, forKey: .text)
            vector = try container.decodeIfPresent(VectorEntry.self, forKey: .vector)
            // Checked as it is read, so a broken drawing is reported with
            // the file rather than drawing nothing.
            _ = try vector?.art()
            expression = try container.decodeIfPresent(String.self, forKey: .expression)
            listensToLayer = try container.decodeIfPresent(UUID.self, forKey: .listensToLayer)
            listensToClip = try container.decodeIfPresent(UUID.self, forKey: .listensToClip)
            pasteChanges = try container.decodeIfPresent([PasteChangeRecord].self, forKey: .pasteChanges)
            subjectFixes = try container.decodeIfPresent([SubjectFixEntry].self, forKey: .subjectFixes)
            part = try container.decodeIfPresent(MaskPartEntry.self, forKey: .part)
            shapeGroup = try container.decodeIfPresent(ShapeGroupEntry.self, forKey: .shapeGroup)
            inputName = try container.decodeIfPresent(String.self, forKey: .inputName)
            againstName = try container.decodeIfPresent(String.self, forKey: .againstName)
            if fromPackage {
                // Each on its own, so one that doesn't read is held rather
                // than losing the rest.
                controls = (try? container.decode([LossyControlEntry].self, forKey: .controls))?.compactMap(\.entry) ?? []
            } else {
                controls = try container.decode([ControlEntry].self, forKey: .controls)
            }
        }

        func encode(to encoder: Encoder) throws {
            if let saved {
                try saved.encode(to: encoder)
                return
            }
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(id, forKey: .id)
            try container.encode(kind, forKey: .kind)
            try container.encodeIfPresent(name, forKey: .name)
            try container.encodeIfPresent(enabled, forKey: .enabled)
            try container.encodeIfPresent(movesAnchor, forKey: .movesAnchor)
            try container.encodeIfPresent(against, forKey: .against)
            try container.encodeIfPresent(input, forKey: .input)
            try container.encodeIfPresent(keyframing, forKey: .keyframing)
            try container.encodeIfPresent(text, forKey: .text)
            try container.encodeIfPresent(vector, forKey: .vector)
            try container.encodeIfPresent(expression, forKey: .expression)
            try container.encodeIfPresent(listensToLayer, forKey: .listensToLayer)
            try container.encodeIfPresent(listensToClip, forKey: .listensToClip)
            try container.encodeIfPresent(pasteChanges, forKey: .pasteChanges)
            try container.encodeIfPresent(subjectFixes, forKey: .subjectFixes)
            try container.encodeIfPresent(part, forKey: .part)
            try container.encodeIfPresent(shapeGroup, forKey: .shapeGroup)
            try container.encodeIfPresent(inputName, forKey: .inputName)
            try container.encodeIfPresent(againstName, forKey: .againstName)
            try container.encode(controls, forKey: .controls)
        }

        var effect: Effect? {
            if let saved {
                // From a package: missing when it isn't installed.
                guard EffectKind(rawValue: kind) != nil else {
                    var held = Effect.missing(MissingEffect(kind: kind, saved: saved), id: id, enabled: enabled ?? true)
                    held.part = part?.part
                    return held
                }
            }
            guard let kind = EffectKind(rawValue: kind) else { return nil }
            var made = LevelsByChannel.migrating(controls, of: kind).compactMap { $0.control(in: kind) }
            let legacy = controls.filter { Equalizer.legacyNames.contains($0.kind) }
            if kind == .equalizer, !legacy.isEmpty {
                // Saved before the EQ had bands: played as it was heard,
                // with any band saved alongside taking its place.
                let migrated = Equalizer.controls(migrating: legacy.map {
                    Equalizer.LegacyControl(
                        name: $0.kind, id: $0.id, enabled: $0.enabled ?? true, number: $0.number(default: ComponentValue(values: [0]))
                    )
                })
                made = migrated.map { old in made.first { $0.kind == old.kind } ?? old }
            }
            var effect = Effect(id: id, kind: kind, name: name, controls: made)
            effect.enabled = enabled ?? true
            effect.movesAnchor = movesAnchor ?? true
            effect.against = against
            effect.input = input?.input
            if kind.isKeyframing { effect.keyframing = keyframing?.setup ?? KeyframingSetup() }
            if kind == .text { effect.text = text?.content ?? TextContent() }
            if kind == .svg { effect.vector = try? vector?.art() }
            if kind == .expression { effect.expression = expression ?? "" }
            if kind == .waveform { effect.listensTo = listensToLayer.map { .layer($0) } ?? listensToClip.map { .clip($0) } ?? .mix }
            effect.pasteChanges = (pasteChanges ?? []).compactMap(\.change)
            effect.part = part?.part
            if EffectKind.combinableShapes.contains(kind) { effect.shapeGroup = shapeGroup?.group }
            if kind == .subjectMask { effect.subjectFixes = (subjectFixes ?? []).map(\.fix) }
            if let saved, case .array(let entries)? = saved["controls"] {
                // A saved control that didn't read as one of the package's,
                // as one a newer version or an earlier edit of it saved, is
                // held as saved until the effect is saved again.
                let read = Set(effect.controls.map(\.id.uuidString))
                for entry in entries where !read.contains(entry["id"]?.string ?? "") {
                    let name = entry["kind"]?.string ?? "?"
                    if let listed = kind.controlKind(savedAs: name) {
                        effect.controls.append(EffectControl(kind: listed, enabled: listed.startsEnabled))
                        effect.packageChanges.reset[name] = "its saved value couldn't be read"
                    } else {
                        effect.packageChanges.held[name] = entry
                    }
                }
                effect.fitToPackage()
            }
            return effect
        }
    }

    /// One paste change an effect still has to resolve.
    struct PasteChangeRecord: Codable {
        var kind: String
        var detail: String
        /// Absent for changes that aren't about a number of keyframes.
        var count: Int?

        init(_ change: PasteChange) {
            kind = change.kind.rawValue
            detail = change.detail
            count = change.kind == .keyframesOutside ? change.count : nil
        }

        var change: PasteChange? {
            PasteChange.Kind(rawValue: kind).map { PasteChange(kind: $0, detail: detail, count: count ?? 0) }
        }
    }

    struct LayerEntry: Codable {
        var id: UUID
        var customName: String?
        /// `LayerKind`'s raw value.
        var kind: String
        var clips: [ClipEntry]
        /// Decibels, on Sound and Music layers; absent while at 0 and not
        /// animated.
        var volume: PropertyEntry<Double>?
        /// −100 (left) to 100 (right), on Sound and Music layers; absent
        /// while centered and not animated.
        var pan: PropertyEntry<Double>?
        /// Sound and Music layers' sound effects; absent while there are
        /// none.
        var audioEffects: [EffectEntry]?
        /// True for an adjustment layer; absent otherwise.
        var adjustment: Bool?
        /// The lowest layer an adjustment layer reached, in projects saved
        /// before each adjustment clip had a reach of its own: read into
        /// the layer's clips, and never written.
        var reach: UUID?
        /// True for a hidden video layer; absent otherwise.
        var hidden: Bool?
        /// What cuts a masked video layer; absent for none.
        var mask: LayerMaskEntry?
        /// True for a layer drawn though it masks others (Also Show);
        /// absent otherwise.
        var showsAsMask: Bool?
        /// `CellReach`'s raw value, on a pattern's layers; absent for
        /// Overhangs.
        var cellReach: String?
        /// In a pattern, whether its colors stay the same in every instance;
        /// absent when they don't.
        var keepsColors: Bool?
        /// In a pattern, whether its ripples leave it as it is; absent when
        /// they don't.
        var holdsStill: Bool?
    }

    struct LayerMaskEntry: Codable {
        /// The layer that masks; absent for the nearest video layer above.
        var layer: UUID?
        /// `MatteMode`'s raw value.
        var mode: String

        init(_ mask: LayerMask) {
            if case .layer(let id) = mask.source { layer = id }
            mode = mask.mode.rawValue
        }

        var mask: LayerMask {
            LayerMask(source: layer.map { .layer($0) } ?? .above, mode: MatteMode(rawValue: mode) ?? .alpha)
        }
    }

    struct TimelineEntry: Codable {
        var id: UUID
        var name: String
        var width: Double
        var height: Double
        var frameRate: Double
        var colorSpace: String
        var layers: [LayerEntry]
        /// Absent while the timeline has no sections.
        var sections: [SectionEntry]?
        /// Red, green and blue; absent for black.
        var previewBackground: [Double]?
        /// Absent while it doesn't dither.
        var dithers: Bool?
        /// Absent while the timeline has none.
        var guides: [GuideEntry]?
        /// The timeline's own; absent while it has none.
        var markers: [MarkerEntry]?
        /// Absent for a timeline that isn't a pattern.
        var pattern: PatternEntry?
    }

    struct PatternEntry: Codable {
        /// `PatternLayout`'s raw value.
        var layout: String
        /// The cell's and the Offset's controls.
        var cell: EffectEntry
        /// Absent while it has none.
        var ripples: [EffectEntry]?
        /// How long it lasts without art; absent for a second
        /// (`PatternSetup.unsavedLength`).
        var length: TimeEntry?

        init(_ pattern: PatternSetup) {
            layout = pattern.layout.rawValue
            cell = EffectEntry(pattern.cell.leavingOutColors)
            ripples = pattern.ripples.isEmpty ? nil : pattern.ripples.map { EffectEntry($0) }
            length = pattern.length == PatternSetup.unsavedLength ? nil : TimeEntry(pattern.length)
        }

        var pattern: PatternSetup {
            var pattern = PatternSetup(layout: PatternLayout(rawValue: layout) ?? .grid, cell: cell.effect ?? Effect(kind: .patternCell))
            if let length = length?.time, length.isNumeric, length > .zero { pattern.length = length }
            pattern.cell.addMissingColors()
            pattern.ripples = (ripples ?? []).compactMap(\.effect)
            return pattern
        }
    }

    struct GuideEntry: Codable {
        var id: UUID
        /// `"vertical"` or `"horizontal"`.
        var axis: String
        /// Pixels from the frame's left or top edge.
        var position: Double
    }

    struct SectionEntry: Codable {
        var id: UUID
        var name: String
        var start: TimeEntry
        var end: TimeEntry
        /// `"#RRGGBB"`; absent for the sections' tone.
        var color: String? = nil
        /// From its start; absent while it has none.
        var markers: [MarkerEntry]? = nil
        /// Absent unless the section follows the music.
        var followsMusic: Bool? = nil
        /// Where it is tied to a song, `frame` from its start.
        var music: MusicEntry? = nil
    }

    struct RegionEntry: Codable {
        var id: UUID
        var start: TimeEntry
        var end: TimeEntry
        var value: Double
    }

    struct SceneEditsEntry: Codable {
        var sensitivity: Double?
        var regions: [RegionEntry]
        var manualCuts: [TimeEntry]
        var ignoredCuts: [TimeEntry]

        init(_ edits: SceneEdits) {
            sensitivity = edits.sensitivity
            regions = edits.regions.map { RegionEntry(id: $0.id, start: TimeEntry($0.start), end: TimeEntry($0.end), value: $0.value) }
            manualCuts = edits.manualCuts.map(TimeEntry.init)
            ignoredCuts = edits.ignoredCuts.map(TimeEntry.init)
        }

        var edits: SceneEdits {
            SceneEdits(
                sensitivity: sensitivity,
                regions: regions.map { SensitivityRegion(id: $0.id, start: $0.start.time, end: $0.end.time, value: $0.value) },
                manualCuts: manualCuts.map(\.time),
                ignoredCuts: ignoredCuts.map(\.time)
            )
        }
    }

    struct BeatEntry: Codable {
        var time: TimeEntry
        var position: Int
        /// Absent unless the person placed or moved the beat.
        var pinned: Bool?
        /// Absent unless a fill snapped the pinned beat off where it was put.
        var heard: TimeEntry?
        /// Absent unless the person undid the beat's snap.
        var unsnapped: Bool?

        init(_ beat: MappedBeat) {
            time = TimeEntry(beat.time)
            position = beat.position
            pinned = beat.isPinned ? true : nil
            heard = beat.heardTime.map(TimeEntry.init)
            unsnapped = beat.snapsToOnset ? nil : true
        }

        var beat: MappedBeat {
            MappedBeat(
                time: time.time, position: position, isPinned: pinned ?? false,
                heardTime: heard?.time, snapsToOnset: !(unsnapped ?? false)
            )
        }
    }

    struct BeatSectionEntry: Codable {
        var id: UUID
        var kind: String
        var start: TimeEntry
        var end: TimeEntry
        var beatsPerMeasure: Int
        /// Absent unless the person set the beats per measure.
        var measureSet: Bool?
        var steadiness: String
        var confirmed: Bool
        var beats: [BeatEntry]

        init(_ section: BeatSection) {
            id = section.id
            kind = section.kind.rawValue
            start = TimeEntry(section.start)
            end = TimeEntry(section.end)
            beatsPerMeasure = section.beatsPerMeasure
            measureSet = section.isMeasureSet ? true : nil
            steadiness = section.steadiness.rawValue
            confirmed = section.isConfirmed
            beats = section.beats.map(BeatEntry.init)
        }

        /// The shape check has already limited the kind and steadiness to
        /// known names.
        var section: BeatSection {
            var section = BeatSection(
                id: id, kind: BeatSection.Kind(rawValue: kind) ?? .none, start: start.time, end: end.time,
                beatsPerMeasure: beatsPerMeasure, isMeasureSet: measureSet ?? false, steadiness: BeatSection.Steadiness(rawValue: steadiness) ?? .click,
                isConfirmed: confirmed,
                beats: beats.map(\.beat)
            )
            section.normalize()
            return section
        }
    }

    struct BeatMapEntry: Codable {
        /// Absent unless the person chose to mark sections.
        var usesSections: Bool?
        var sections: [BeatSectionEntry]

        init(_ map: BeatMap) {
            usesSections = map.usesSections ? true : nil
            sections = map.sections.map(BeatSectionEntry.init)
        }

        /// Whether the app's arithmetic survives its beats' numbers.
        var isInRange: Bool {
            sections.allSatisfy { $0.beats.allSatisfy { $0.position.magnitude <= ProjectStore.farthestBeatPosition.magnitude } }
        }

        var map: BeatMap {
            BeatMap(
                sections: sections.map(\.section).sorted { CMTimeCompare($0.start, $1.start) < 0 },
                usesSections: usesSections ?? false
            )
        }
    }

    /// A keyword on an asset (`ClipKeyword`).
    struct KeywordEntry: Codable {
        struct Span: Codable {
            var start: TimeEntry
            var end: TimeEntry
        }

        var name: String
        /// Absent when it is on the whole asset.
        var ranges: [Span]?

        init(_ keyword: ClipKeyword) {
            name = keyword.name
            ranges = keyword.ranges?.map { Span(start: TimeEntry($0.start), end: TimeEntry($0.end)) }
        }

        /// Puts the keyword on `clip`, where it was saved, tidied as one
        /// typed would be: a hand-edited name or span that isn't one is
        /// left out rather than refusing the file.
        func apply(to clip: inout MediaClip) {
            guard let ranges else {
                clip.addKeyword(name)
                return
            }
            for span in ranges where span.end.time > span.start.time {
                clip.addKeyword(name, to: CMTimeRange(start: span.start.time, end: span.end.time))
            }
        }
    }

    /// Where an asset shows an opening or ending (`CreditsMark`).
    struct CreditsEntry: Codable {
        /// A `CreditsKind`.
        var kind: String
        var sequence: UUID
        var start: TimeEntry
        var end: TimeEntry

        init(_ mark: CreditsMark) {
            kind = mark.kind.rawValue
            sequence = mark.sequence
            start = TimeEntry(mark.range.start)
            end = TimeEntry(mark.range.end)
        }

        /// Nil for a stretch that isn't one, which only a hand edit leaves:
        /// left out rather than refusing the file.
        var mark: CreditsMark? {
            guard let kind = CreditsKind(rawValue: kind), start.time >= .zero, end.time > start.time else { return nil }
            return CreditsMark(kind: kind, sequence: sequence, range: CMTimeRange(start: start.time, end: end.time))
        }
    }

    /// A clip put by in the clip bin (`BinClip`).
    struct BinClipEntry: Codable {
        var id: UUID
        /// The media file it is a stretch of, in the file's original time.
        var asset: UUID
        var start: TimeEntry
        var end: TimeEntry

        init(_ clip: BinClip) {
            id = clip.id
            asset = clip.assetID
            start = TimeEntry(clip.start)
            end = TimeEntry(clip.end)
        }

        var clip: BinClip { BinClip(id: id, assetID: asset, start: start.time, end: end.time) }
    }

    /// A `MediaInfo`, each field absent while unset.
    struct InfoEntry: Codable, Equatable {
        var series: String?
        var season: Int?
        var episode: Int?
        var order: Int?
        /// `MediaInfo.summary`.
        var description: String?

        init(_ info: MediaInfo) {
            series = info.series
            season = info.season
            episode = info.episode
            order = info.order
            description = info.summary
        }

        /// Negative numbers, which the editor can't make, are left out
        /// rather than refusing the file, and blank text is none.
        var info: MediaInfo {
            func valid(_ number: Int?) -> Int? { number.flatMap { $0 >= 0 ? $0 : nil } }
            return MediaInfo(
                series: series, season: valid(season), episode: valid(episode), order: valid(order), summary: description
            )
        }
    }

    struct FrozenFrameEntry: Codable {
        var asset: UUID
        var time: TimeEntry

        init(_ frozen: FrozenFrame) {
            asset = frozen.assetID
            time = TimeEntry(frozen.time)
        }

        var frozen: FrozenFrame { FrozenFrame(assetID: asset, time: time.time) }
    }

    struct AssetEntry: Codable {
        var id: UUID
        var name: String
        /// Relative to the package when the file is inside it, otherwise an
        /// absolute path.
        var path: String
        /// Absent when the person hasn't edited the scene list.
        var sceneEdits: SceneEditsEntry?
        /// Absent until the person beat matches the asset.
        var beatMap: BeatMapEntry?
        /// Where the song is sung; absent until the person corrects what
        /// was found, and empty for one they say isn't sung.
        var sung: [KeywordEntry.Span]?
        /// Absent when the file is aligned with the original.
        var alignmentOffset: TimeEntry?
        /// How long the original file was; absent until the asset is replaced.
        var originalDuration: TimeEntry?
        /// Absent when the asset has never been replaced.
        var previousPaths: [String]?
        /// Absent in files written before replacement existed.
        var fileStamp: FileStamp?
        /// Absent unless the original was forgotten.
        var referenceForgotten: Bool?
        /// Absent unless the asset's scenes are not to be detected.
        var skipsSceneDetection: Bool?
        /// The person's keywords, in name order; absent while it has none.
        var keywords: [KeywordEntry]?
        /// Its openings and endings; absent while none is marked.
        var credits: [CreditsEntry]?
        /// Its season, episode and place in an order; absent while none
        /// is set.
        var info: InfoEntry?
        /// The frame of video a freeze frame's still is; absent for any
        /// other asset, and for freezes made before it was kept.
        var frozenFrom: FrozenFrameEntry?
        /// True for a freeze frame of a whole timeline's picture; absent for
        /// one of a video, which has `frozenFrom`, and any other asset.
        var freezeFrame: Bool?
        /// What the file was when last saved (a `MediaKind` name, its
        /// length, rate, codec, `ProjectColorSpace` name and whether it
        /// has sound), so an asset whose file can't be opened stays in the
        /// project, offline, rather than being dropped. Absent in files
        /// written before this.
        var kind: String?
        var duration: TimeEntry?
        var frameRate: Double?
        var codec: String?
        var colorSpace: String?
        var hasAudio: Bool?
    }

    var formatVersion: Int
    var id: UUID
    var name: String
    var rootTimelineID: UUID
    /// Absent in files written before scene detection; reads as balanced.
    var defaultSensitivity: Double?
    /// Absent while imports are copied into the package (the default).
    var copiesMediaOnImport: Bool?
    /// No longer read: ProRes copies are always made (D14). Still taken,
    /// so a project saved with viewer copies turned on opens.
    var makesViewerCopies: Bool?
    /// Absent while it is the default, half a frame on each side.
    var canvasMargin: Double?
    /// An `AudioCrossfade` name; absent while it is the default S-curve.
    var jointAudioCrossfade: String?
    /// The share of a frame in which a beat goes on that frame (see
    /// `BeatFraming`); absent while it is the default.
    var beatFrameThreshold: Double?
    /// Every keyword in the project, sorted, those on no clip included;
    /// absent while it has none.
    var keywords: [String]?
    /// The clip bin, in the order it was filled; absent while it is empty.
    var clipBin: [BinClipEntry]?
    var assets: [AssetEntry]
    var timelines: [TimelineEntry]
}

struct ProjectFileHeader: Decodable {
    var formatVersion: Int?
}

// MARK: - Shape

extension ProjectFile {
    /// The pieces of the schema that projects and presets share: the effects.
    enum ShapeKit {
        typealias O = JSONObjectShape
        static func object(_ fields: [O.Field], oneOf: [[String]] = []) -> JSONObjectShape {
            JSONObjectShape(fields: fields, oneOf: oneOf)
        }

        /// A song's beat map, in a project or the beat library.
        static let beatMap = JSONShape.object(object([
            .optional("usesSections", .bool),
            .required("sections", .array(.object(object([
                .required("id", .uuid),
                .required("kind", .choice(BeatSection.Kind.allCases.map(\.rawValue), noun: "beat section kind")),
                .required("start", .time), .required("end", .time),
                .required("beatsPerMeasure", .integer), .optional("measureSet", .bool),
                .required("steadiness", .choice(BeatSection.Steadiness.allCases.map(\.rawValue), noun: "steadiness")),
                .required("confirmed", .bool),
                .required("beats", .array(.object(object([
                    .required("time", .time), .required("position", .integer), .optional("pinned", .bool),
                    .optional("heard", .time), .optional("unsnapped", .bool),
                ])))),
            ])))),
        ]))

        static let ease = JSONShape.object(object([.required("influence", .number), .required("speed", .number)]))
        static func keyframe(_ value: JSONShape, extra: [O.Field] = []) -> JSONShape {
            .object(object([
                .required("time", .time), .required("value", value),
                .optional("easeIn", ease), .optional("easeOut", ease), .optional("generatedBy", .uuid), .optional("hold", .bool),
            ] + extra))
        }
        /// A Keyframing effect's setup; only an Expression's has `reads`,
        /// and only Strobe Keys' a `pattern`.
        static func keyframingShape(for kind: EffectKind) -> JSONObjectShape {
            switch kind {
            case .expression: object(keyframingFields + [.optional("reads", .array(ReadEntry.shape))])
            case .strobeKeys: object(keyframingFields + [.optional("pattern", .string)])
            default: keyframing
            }
        }

        static let keyframing = object(keyframingFields)

        static let keyframingFields: [O.Field] = [
            .optional("effect", .uuid), .optional("control", .uuid), .optional("volume", .bool),
            .optional("component", .integer),
            .optional("combine", .choice(KeyframingCombine.allCases.map(\.rawValue), noun: "combine mode")),
            .optional("start", .time), .optional("end", .time),
            .optional("base", property(.numberOrNumbers)), .optional("beatLayer", .uuid),
            .optional("readPrint", .string), .optional("writtenPrint", .string),
            .optional("listensToMix", .bool), .optional("listensToLayer", .uuid), .optional("listensToClip", .uuid),
        ]
        static func property(_ value: JSONShape) -> JSONShape {
            .object(object([.optional("value", value), .optional("keyframes", .array(keyframe(value)))], oneOf: [["value", "keyframes"]]))
        }

        static func control(_ kind: ControlKind) -> JSONObjectShape {
            let count = kind.defaultValues.count
            let value: JSONShape = switch kind {
            case .mode: .choice(BlendMode.allCases.map(\.rawValue), noun: "blend mode")
            case .matteMode: .choice(MatteMode.allCases.map(\.rawValue), noun: "matte mode")
            case _ where kind.isChoice: .choice(kind.choiceOptions.map(\.id), noun: kind.name.lowercased())
            // A curve's points, as many as it has.
            case _ where kind.isCurve: .numbers(count: nil)
            // A path's vertices, six numbers each.
            case _ where kind.isPath: .array(.numbers(count: FreePath.numbersPerVertex))
            // A color's four numbers, or a gradient's points and stops.
            case _ where kind.takesGradient: .numbers(count: nil)
            default: count > 1 ? .numbers(count: count) : .number
            }
            var fields: [O.Field] = [
                .required("id", .uuid), .required("kind", .string), .optional("enabled", .bool),
            ]
            if kind.isChoice {
                fields.append(.required("value", value))
            } else {
                let extra: [O.Field] = kind.isPath ? [.optional("points", .array(.uuid))] : []
                fields += [.optional("value", value), .optional("keyframes", .array(keyframe(value, extra: extra)))]
            }
            if kind.isLinkable { fields.append(.optional("linked", .bool)) }
            if kind == .cornerRadius { fields.append(.optional("squircle", .bool)) }
            if kind.isPath {
                fields += [.optional("closed", .bool), .optional("points", .array(.uuid)), .optional("joins", .array(.object(JoinEntry.shape)))]
            }
            if ControlEntry.isHeld(kind) { fields.append(.optional("holds", .array(.object(HoldEntry.shape)))) }
            if kind.takesGradient { fields.append(.optional("paint", .object(PaintEntry.shape))) }
            return object(fields, oneOf: kind.isChoice ? [] : [["value", "keyframes"]])
        }

        static func effect(_ kind: EffectKind, extra: [O.Field]) -> JSONObjectShape {
            var fields: [O.Field] = [
                .required("id", .uuid), .required("kind", .string), .optional("name", .string), .optional("enabled", .bool),
            ]
            if kind == .transform { fields.append(.optional("movesAnchor", .bool)) }
            if kind.readsAgainst { fields.append(.optional("against", .uuid)) }
            if kind.takesInput {
                fields.append(.optional("input", .object(object([
                    .optional("asset", .uuid), .optional("timeline", .uuid),
                    .optional("offset", .time), .optional("loops", .bool),
                ], oneOf: [["asset", "timeline"]]))))
            }
            if kind.isKeyframing { fields.append(.optional("keyframing", .object(keyframingShape(for: kind)))) }
            if kind == .expression { fields.append(.optional("expression", .string)) }
            if kind == .svg { fields.append(.optional("vector", VectorEntry.shape)) }
            if kind == .subjectMask { fields.append(.optional("subjectFixes", .array(SubjectFixEntry.shape))) }
            if kind.canBeMaskPart { fields.append(.optional("part", MaskPartEntry.shape)) }
            if EffectKind.combinableShapes.contains(kind) { fields.append(.optional("shapeGroup", ShapeGroupEntry.shape)) }
            if kind == .waveform { fields += [.optional("listensToLayer", .uuid), .optional("listensToClip", .uuid)] }
            if kind == .text {
                fields.append(.optional("text", .object(object([
                    .required("string", .string), .required("font", .string), .optional("runs", .array(TextRunEntry.shape)),
                    .optional("variations", .array(.object(object([.required("axis", .string), .required("value", property(.number))])))),
                ]))))
            }
            fields += extra
            var controls = Dictionary(uniqueKeysWithValues: kind.controlKinds.map { ($0.savedName, control($0)) })
            if kind == .equalizer {
                // The controls it had before bands, which load as bands.
                let legacy = object([
                    .required("id", .uuid), .required("kind", .string), .optional("enabled", .bool),
                    .optional("value", .number), .optional("keyframes", .array(keyframe(.number))),
                ], oneOf: [["value", "keyframes"]])
                for name in Equalizer.legacyNames { controls[name] = legacy }
            }
            if kind.definition.package != nil {
                // Any control, and any value, checked only for being one:
                // reading fits them to the package as it now is
                // (`Effect.fitToPackage`), since a control the package no
                // longer lists, or a value of another size or kind, is just
                // what changing the package leaves. What no change to a
                // package explains, as an unknown key or keyframes that
                // aren't a list, is still refused with where it is.
                let saved = object([
                    .required("id", .uuid), .required("kind", .string), .optional("enabled", .bool), .optional("linked", .bool),
                    .optional("squircle", .bool), .optional("value", .any), .optional("keyframes", .array(keyframe(.any))),
                ], oneOf: [["value", "keyframes"]])
                fields.append(.required("controls", .array(.object(saved))))
            } else {
                fields.append(.required("controls", .array(.tagged(key: "kind", noun: "control kind", controls))))
            }
            return object(fields)
        }

        /// The shape of a list of effects, with `extra` fields allowed on
        /// each (a project's effects may have paste changes, a preset's
        /// may say what was left behind). With `allowingMissing`, as a
        /// picture's effects are, a kind with a dot that isn't installed is
        /// a package's, kept as it is: only its ID, name and whether it is
        /// on are checked.
        static func effects(extra: [O.Field], allowingMissing: Bool = false) -> JSONShape {
            let byKind = Dictionary(uniqueKeysWithValues: EffectKind.all.map { ($0.rawValue, effect($0, extra: extra)) })
            guard allowingMissing else { return .array(.tagged(key: "kind", noun: "effect kind", byKind)) }
            let missing = JSONObjectShape(
                fields: [.required("id", .uuid), .required("kind", .string), .optional("name", .string), .optional("enabled", .bool)],
                allowsOtherKeys: true
            )
            let others = JSONOtherTags(accepts: { $0.contains(".") }, shape: missing)
            return .array(.taggedOr(key: "kind", noun: "effect kind", byKind, others: others))
        }
    }

    /// What a project file may contain. Loading checks a file against this
    /// before decoding it, so every key and value is one the app knows.
    /// Made at each load, since the effect kinds it knows are the
    /// registry's.
    static var shape: JSONShape {
        typealias O = JSONObjectShape
        func object(_ fields: [O.Field], oneOf: [[String]] = []) -> JSONObjectShape { ShapeKit.object(fields, oneOf: oneOf) }
        func keyframe(_ value: JSONShape) -> JSONShape { ShapeKit.keyframe(value) }
        func property(_ value: JSONShape) -> JSONShape { ShapeKit.property(value) }
        let pasteChanges: [O.Field] = [.optional("pasteChanges", .array(.object(object([
            .required("kind", .choice(PasteChange.Kind.allCases.map(\.rawValue), noun: "paste change")),
            .required("detail", .string), .optional("count", .integer),
        ]))))]
        // Package effects are all pictures', so only a picture's stack can
        // hold one that isn't installed.
        let effects = ShapeKit.effects(extra: pasteChanges, allowingMissing: true)
        let audioEffects = ShapeKit.effects(extra: pasteChanges)

        let curvePoint = JSONShape.object(object([
            .required("time", .number), .required("value", .number),
            .optional("in", .numbers(count: 2)), .optional("out", .numbers(count: 2)),
        ]))
        let echo = JSONShape.object(object([.required("count", .integer), .required("delay", .time), .required("decay", .number)]))
        let transition = JSONShape.object(object([
            .required("kind", .choice(TransitionKind.savedNames, noun: "transition kind")),
            .required("duration", .time), .optional("curve", .array(curvePoint)), .optional("lead", .time),
            .optional("direction", .choice(TransitionDirection.allCases.map(\.rawValue), noun: "transition direction")),
            .optional("color", .numbers(count: 3)), .optional("center", .numbers(count: 2)),
            .optional("shape", .choice(IrisShape.allCases.map(\.rawValue), noun: "iris shape")),
            .optional("count", .integer),
            .optional("order", .choice(GridOrder.allCases.map(\.rawValue), noun: "grid order")),
            .optional("amount", .number), .optional("matte", .string),
            .optional("zoomMotion", .choice(ZoomMotion.allCases.map(\.rawValue), noun: "zoom motion")),
            .optional("fringing", .number), .optional("bulge", .number),
            .optional("fill", .choice(TransitionFill.allCases.map(\.rawValue), noun: "transition fill")),
            .optional("secondColor", .numbers(count: 3)),
            .optional("gradient", .choice(GradientRun.allCases.map(\.rawValue), noun: "gradient run")),
            .optional("settings", .object(object(TransitionNumber.allCases.map { .optional($0.rawValue, .number) }))),
            .optional("audioCrossfade", .choice(AudioCrossfade.allCases.map(\.rawValue), noun: "audio crossfade")),
        ]))
        let music = JSONShape.object(object([
            .required("song", .uuid), .required("asset", .uuid), .required("time", .time), .optional("frame", .time),
        ]))
        let clip = JSONShape.object(object([
            .required("id", .uuid),
            .required("source", .tagged(key: "kind", noun: "source kind", [
                "media": object([.required("kind", .string), .required("id", .uuid)]),
                "timeline": object([.required("kind", .string), .required("id", .uuid)]),
                "adjustment": object([.required("kind", .string)]),
                "graphic": object([.required("kind", .string)]),
            ])),
            .required("startOffset", .time), .required("trimStart", .time), .required("trimEnd", .time),
            .required("autoMatteEnabled", .bool),
            .optional("streams", .choice(["video", "audio"], noun: "stream")),
            .optional("transitionIn", transition), .optional("transitionOut", transition),
            .optional("anchorPoint", property(.numbers(count: 2))),
            .optional("effects", effects), .optional("audioEffects", audioEffects),
            .optional("volume", property(.number)),
            .optional("pan", property(.number)),
            .optional("passThrough", .bool),
            .optional("page", .integer),
            .optional("afterItsEnd", .choice(AfterItsEnd.allCases.map(\.rawValue), noun: "setting for after a clip's end")),
            .optional("loop", .object(object([.required("start", .time), .required("length", .time)]))),
            .optional("reach", .uuid),
            .optional("enabled", .bool),
            .optional("soundMuted", .bool),
            .optional("music", music),
            .optional("followsMusic", .bool),
            .optional("color", .color), .optional("markers", MarkerEntry.shape),
            .optional("copyOf", .uuid), .optional("splitFrom", .uuid),
            .optional("time", .object(object([
                .optional("speed", property(.number)),
                .optional("frameBlending", .choice(["blend", "opticalFlow"], noun: "frame blending")),
                .optional("echo", echo),
                .optional("sound", .choice(["changePitch", "mute"], noun: "sound mode")),
                .optional("design", .object(object([
                    .required("points", .array(.object(object([
                        .required("source", .time), .optional("kind", .choice(["hit", "marker", "pace"], noun: "point kind")),
                        .optional("locked", .bool),
                        .optional("pace", .number), .optional("easeIn", ShapeKit.ease), .optional("easeOut", ShapeKit.ease), .optional("smooth", .bool),
                    ])))),
                    .optional("startEase", ShapeKit.ease), .optional("endEase", ShapeKit.ease),
                    .required("speed", property(.number)),
                ]))),
            ]))),
            .optional("shutter", .object(object([
                .optional("motionBlur", .object(object([.required("angle", .number), .required("samples", .integer)]))),
                .optional("trails", echo),
            ]))),
        ]))
        let layer = JSONShape.object(object([
            .required("id", .uuid), .optional("customName", .string),
            .required("kind", .choice(LayerKind.allCases.map(\.rawValue), noun: "layer kind")),
            .required("clips", .array(clip)), .optional("volume", property(.number)), .optional("pan", property(.number)),
            .optional("audioEffects", audioEffects),
            .optional("adjustment", .bool), .optional("reach", .uuid), .optional("hidden", .bool),
            .optional("mask", .object(object([
                .optional("layer", .uuid), .required("mode", .choice(MatteMode.allCases.map(\.rawValue), noun: "mask mode")),
            ]))),
            .optional("showsAsMask", .bool),
            .optional("cellReach", .choice(CellReach.allCases.map(\.rawValue), noun: "setting for a layer at its cell's edge")),
            .optional("keepsColors", .bool), .optional("holdsStill", .bool),
        ]))
        let timeline = JSONShape.object(object([
            .required("id", .uuid), .required("name", .string),
            .required("width", .number), .required("height", .number), .required("frameRate", .number),
            .required("colorSpace", .choice(ProjectColorSpace.allCases.map(\.rawValue), noun: "color space")),
            .required("layers", .array(layer)),
            .optional("sections", .array(.object(object([
                .required("id", .uuid), .required("name", .string), .required("start", .time), .required("end", .time),
                .optional("color", .color), .optional("markers", MarkerEntry.shape),
                .optional("followsMusic", .bool), .optional("music", music),
            ])))),
            .optional("previewBackground", .numbers(count: 3)), .optional("dithers", .bool),
            .optional("guides", .array(.object(object([
                .required("id", .uuid), .required("axis", .choice(TimelineGuide.Axis.allCases.map(\.rawValue), noun: "guide direction")),
                .required("position", .number),
            ])))),
            .optional("markers", MarkerEntry.shape),
            .optional("pattern", .object(object([
                .required("layout", .choice(PatternLayout.allCases.map(\.rawValue), noun: "pattern layout")),
                .required("cell", .tagged(key: "kind", noun: "pattern cell", [
                    EffectKind.patternCell.rawValue: ShapeKit.effect(.patternCell, extra: pasteChanges),
                ])),
                .optional("ripples", .array(.tagged(key: "kind", noun: "pattern ripple", [
                    EffectKind.patternRipple.rawValue: ShapeKit.effect(.patternRipple, extra: pasteChanges),
                ]))),
                .optional("length", .time),
            ]))),
        ]))
        let sceneEdits = JSONShape.object(object([
            .optional("sensitivity", .number),
            .required("regions", .array(.object(object([
                .required("id", .uuid), .required("start", .time), .required("end", .time), .required("value", .number),
            ])))),
            .required("manualCuts", .array(.time)),
            .required("ignoredCuts", .array(.time)),
        ]))
        let asset = JSONShape.object(object([
            .required("id", .uuid), .required("name", .string), .required("path", .string),
            .optional("sceneEdits", sceneEdits), .optional("beatMap", ShapeKit.beatMap),
            .optional("sung", .array(.object(object([.required("start", .time), .required("end", .time)])))),
            .optional("alignmentOffset", .time), .optional("originalDuration", .time),
            .optional("previousPaths", .array(.string)),
            .optional("fileStamp", .object(object([.required("byteCount", .integer), .optional("modified", .number)]))),
            .optional("referenceForgotten", .bool),
            .optional("skipsSceneDetection", .bool),
            .optional("frozenFrom", .object(object([.required("asset", .uuid), .required("time", .time)]))),
            .optional("freezeFrame", .bool),
            .optional("keywords", .array(.object(object([
                .required("name", .string),
                .optional("ranges", .array(.object(object([.required("start", .time), .required("end", .time)])))),
            ])))),
            .optional("credits", .array(.object(object([
                .required("kind", .choice(CreditsKind.allCases.map(\.rawValue), noun: "kind of credits")),
                .required("sequence", .uuid), .required("start", .time), .required("end", .time),
            ])))),
            .optional("info", .object(object([
                .optional("series", .string), .optional("season", .integer), .optional("episode", .integer),
                .optional("order", .integer), .optional("description", .string),
            ]))),
            .optional("kind", .choice(MediaKind.allCases.map(\.rawValue), noun: "media kind")), .optional("duration", .time),
            .optional("frameRate", .number), .optional("codec", .string),
            .optional("colorSpace", .choice(ProjectColorSpace.allCases.map(\.rawValue), noun: "color space")),
            .optional("hasAudio", .bool),
        ]))
        return .object(object([
            .required("formatVersion", .integer), .required("id", .uuid), .required("name", .string),
            .required("rootTimelineID", .uuid), .optional("defaultSensitivity", .number),
            .optional("copiesMediaOnImport", .bool), .optional("makesViewerCopies", .bool), .optional("canvasMargin", .number),
            .optional("jointAudioCrossfade", .choice(AudioCrossfade.allCases.map(\.rawValue), noun: "audio crossfade")),
            .optional("beatFrameThreshold", .number), .optional("keywords", .array(.string)),
            .optional("clipBin", .array(.object(object([
                .required("id", .uuid), .required("asset", .uuid), .required("start", .time), .required("end", .time),
            ])))),
            .required("assets", .array(asset)), .required("timelines", .array(timeline)),
        ]))
    }
}
