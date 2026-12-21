import CoreMedia
import Foundation
import Observation

/// What the Trace tool has found so far (see docs/mask-designer.md,
/// "Tracing an outline"), shared by the viewer's canvas and its rail. The
/// work is done off the main actor, the newest drag first; what it finds is
/// kept here, in the pixels of the picture that reaches the mask, until it
/// is taken into the project or dropped.
@MainActor @Observable
final class TraceModel {
    /// An outline waiting to be taken.
    struct Proposal: Equatable {
        /// What was traced, or for an outline found by itself, all of it.
        var traced: [CGPoint]
        /// The rest of the way round, found by the app.
        var rest: [CGPoint] = []
        /// How much of it lies on lines.
        var onLine: Double
        /// The moment, of the timeline, it is for.
        var time: CMTime
        /// The source time of the drawing it was carried from.
        var from: CMTime?

        var outline: [CGPoint] { traced + rest }
        /// Carried from another drawing, and enough of it on lines.
        var isSure: Bool { onLine >= OutlineCarrying.sure }
    }

    /// What the rail asks of the canvas, which has the project.
    enum Request: Equatable { case take, takeAndGoOn, next, snap }

    var proposal: Proposal?
    /// The line under the drag so far.
    private(set) var live: [CGPoint] = []
    private(set) var isWorking = false
    var request: Request?

    @ObservationIgnored private var picture: MaskPicture?
    /// The lines of the last few moments asked for.
    @ObservationIgnored private var lines: [(time: CMTime, width: Double, trace: InkTrace)] = []
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var waiting: (drag: [CGPoint], time: CMTime, reach: Double)?
    /// Bumped by `drop`, so what an older drag finds is let go.
    @ObservationIgnored private var generation = 0

    /// The picture traced is the one that reaches `aim`'s mask.
    private func turn(to aim: TraceTool.Aim, timelineID: UUID) {
        guard let next = MaskPicture(before: aim.target.effectID, ofClip: aim.target.clipID, in: timelineID, of: aim.project) else {
            picture = nil
            return
        }
        guard next.key != picture?.key || next.timelineID != picture?.timelineID else { return }
        picture = next
        lines = []
    }

    /// Reads the picture and its lines at `time` before they are wanted.
    func prepare(_ aim: TraceTool.Aim, timelineID: UUID, at time: CMTime) async {
        turn(to: aim, timelineID: timelineID)
        _ = await trace(at: time)
    }

    private func trace(at time: CMTime) async -> InkTrace? {
        let width = Self.lineWidth
        if let known = lines.first(where: { $0.time == time && $0.width == width }) { return known.trace }
        guard let picture, let image = await picture.image(at: time) else { return nil }
        return await keep(image, at: time, of: picture)
    }

    private func keep(_ image: SubjectPicture, at time: CMTime, of source: MaskPicture) async -> InkTrace {
        let width = Self.lineWidth
        let made = await Task.detached(priority: .userInitiated) { InkTrace(image, lineWidth: width) }.value
        if source === picture, !lines.contains(where: { $0.time == time && $0.width == width }) {
            lines.append((time, width, made))
            if lines.count > 3 { lines.removeFirst() }
        }
        return made
    }

    static var lineWidth: Double { UserDefaults.standard.object(forKey: Preferences.traceLineWidth) as? Double ?? InkTrace.defaultLineWidth }

    // MARK: Drags

    /// The drag so far: its line is found as it goes, the newest drag
    /// alone.
    func follow(_ drag: [CGPoint], aim: TraceTool.Aim, timelineID: UUID, at time: CMTime, reach: Double) {
        turn(to: aim, timelineID: timelineID)
        waiting = (drag, time, reach)
        guard following == nil else { return }
        let mine = generation
        following = Task { [weak self] in
            while let self, self.generation == mine, let next = self.waiting {
                self.waiting = nil
                guard let trace = await self.trace(at: next.time) else { break }
                let found = await Task.detached(priority: .userInitiated) { trace.path(along: next.drag, reach: next.reach) }.value
                guard self.generation == mine else { return }
                self.live = found.map(Self.points) ?? []
            }
            if let self, self.generation == mine { self.following = nil }
        }
    }

