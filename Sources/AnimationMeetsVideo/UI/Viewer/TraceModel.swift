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

    /// The ProRes copies the picture is read from, as they are now.
    @ObservationIgnored var copies: () -> ViewerCopyIndex? = { nil }
    @ObservationIgnored private var picture: MaskPicture?
    /// The lines of the last few moments asked for.
    @ObservationIgnored private var lines: [(time: CMTime, tuning: InkTrace.Tuning, trace: InkTrace)] = []
    /// The picture last read, which another sensitivity reads again.
    @ObservationIgnored private var read: (time: CMTime, image: SubjectPicture)?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var waiting: (drag: [CGPoint], time: CMTime, reach: Double)?
    /// How far the drag's line has been followed, gone on from as it
    /// grows: for the lines of one moment, tuned one way.
    @ObservationIgnored private var followed: (time: CMTime, tuning: InkTrace.Tuning, state: InkTrace.Following)?
    /// Bumped by `drop`, so what an older drag finds is let go.
    @ObservationIgnored private var generation = 0

    /// The picture traced is the one that reaches `aim`'s mask.
    private func turn(to aim: TraceTool.Aim, timelineID: UUID) {
        guard let next = MaskPicture(before: aim.target.effectID, ofClip: aim.target.clipID, in: timelineID, of: aim.project, copies: copies()) else {
            picture = nil
            return
        }
        if let picture, picture.matches(next) { return }
        picture = next
        lines = []
        read = nil
        followed = nil
    }

    /// Reads the picture and its lines at `time` before they are wanted.
    func prepare(_ aim: TraceTool.Aim, timelineID: UUID, at time: CMTime) async {
        turn(to: aim, timelineID: timelineID)
        _ = await trace(at: time)
    }

    private func trace(at time: CMTime) async -> InkTrace? {
        let tuning = Self.tuning
        if let known = lines.first(where: { $0.time == time && $0.tuning == tuning }) { return known.trace }
        guard let picture else { return nil }
        if let read, read.time == time { return await keep(read.image, at: time, of: picture) }
        guard let image = await picture.image(at: time) else { return nil }
        return await keep(image, at: time, of: picture)
    }

    private func keep(_ image: SubjectPicture, at time: CMTime, of source: MaskPicture) async -> InkTrace {
        let tuning = Self.tuning
        if source === picture { read = (time, image) }
        let made = await Task.detached(priority: .userInitiated) { InkTrace(image, tuning: tuning) }.value
        if source === picture, !lines.contains(where: { $0.time == time && $0.tuning == tuning }) {
            lines.append((time, tuning, made))
            if lines.count > 3 { lines.removeFirst() }
        }
        return made
    }

    /// The brush's reach at `point` in the picture, the pointer going on
    /// `heading` (`InkTrace.reach(at:heading:most:)`), by the lines of
    /// `time` once they have been read; `most` before then.
    func reach(at point: CGPoint, heading: CGVector?, at time: CMTime, most: Double) -> Double {
        let tuning = Self.tuning
        guard let known = lines.first(where: { $0.time == time && $0.tuning == tuning }) else { return most }
        return known.trace.reach(at: point, heading: heading, most: most)
    }

    /// Where a click at `point` would put its point, once the lines of
    /// `time` have been read.
    func landing(of point: CGPoint, at time: CMTime, snap: Double) -> CGPoint? {
        let tuning = Self.tuning
        return lines.first { $0.time == time && $0.tuning == tuning }?.trace.fixed(near: point, reach: snap)
    }

    static var tuning: InkTrace.Tuning {
        let kept = UserDefaults.standard
        return InkTrace.Tuning(
            lineWidth: kept.object(forKey: Preferences.traceLineWidth) as? Double ?? InkTrace.defaultLineWidth,
            sensitivity: kept.object(forKey: Preferences.traceSensitivity) as? Double ?? InkTrace.defaultSensitivity
        )
    }

    // MARK: Showing the lines

    /// Shown over the picture until turned off again.
    var showsLines = false
    /// The sensitivity is being dragged, which shows them meanwhile.
    var isTuning = false
    /// The lines of a moment as a picture of the picture's size: what
    /// counts as one, opaque, and nothing else.
    private(set) var shownLines: (time: CMTime, image: CGImage)?

    /// Finds the lines at `time` as they count now, to be shown.
    func showLines(_ aim: TraceTool.Aim, timelineID: UUID, at time: CMTime) async {
        turn(to: aim, timelineID: timelineID)
        guard let trace = await trace(at: time) else { return }
        let image = await Task.detached(priority: .userInitiated) { trace.linesImage() }.value
        guard !Task.isCancelled, showsLines || isTuning, let image else { return }
        shownLines = (time, image)
    }

    func hideLines() { if shownLines != nil { shownLines = nil } }

    // MARK: Undo

    /// What a click (or Return) changes, as it was before one.
    struct Step: Equatable {
        var clicking: Clicking?
        var proposal: Proposal?
    }

    /// An outline taken into the project, and the steps that led to it:
    /// undoing it there brings them back.
    struct Finished {
        var steps: [Step]
        var time: CMTime
        /// The project with it, which says it is still what undo takes away.
        var project: EditingProject
        var join: MaskCombining?
        var carriedFrom: CMTime?
    }

    /// Before each click so far, the last one last, all at `stepTime`.
    @ObservationIgnored private(set) var past: [Step] = []
    @ObservationIgnored private var future: [Step] = []
    @ObservationIgnored private var stepTime: CMTime?
    @ObservationIgnored private(set) var finished: Finished?
    /// The outline whose taking was undone: redo takes it again.
    @ObservationIgnored private var reopened: Finished?

    private var step: Step {
        var clicking = clicking.flatMap { $0.time == stepTime ? $0 : nil }
        // The line begins again from its last point, wherever the pointer is.
        clicking?.moved = []
        return Step(clicking: clicking, proposal: proposal)
    }

    /// Keeps what there is, before a click at `time` changes it.
    private func remember(at time: CMTime) {
        if stepTime != time { forgetSteps() }
        stepTime = time
        past.append(step)
        future = []
        finished = nil
        reopened = nil
    }

    private func forgetSteps() {
        past = []
        future = []
        stepTime = nil
        finished = nil
        reopened = nil
    }

    func canUndo(at time: CMTime) -> Bool { !past.isEmpty && stepTime == time && !isWorking }
    func canRedo(at time: CMTime) -> Bool { !future.isEmpty && stepTime == time && !isWorking }

    func undo() {
        guard !isWorking, let before = past.popLast() else { return }
        future.append(step)
        show(before)
    }

    func redo() {
        guard !isWorking, let after = future.popLast() else { return }
        past.append(step)
        show(after)
    }

    private func show(_ step: Step) {
        clicking = step.clicking
        proposal = step.proposal
        live = []
    }

    /// The outline of `steps` was taken at `time`, which made `project`.
    func finish(_ steps: [Step], at time: CMTime, project: EditingProject, join: MaskCombining?, carriedFrom: CMTime?) {
        guard !steps.isEmpty else { return }
        finished = Finished(steps: steps, time: time, project: project, join: join, carriedFrom: carriedFrom)
    }

    /// Whether undoing in `project`, at `time`, takes away the outline
    /// last taken, so its clicks are to come back.
    func undoReopens(_ project: EditingProject?, at time: CMTime) -> Bool {
        finished.map { $0.time == time && $0.project == project } ?? false
    }

    /// The outline last taken is gone from the project: it is as it was
    /// before the click that closed it.
    func reopen() -> Finished? {
        guard let finished, let last = finished.steps.last else { return nil }
        drop()
        stepTime = finished.time
        past = finished.steps.dropLast()
        show(last)
        reopened = finished
        return finished
    }

    /// Whether redoing at `time` takes the outline reopened again.
    func redoTakes(at time: CMTime) -> Bool {
        guard let reopened, !isWorking, future.isEmpty else { return false }
        return reopened.time == time && step == reopened.steps.last
    }

    /// The outline reopened is in the project again.
    func retaken() {
        guard let reopened else { return }
        drop()
        finished = reopened
    }

    // MARK: Clicking

    /// An outline being clicked round (see docs/mask-designer.md, "Tracing
    /// an outline"), in the picture's pixels.
    struct Clicking: Equatable {
        /// The moment, of the timeline, it is on.
        var time: CMTime
        /// Points clicks fixed, on the lines nearest them.
        var points: [CGPoint]
        /// `ways[k]` goes from `points[k]` to `points[k + 1]`.
        var ways: [[SIMD2<Int32>]] = []
        /// Where the pointer went since the last point.
        var moved: [CGPoint] = []
        /// Begun on the outline shown, to correct a stretch of it.
        var corrects = false
    }

    private(set) var clicking: Clicking?
    /// The clicks waiting their turn, handled one after another.
    @ObservationIgnored private var clicks: Task<Void, Never>?

    /// What a click does, at `point` in the picture.
    enum Click {
        /// A point: the first, the next, or the first again to close.
        case single
        /// The second of a double-click: the loop closed straight back to
        /// the start from where the first put a point.
        case double
    }

    /// A click at `point`: begins an outline, fixes a point on it, closes
    /// it along the line by the first point (within `closing`) or straight
    /// by a double-click (`onLoop`). A point goes where it is clicked, or
    /// onto a line within `snap` of there: the reach is for the way
    /// between clicks, which is loose, and a click isn't. And with an
    /// outline shown, begun on it and ended there by a double-click, it
    /// corrects the stretch between:
    /// clicks between, however near it, are points of the correction.
    func click(
        _ kind: Click, at point: CGPoint, aim: TraceTool.Aim, timelineID: UUID, at time: CMTime, reach: Double, snap: Double, closing: Double,
        onLoop: @escaping (FreePath, CMTime?) -> Void, onNothing: @escaping (String) -> Void
    ) {
        turn(to: aim, timelineID: timelineID)
        let mine = generation, before = clicks
        clicks = Task { [weak self] in
            await before?.value
            guard let self, self.generation == mine, let trace = await self.trace(at: time) else { return }
            await self.handle(kind, at: point, on: trace, time: time, reach: reach, snap: snap, closing: closing, onLoop: onLoop, onNothing: onNothing)
        }
    }

    private func handle(
        _ kind: Click, at point: CGPoint, on trace: InkTrace, time: CMTime, reach: Double, snap: Double, closing: Double,
        onLoop: @escaping (FreePath, CMTime?) -> Void, onNothing: @escaping (String) -> Void
    ) async {
        let mine = generation
        let shown = proposal.flatMap { $0.time == time ? $0 : nil }
        func onShown(_ at: CGPoint) -> Bool { shown.flatMap { TraceTool.nearest(at, on: $0.outline) }.map { $0.distance <= reach } ?? false }
        guard var now = clicking, now.time == time else {
            remember(at: time)
            clicking = Clicking(time: time, points: [trace.fixed(near: point, reach: snap)], corrects: onShown(point))
            live = []
            return
        }
        guard let last = now.points.last else { return }
        let first = now.points[0], moved = now.moved
        // A loop closes by its first point once it has gone somewhere.
        let closes = kind == .single && !now.ways.isEmpty && !now.corrects && TraceTool.distance(point, first) <= closing
        let target = closes ? first : trace.fixed(near: point, reach: snap)
        if kind == .double {
            // The first click put the point: a correction ends there, and
            // a loop goes straight back.
            remember(at: time)
            if now.corrects { return correct(now, on: trace, time: time, reach: reach, onNothing: onNothing) }
            return close(now, on: trace, time: time, onLoop: onLoop, onNothing: onNothing)
        }
        let found = await Task.detached(priority: .userInitiated) {
            trace.way(from: last, by: moved, to: target, reach: reach) ?? InkTrace.straight(from: Self.pixel(last), to: Self.pixel(target))
        }.value
        // Moves while it was found are the next stretch's.
        guard generation == mine, let current = clicking, current.points == now.points, current.ways.count == now.ways.count else { return }
        remember(at: time)
        now.ways.append(found)
        now.points.append(target)
        now.moved = Array(current.moved.dropFirst(moved.count))
        live = []
        if closes { return close(now, on: trace, time: time, onLoop: onLoop, onNothing: onNothing) }
        clicking = now
    }

    /// The outline shown with the stretch `clicking` went round in place
    /// of its own.
    private func correct(_ clicking: Clicking, on trace: InkTrace, time: CMTime, reach: Double, onNothing: @escaping (String) -> Void) {
        self.clicking = nil
        live = []
        let traced = clicking.ways.flatMap { Self.points($0) }
        guard let shown = proposal.flatMap({ $0.time == time ? $0 : nil }), clicking.points.count >= 2,
              let corrected = TraceTool.correcting(shown.outline, with: traced, near: reach * 1.5)
        else { return onNothing("Begin and end a correction on the outline shown, with a double-click to end it.") }
        proposal = Proposal(traced: corrected, onLine: trace.share(of: corrected.map(Self.pixel)), time: time, from: shown.from)
    }

    /// The loop of `clicking`'s ways, closed straight back to its start,
    /// as the mask's outline.
    private func close(
        _ clicking: Clicking, on trace: InkTrace, time: CMTime, onLoop: @escaping (FreePath, CMTime?) -> Void, onNothing: @escaping (String) -> Void
    ) {
        self.clicking = nil
        live = []
        let ways = clicking.ways, edge = Self.edge
        run {
            let path = await Task.detached(priority: .userInitiated) {
                trace.loop(joining: ways).flatMap { OutlineFitting.path(around: trace.area(of: $0, edge: edge)) }
            }.value
            guard let path else { return { onNothing("Click round an outline to trace it.") } }
            return { onLoop(path, nil) }
        }
    }

    /// The pointer, in the picture, while an outline is being clicked
    /// round: the line from the last point follows it.
    func move(to point: CGPoint, reach: Double) {
        guard var now = clicking, let last = now.points.last else { return }
        guard TraceTool.distance(now.moved.last ?? last, point) >= 1 else { return }
        now.moved.append(point)
        clicking = now
        follow(from: last, by: now.moved, at: now.time, reach: reach)
    }

    /// Takes back the last point; with one left, the outline.
    func takeBack() {
        guard clicking != nil else { return }
        undo()
    }

    /// Lets the outline being clicked go, and its steps.
    func cancelClicking() {
        endClicking()
        forgetSteps()
    }

    private func endClicking() {
        clicks?.cancel()
        clicking = nil
        followed = nil
        if !live.isEmpty { live = [] }
    }

    /// The outline clicked so far, with the rest of the way round found
    /// and shown, to be taken or corrected: Return with no loop closed.
    func findTheRest(onNothing: @escaping (String) -> Void) {
        guard let now = clicking else { return }
        let ways = now.ways, time = now.time, corrects = now.corrects
        remember(at: time)
        endClicking()
        guard !corrects, !ways.isEmpty else { return }
        run {
            guard let trace = await self.trace(at: time) else { return { onNothing("The picture here can't be read.") } }
            let found = await Task.detached(priority: .userInitiated) { () -> ([CGPoint], [CGPoint], Double)? in
                // The way back from its end is left for the rest to find.
                let traced = Array(ways.joined())
                guard traced.count >= 8 else { return nil }
                let rest = trace.finish(traced) ?? []
                return (Self.points(traced), Self.points(rest), trace.share(of: traced + rest))
            }.value
            guard let found else { return { onNothing("Click round an outline to trace it.") } }
            return { self.proposal = Proposal(traced: found.0, rest: found.1, onLine: found.2, time: time) }
        }
    }

    /// The line from `from` by the pointer's way so far: found as the
    /// pointer moves, the newest alone, gone on from what was found.
    private func follow(from: CGPoint, by moved: [CGPoint], at time: CMTime, reach: Double) {
        waiting = ([from] + moved, time, reach)
        guard following == nil else { return }
        let mine = generation
        following = Task { [weak self] in
            while let self, self.generation == mine, let next = self.waiting {
                self.waiting = nil
                guard let trace = await self.trace(at: next.time), let from = next.drag.first else { break }
                let tuning = trace.tuning
                let known = self.followed.flatMap { $0.time == next.time && $0.tuning == tuning && $0.state.reach == next.reach ? $0.state : nil }
                let state = known ?? InkTrace.Following(reach: next.reach)
                let moved = Array(next.drag.dropFirst())
                let (found, kept) = await Task.detached(priority: .userInitiated) { () -> ([SIMD2<Int32>]?, InkTrace.Following) in
                    var state = state
                    return (trace.way(from: from, by: moved, continuing: &state), state)
                }.value
                guard self.generation == mine, self.clicking?.points.last == from else { break }
                self.followed = (next.time, tuning, kept)
                self.live = found.map(Self.points) ?? []
            }
            if let self, self.generation == mine { self.following = nil }
        }
    }

    nonisolated static func pixel(_ point: CGPoint) -> SIMD2<Int32> { SIMD2(Int32(point.x.rounded(.down)), Int32(point.y.rounded(.down))) }

    /// The proposal as a path to keep: the loop it goes round, on lines
    /// already, its two ends joined.
    func take(_ proposal: Proposal, reach: Double, onLoop: @escaping (FreePath) -> Void, onNothing: @escaping (String) -> Void) {
        run {
            guard let trace = await self.trace(at: proposal.time) else { return { onNothing("The picture here can't be read.") } }
            let edge = Self.edge, pixels = proposal.outline.map(Self.pixel)
            let path = await Task.detached(priority: .userInitiated) {
                trace.loop(joining: [pixels]).flatMap { OutlineFitting.path(around: trace.area(of: $0, edge: edge)) }
            }.value
            guard let path else { return { onNothing("No outline was found there.") } }
            return {
                // Clicked, it can be gone back to; carried, there is
                // nothing before it.
                if !self.past.isEmpty { self.remember(at: proposal.time) }
                onLoop(path)
            }
        }
    }

    /// `outline`, the mask's own, moved onto the lines near it: the way to
    /// a trace without clicks, from a mask drawn with the pen's keys.
    func snap(
        _ outline: [CGPoint], aim: TraceTool.Aim, timelineID: UUID, at time: CMTime, reach: Double,
        onLoop: @escaping (FreePath) -> Void, onNothing: @escaping (String) -> Void
    ) {
        turn(to: aim, timelineID: timelineID)
        run {
            guard let trace = await self.trace(at: time) else { return { onNothing("The picture here can't be read.") } }
            let edge = Self.edge
            let path = await Task.detached(priority: .userInitiated) {
                trace.loop(along: outline, reach: reach).flatMap { OutlineFitting.path(around: trace.area(of: $0, edge: edge)) }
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
                self.forgetSteps()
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
        followed = nil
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
        clicks?.cancel()
        if clicking != nil { clicking = nil }
        generation += 1
        following = nil
        waiting = nil
        followed = nil
        if isWorking { isWorking = false }
        if !live.isEmpty { live = [] }
        if proposal != nil { proposal = nil }
        forgetSteps()
    }

    /// Waits for what is being looked for.
    func settle() async {
        await clicks?.value
        await work?.value
        await following?.value
    }

    static var edge: InkTrace.Edge {
        UserDefaults.standard.string(forKey: Preferences.traceEdge).flatMap(InkTrace.Edge.init(rawValue:)) ?? .withLine
    }

    nonisolated static func points(_ pixels: [SIMD2<Int32>]) -> [CGPoint] {
        pixels.map { CGPoint(x: Double($0.x) + 0.5, y: Double($0.y) + 0.5) }
    }
}
