import CoreMedia
import Foundation
import Observation

/// What the designer knows of its pattern's art at the playhead, measured in
/// the background as the playhead stops or an edit is made: the tile's
/// outline, and the cell's size where it follows the art.
@MainActor @Observable
final class PatternGauge {
    struct Target: Equatable {
        /// The pattern as measured, so that any edit to it is measured anew.
        var timeline: Timeline
        var time: CMTime
    }

    private(set) var target: Target?
    private(set) var measure: PatternMeasure?
    /// The tile as lines, in the frame's pixels.
    private(set) var tile: [[CGPoint]] = []

    @ObservationIgnored private var measuring: (timeline: Timeline, copies: ViewerCopyIndex?, value: PatternMeasuring?)?

    /// The cell at the playhead as it is drawn, for one that follows its art;
    /// the last one known while the next is measured.
    func followedCell(of timelineID: UUID) -> PatternCell? {
        guard target?.timeline.id == timelineID, let measure, measure.pattern.followsArt else { return nil }
        return measure.pattern.cell
    }

    /// The outlines of the art at `time`, as last measured there.
    func art(of timelineID: UUID, at time: CMTime) -> [ArtOutline] {
        guard let target, target.timeline.id == timelineID, target.time == time else { return [] }
        return measure?.art ?? []
    }

    /// Whether what it has is of `timeline` as it is now.
    func isCurrent(for timeline: Timeline) -> Bool { target?.timeline == timeline }

    /// Measures `timelineID` at `time`; cancelled, it leaves what it had.
    func follow(_ timelineID: UUID, at time: CMTime, in project: EditingProject, copies: ViewerCopyIndex?) async {
        guard let timeline = project.timeline(id: timelineID), timeline.isPattern else { return clear() }
        let next = Target(timeline: timeline, time: time)
        guard next != target else { return }
        let copies = copies?.of(project.filesPlayed(in: timelineID))
        if measuring?.timeline != timeline || measuring?.copies != copies {
            let made = try? await PatternMeasuring(timelineID, in: project, copies: copies)
            guard !Task.isCancelled else { return }
            measuring = (timeline, copies, made)
        }
        guard let measuring = measuring?.value else {
            target = next
            measure = nil
            tile = []
            return
        }
        let found = try? await measuring.measure(at: time)
        guard !Task.isCancelled else { return }
        let outline = await Task.detached(priority: .utility) { found.map { Self.rings($0.tile) } ?? [] }.value
        guard !Task.isCancelled else { return }
        target = next
        measure = found
        tile = outline
    }

    func clear() {
        guard target != nil || measuring != nil else { return }
        target = nil
        measure = nil
        tile = []
        measuring = nil
    }

    /// A path's outlines as lines.
    nonisolated static func rings(_ path: CGPath) -> [[CGPoint]] {
        var rings: [[CGPoint]] = []
        path.flattened(threshold: 0.2).applyWithBlock { element in
            switch element.pointee.type {
            case .moveToPoint: rings.append([element.pointee.points[0]])
            case .addLineToPoint where !rings.isEmpty: rings[rings.count - 1].append(element.pointee.points[0])
            default: break
            }
        }
        return rings.filter { $0.count > 2 }
    }
}

/// Check in the designer: looks through the pattern in the background for
/// gaps and overlaps, then takes the playhead from one to the next.
@MainActor @Observable
final class PatternChecker {
    private(set) var progress: Double?
    private(set) var checkup: PatternCheckup?
    /// The pattern as it was looked through: an edit since makes what was
    /// found old.
    private(set) var checked: Timeline?
    /// What it found, for the strip and VoiceOver.
    private(set) var report: String?

    @ObservationIgnored private(set) var work: Task<Void, Never>?

    var isRunning: Bool { progress != nil }

    func isCurrent(for timeline: Timeline) -> Bool { checkup != nil && checked == timeline }

    /// The faults to hatch at `time`, in a pattern unchanged since.
    func faults(in timeline: Timeline, at time: CMTime) -> PatternFaults? {
        guard isCurrent(for: timeline) else { return nil }
        // The frame the time is in.
        let half = CMTimeMultiplyByRatio(timeline.frameDuration, multiplier: 1, divisor: 2)
        return checkup?.faults.first { CMTimeAbsoluteValue(CMTimeSubtract($0.time, time)) < half }
    }

    /// Looks through the pattern and goes to the first frame after `time`
    /// with a fault; where it has and nothing changed since, on to the next.
    func run(_ timelineID: UUID, in project: EditingProject, copies: ViewerCopyIndex?, from time: CMTime, seek: @escaping (CMTime) -> Void) {
        guard !isRunning, let timeline = project.timeline(id: timelineID), timeline.isPattern else { return }
        if isCurrent(for: timeline) { return goOn(from: time, in: timeline, project, seek: seek) }
        progress = 0
        work = Task(priority: .utility) { [weak self] in
            let found = try? await PatternMeasuring.check(timelineID, in: project, copies: copies) { [weak self] part in await self?.reached(part) }
            guard let self, !Task.isCancelled else { return }
            progress = nil
            guard let found else {
                RefusalNotice.shared.tell("The pattern couldn\u{2019}t be checked: some of its media can\u{2019}t be read.")
                return
            }
            checkup = found
            checked = timeline
            report = found.framesLookedAt == 0 ? "Nothing to check" : found.text(for: timeline, in: project)
            // From here, this frame's own counted.
            goOn(from: CMTimeSubtract(time, timeline.frameDuration), in: timeline, project, seek: seek)
        }
    }

    private func reached(_ part: Double) { if progress != nil { progress = part } }

    private func goOn(from time: CMTime, in timeline: Timeline, _ project: EditingProject, seek: (CMTime) -> Void) {
        guard let next = checkup?.next(after: time) else {
            RefusalNotice.shared.tell(report ?? "No gaps or overlaps")
            return
        }
        seek(next.time)
        RefusalNotice.shared.tell("\(report ?? ""). Shown at \(next.time.timecode(frameRate: timeline.frameRate)).")
    }

    func stop() {
        work?.cancel()
        work = nil
        progress = nil
    }

    func clear() {
        stop()
        checkup = nil
        checked = nil
        report = nil
    }
}