    /// The outline a finished drag gives: `closed`, a loop to take at once
    /// (`onLoop`); open, a proposal with the rest of the way found.
    func finish(
        _ drag: [CGPoint], closed: Bool, aim: TraceTool.Aim, timelineID: UUID, at time: CMTime, reach: Double, from earlier: CMTime? = nil,
        onLoop: @escaping (FreePath) -> Void, onNothing: @escaping (String) -> Void
    ) {
        turn(to: aim, timelineID: timelineID)
        run {
            guard let trace = await self.trace(at: time) else { return { onNothing("The picture here can't be read.") } }
            if closed {
                let edge = Self.edge
                let path = await Task.detached(priority: .userInitiated) {
                    trace.loop(along: drag, reach: reach).flatMap { OutlineFitting.path(around: trace.area(of: $0, edge: edge)) }
                }.value
                guard let path else { return { onNothing("No outline was found there.") } }
                return { onLoop(path) }
            }
            let found = await Task.detached(priority: .userInitiated) { () -> ([CGPoint], [CGPoint], Double)? in
                guard let way = trace.path(along: drag, reach: reach) else { return nil }
                let rest = trace.finish(way) ?? []
                return (Self.points(way), Self.points(rest), trace.share(of: way + rest))
            }.value
            guard let found else { return { onNothing("Drag along an outline to trace it.") } }
            return { self.proposal = Proposal(traced: found.0, rest: found.1, onLine: found.2, time: time, from: earlier) }
        }
    }

    /// The proposal as a path to keep: its loop followed once more, whole.
    func take(_ proposal: Proposal, reach: Double, onLoop: @escaping (FreePath) -> Void, onNothing: @escaping (String) -> Void) {
        run {
            guard let trace = await self.trace(at: proposal.time) else { return { onNothing("The picture here can't be read.") } }
            let edge = Self.edge
            let path = await Task.detached(priority: .userInitiated) {
                trace.loop(along: proposal.outline, reach: min(reach, 8)).flatMap { OutlineFitting.path(around: trace.area(of: $0, edge: edge)) }
            }.value
            guard let path else { return { onNothing("No outline was found there.") } }
            return { onLoop(path) }
        }
    }

    // MARK: The next drawing

    /// Finds `outline`, the mask's at `time`, on the next drawing, and
    /// proposes it there: `onFound` is given that drawing's time.
    func carry(
        _ outline: FreePath, aim: TraceTool.Aim, timelineID: UUID, at time: CMTime, frame: CMTime, before end: CMTime, reach: Double,
        onFound: @escaping (CMTime) -> Void, onNothing: @escaping (String) -> Void
    ) {
        turn(to: aim, timelineID: timelineID)
        let earlier = aim.located.sourceTime
        run {
            guard let picture = self.picture else { return { onNothing("The picture here can't be read.") } }
            guard let next = await picture.nextDrawing(after: time, frame: frame, before: end) else {
                return { onNothing("There is no other drawing in the clip after this one.") }
            }
            let trace = await self.keep(next.picture, at: next.time, of: picture)
            let points = TraceTool.points(along: outline)
            let found = await Task.detached(priority: .userInitiated) { () -> InkTrace.Loop? in
                let inside = SubjectMatte(
                    width: trace.width, height: trace.height, values: InkTrace.filled(trace.pixels(points), width: trace.width, height: trace.height)
                )
                let moved = OutlineCarrying.carried(points, inside: inside, from: next.from, to: next.picture)
                return trace.loop(along: moved, reach: reach)
            }.value
            guard let found else { return { onNothing("The outline wasn't found on the next drawing.") } }
            return {
                self.proposal = Proposal(traced: [], rest: Self.points(found.points), onLine: found.onLine, time: next.time, from: earlier)
                onFound(next.time)
            }
        }
    }

    // MARK: Running

    /// Runs `find`, then what it gives on the main actor, unless something
    /// newer was asked for or it was dropped.
    private func run(_ find: @escaping () async -> () -> Void) {
        work?.cancel()
        generation += 1
        let mine = generation
        following = nil
        waiting = nil
        isWorking = true
        work = Task { [weak self] in
            let finish = await find()
            guard let self, self.generation == mine else { return }
            self.isWorking = false
            self.live = []
            finish()
        }
    }

    /// Lets go of what was found and what is being looked for.
    func drop() {
        work?.cancel()
        generation += 1
        following = nil
        waiting = nil
        if isWorking { isWorking = false }
        if !live.isEmpty { live = [] }
        if proposal != nil { proposal = nil }
    }

    /// Waits for what is being looked for.
    func settle() async {
        await work?.value
        await following?.value
    }

    static var edge: InkTrace.Edge {
        UserDefaults.standard.string(forKey: Preferences.traceEdge).flatMap(InkTrace.Edge.init(rawValue:)) ?? .withLine
    }

    nonisolated private static func points(_ pixels: [SIMD2<Int32>]) -> [CGPoint] {
        pixels.map { CGPoint(x: Double($0.x) + 0.5, y: Double($0.y) + 0.5) }
    }
}
