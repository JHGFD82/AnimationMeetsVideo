import Foundation

/// Steadies a shot's mattes, which the engine makes a frame at a time
/// (docs/subject-mask.md, "Steadying"). Drawn footage holds each drawing
/// for several frames, and a matte made for each of them on its own came
/// out a little different every time, so parts of the subject came and
/// went while nothing moved.
///
/// So each pixel is followed through the frames it stays the same in,
/// it and all round it, from one frame to the next. Within one drawing
/// (`SubjectMaskMaker.Drawings`), such a run of frames shares the side
/// most of them put the pixel on. A run that goes on from the drawing
/// before keeps the side it had there, if that drawing was as sure as
/// this one (`rank`): one repaired from colors doesn't overrule Vision.
/// Where the picture changes (a mouth that moves while the rest holds),
/// the run ends and the frame has its own. A drawing the person fixed
/// is voted on alone, so their fix isn't undone by what came before.
/// Last, flecks left where neighbors were voted on apart are cleared
/// (`clearSpecks`).
///
/// Frames are added in order. A drawing's frames come out together, once
/// the next drawing starts or at `finish`.
struct SubjectSteadying {
    /// A drawing's frames, steadied.
    struct Steadied {
        /// The frames, as they were added.
        var frames: [Int]
        /// Their mattes, in the same order.
        var mattes: [SubjectMatte]
        /// The drawing's: fixed if any frame was, otherwise the one most of
        /// its frames came by, the less sure one on a tie.
        var outcome: SubjectMasker.Outcome
    }

    /// How much a pixel may change in any channel, it and every pixel
    /// round it, and still be the same picture: more than ProRes's and
    /// H.264's noise on flat color, less than a line or a shade moving.
    static let still = 10
    /// How far round a pixel must be still too, for a frame 1080 high.
    static let reach = 2

    private var drawing: Int?
    private var frames: [Int] = []
    private var own: [SubjectMatte] = []
    private var outcomes: [SubjectMasker.Outcome] = []
    /// For each frame, where it is the same as the frame before; for the
    /// drawing's first, as the drawing before's last.
    private var stillness: [[Bool]] = []
    /// The frame added last: its matte as it came out and its picture.
    private var last: (matte: SubjectMatte?, picture: SubjectPicture)?
    /// How the drawing before came by its mattes.
    private var lastOutcome: SubjectMasker.Outcome?

    /// Adds frame `id`, which shows drawing `drawing`, with the engine's
    /// matte of it. Returns the drawing before, steadied, when this one
    /// starts a new drawing.
    mutating func add(_ id: Int, drawing: Int, frame: SubjectMasker.Frame, picture: SubjectPicture) -> Steadied? {
        let matte = frame.matte
        let fits = matte.width == picture.width && matte.height == picture.height
        var done: Steadied?
        if self.drawing != drawing || own.first.map({ $0.width != matte.width || $0.height != matte.height }) ?? false {
            done = finish()
            self.drawing = drawing
        }
        var still: [Bool]
        if fits, let last, last.picture.width == picture.width, last.picture.height == picture.height {
            still = Self.stillness(between: last.picture, and: picture)
        } else {
            still = Array(repeating: false, count: matte.values.count)
        }
        frames.append(id)
        own.append(matte)
        outcomes.append(frame.outcome)
        stillness.append(still)
        last = (last?.matte, picture)
        return done
    }

    /// The drawing under way, steadied; nil when there is none.
    mutating func finish() -> Steadied? {
        guard !frames.isEmpty, let picture = last?.picture else { return nil }
        let outcome = Self.outcome(of: outcomes)
        // The side each pixel had at the end of the drawing before, for
        // runs going on from it.
        let sureEnough = outcome != .fixed && lastOutcome.map { Self.rank($0) >= Self.rank(outcome) } == true
        let carried = !sureEnough ? nil : last?.matte.flatMap { $0.values.count == own[0].values.count ? $0.values : nil }
        var mattes = own
        let count = mattes.count, pixels = mattes[0].values.count
        for pixel in 0..<pixels {
            var start = 0
            while start < count {
                var end = start + 1
                while end < count, stillness[end][pixel] { end += 1 }
                let side: UInt8
                if start == 0, let carried, stillness[0][pixel] {
                    side = carried[pixel]
                } else {
                    var votes = 0
                    for frame in start..<end where own[frame].values[pixel] > 127 { votes += 1 }
                    side = 2 * votes >= end - start ? 255 : 0
                }
                for frame in start..<end { mattes[frame].values[pixel] = side }
                start = end
            }
        }
        for frame in mattes.indices { Self.clearSpecks(in: &mattes[frame]) }
        let steadied = Steadied(frames: frames, mattes: mattes, outcome: outcome)
        last = (mattes[count - 1], picture)
        lastOutcome = outcome
        drawing = nil
        frames = []
        own = []
        outcomes = []
        stillness = []
        return steadied
    }

    /// How big a speck is cleared, for a frame 1080 high: pixels voted on
    /// alone split where the grain makes their runs end at different
    /// frames, which leaves a fleck of the other side.
    static let speck = 8

    /// Turns each area of either side smaller than `speck` square over to
    /// the side round it.
    static func clearSpecks(in matte: inout SubjectMatte) {
        var labels = matte.values.map { $0 > 127 ? InkSnap.subject : InkSnap.background }
        let side = SubjectMatte.scaled(speck, height: matte.height)
        Regions.forget(smallerThan: side * side, in: &labels, width: matte.width, height: matte.height)
        for i in labels.indices where labels[i] == InkSnap.unknown { matte.values[i] = matte.values[i] > 127 ? 0 : 255 }
    }

    /// Whether each pixel is the same in `a` and `b`, it and all round it.
    static func stillness(between a: SubjectPicture, and b: SubjectPicture) -> [Bool] {
        precondition(a.width == b.width && a.height == b.height)
        var change = [UInt8](repeating: 0, count: a.width * a.height)
        a.pixels.withUnsafeBufferPointer { a in
            b.pixels.withUnsafeBufferPointer { b in
                change.withUnsafeMutableBufferPointer { change in
                    for i in 0..<change.count {
                        let p = i * 4
                        let most = max(abs(Int(a[p]) - Int(b[p])), abs(Int(a[p + 1]) - Int(b[p + 1])), abs(Int(a[p + 2]) - Int(b[p + 2])))
                        change[i] = UInt8(min(most, 255))
                    }
                }
            }
        }
        let around = PlaneFilter.highest(change, width: a.width, height: a.height, reach: max(1, a.scaled(reach)))
        return around.map { Int($0) < still }
    }

    /// How sure an outcome is: a drawing's side carries only into one no
    /// surer.
    static func rank(_ outcome: SubjectMasker.Outcome) -> Int {
        switch outcome {
        case .unsure: 0
        case .repaired: 1
        case .agreed: 2
        case .fixed: 3
        }
    }

    private static func outcome(of outcomes: [SubjectMasker.Outcome]) -> SubjectMasker.Outcome {
        if outcomes.contains(.fixed) { return .fixed }
        // Least sure first, so a tie goes to it.
        let order: [SubjectMasker.Outcome] = [.unsure, .repaired, .agreed]
        var best = order[0], most = -1
        for outcome in order {
            let count = outcomes.filter { $0 == outcome }.count
            if count > most { (best, most) = (outcome, count) }
        }
        return best
    }
}
