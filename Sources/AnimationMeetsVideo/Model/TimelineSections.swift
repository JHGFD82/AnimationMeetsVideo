import CoreMedia
import Foundation

/// A named stretch of a timeline, such as "Intro" or "Epilogue", shown in a
/// lane under the ruler. Sections don't overlap and land on frames. They
/// count toward the timeline's length, so a section past the last clip
/// makes the timeline longer (that stretch plays as black).
struct TimelineSection: Identifiable, Equatable {
    var id = UUID()
    var name: String
    var start: CMTime
    var end: CMTime
    /// The color the person gave it; nil for the sections' tone.
    var color: BarColor?
    /// Moments marked on it, from its start.
    var markers: [TimelineMarker] = []
    /// On, it moves with the song under it, as clips do. Off unless the
    /// person asks for it: a section can as well mark a part of the edit.
    var followsMusic = false
    /// Where it is tied to a song while it follows the music; nil while no
    /// song plays in it. See `followMusic(from:)`.
    var music: MusicAttachment?

    var duration: CMTime { CMTimeSubtract(end, start) }
}

/// Which end of a section is being dragged.
enum SectionEdge {
    case start, end
}

extension EditingProject {
    /// Length of a section made with a double-click.
    static let defaultSectionLength = CMTime(value: 5, timescale: 1)

    /// Adds a section over `start`–`end`, put on frames and cut to the gap
    /// between the sections it falls among, so none overlap. Named
    /// "Section N" unless a name is given. It follows the music where all
    /// the others do. Returns its ID, or nil when there is less than a frame
    /// of room.
    @discardableResult
    mutating func addSection(named name: String? = nil, in timelineID: UUID, from start: CMTime, to end: CMTime) -> UUID? {
        guard let tIndex = timelines.firstIndex(id: timelineID) else { return nil }
        let timeline = timelines[tIndex]
        let frame = timeline.frameDuration
        let anchor = timeline.frameAligned(CMTimeMaximum(.zero, CMTimeMinimum(start, end)), .down)
        // The gap the start lands in: after the section before, up to the next.
        guard !timeline.sections.contains(where: { anchor >= $0.start && anchor < $0.end }) else { return nil }
        let previousEnd = timeline.sections.filter { $0.end <= anchor }.map(\.end).max() ?? .zero
        let nextStart = timeline.sections.filter { $0.start > anchor }.map(\.start).min() ?? .positiveInfinity
        let from = CMTimeMaximum(anchor, previousEnd)
        let wanted = timeline.frameAligned(CMTimeMaximum(start, end), .nearest)
        let to = CMTimeMinimum(CMTimeMaximum(wanted, CMTimeAdd(from, frame)), nextStart)
        guard CMTimeSubtract(to, from) >= frame else { return nil }
        var section = TimelineSection(name: name ?? "Section \(timeline.sections.count + 1)", start: from, end: to)
        section.followsMusic = timeline.allSectionsFollowMusic
        timelines[tIndex].sections.append(section)
        timelines[tIndex].sections.sort { $0.start < $1.start }
        return section.id
    }

    mutating func renameSection(_ id: UUID, in timelineID: UUID, to name: String) {
        updateSection(id, in: timelineID) { $0.name = name }
    }

    /// Gives a section a color, or with nil its tone back.
    mutating func setColor(_ color: BarColor?, ofSection id: UUID, in timelineID: UUID) {
        setColor(color, ofSections: [id], in: timelineID)
    }

    mutating func setColor(_ color: BarColor?, ofSections ids: Set<UUID>, in timelineID: UUID) {
        for id in ids { updateSection(id, in: timelineID) { $0.color = color } }
    }

    /// Has sections follow the music, or stay where they are: those with
    /// `ids`, or with nil every one of the timeline. They are tied to the
    /// song as clips are, after the edit (`followMusic(from:)`).
    mutating func setSectionsFollowMusic(_ follows: Bool, _ ids: Set<UUID>? = nil, in timelineID: UUID) {
        guard let tIndex = timelines.firstIndex(id: timelineID) else { return }
        for s in timelines[tIndex].sections.indices where ids?.contains(timelines[tIndex].sections[s].id) ?? true {
            timelines[tIndex].sections[s].followsMusic = follows
        }
    }

    mutating func deleteSection(_ id: UUID, in timelineID: UUID) {
        deleteSections([id], in: timelineID)
    }

    mutating func deleteSections(_ ids: Set<UUID>, in timelineID: UUID) {
        guard let tIndex = timelines.firstIndex(id: timelineID), timelines[tIndex].sections.contains(where: { ids.contains($0.id) })
        else { return }
        timelines[tIndex].sections.removeAll { ids.contains($0.id) }
    }

    /// The section moved to start at `proposedStart`, keeping its length:
    /// on a frame, not before zero, and within the gap between its
    /// neighbors (it doesn't jump over them).
    func resolvedSectionMove(_ id: UUID, in timelineID: UUID, to proposedStart: CMTime) -> TimelineSection? {
        guard let (timeline, section, previousEnd, nextStart) = sectionContext(id, in: timelineID) else { return nil }
        let latest = CMTimeSubtract(nextStart, section.duration)
        let start = CMTimeMinimum(CMTimeMaximum(timeline.frameAligned(proposedStart, .nearest), previousEnd), latest)
        var moved = section
        moved.start = start
        moved.end = CMTimeAdd(start, section.duration)
        return moved
    }

    mutating func moveSection(_ id: UUID, in timelineID: UUID, to start: CMTime) {
        guard let moved = resolvedSectionMove(id, in: timelineID, to: start) else { return }
        updateSection(id, in: timelineID) { $0 = moved }
    }

    /// The section with one end dragged to `proposed`: on a frame, at least
    /// a frame long, and not past its neighbor on that side (or zero).
    func resolvedSectionEdge(_ id: UUID, edge: SectionEdge, in timelineID: UUID, to proposed: CMTime) -> TimelineSection? {
        guard let (timeline, section, previousEnd, nextStart) = sectionContext(id, in: timelineID) else { return nil }
        let frame = timeline.frameDuration
        let time = timeline.frameAligned(proposed, .nearest)
        var resized = section
        switch edge {
        case .start:
            resized = section.starting(at: CMTimeMinimum(CMTimeMaximum(time, previousEnd), CMTimeSubtract(section.end, frame)))
        case .end:
            resized.end = CMTimeMaximum(CMTimeMinimum(time, nextStart), CMTimeAdd(section.start, frame))
        }
        return resized
    }

    mutating func setSectionEdge(_ id: UUID, edge: SectionEdge, in timelineID: UUID, to time: CMTime) {
        guard let resized = resolvedSectionEdge(id, edge: edge, in: timelineID, to: time) else { return }
        updateSection(id, in: timelineID) { $0 = resized }
    }

    /// Where a copy of a section dropped with its start at `proposedStart`
    /// goes, the section itself staying: on a frame, in the stretch between
    /// sections there, or for a start inside a section the stretch on the
    /// nearer side of it (the other side if the nearer has no room). It
    /// keeps the section's length, name and markers, cut short to fit the stretch;
    /// nil where no stretch holds a frame.
    func resolvedSectionCopy(_ id: UUID, in timelineID: UUID, to proposedStart: CMTime) -> TimelineSection? {
        guard let timeline = timeline(id: timelineID),
              let section = timeline.sections.first(id: id)
        else { return nil }
        let frame = timeline.frameDuration
        let length = section.duration
        let sorted = timeline.sections.sorted { $0.start < $1.start }
        let gaps = Timeline.gaps(between: sorted)

        let proposed = timeline.frameAligned(CMTimeMaximum(.zero, proposedStart), .nearest)
        var choices: [(gap: (start: CMTime, end: CMTime), start: CMTime)] = []
        if let gap = gaps.first(where: { proposed >= $0.start && proposed < $0.end }) {
            choices = [(gap, proposed)]
        } else if let under = sorted.first(where: { proposed >= $0.start && proposed < $0.end }) {
            let before = gaps.last { $0.end == under.start }.map { ($0, CMTimeSubtract(under.start, length)) }
            let after = gaps.first { $0.start == under.end }.map { ($0, under.end) }
            let nearStart = CMTimeSubtract(proposed, under.start) < CMTimeSubtract(under.end, proposed)
            choices = (nearStart ? [before, after] : [after, before]).compactMap { $0 }
        }
        for (gap, wanted) in choices where CMTimeSubtract(gap.end, gap.start) >= frame {
            let start = CMTimeMaximum(gap.start, CMTimeMinimum(wanted, CMTimeSubtract(gap.end, length)))
            let end = CMTimeMinimum(CMTimeAdd(start, length), gap.end)
            guard CMTimeSubtract(end, start) >= frame else { continue }
            return TimelineSection(
                name: section.name, start: start, end: end, color: section.color, markers: section.markers, followsMusic: section.followsMusic
            )
        }
        return nil
    }

    /// Puts a copy of a section where `resolvedSectionCopy` says, and
    /// gives its ID: an Option-drag in the section lane.
    @discardableResult
    mutating func copySection(_ id: UUID, in timelineID: UUID, to start: CMTime) -> UUID? {
        guard let copy = resolvedSectionCopy(id, in: timelineID, to: start),
              let tIndex = timelines.firstIndex(id: timelineID)
        else { return nil }
        timelines[tIndex].sections.append(copy)
        timelines[tIndex].sections.sort { $0.start < $1.start }
        return copy.id
    }

    private func sectionContext(_ id: UUID, in timelineID: UUID)
        -> (timeline: Timeline, section: TimelineSection, previousEnd: CMTime, nextStart: CMTime)?
    {
        guard let timeline = timeline(id: timelineID),
              let section = timeline.sections.first(id: id)
        else {
            return nil
        }
        let others = timeline.sections.filter { $0.id != id }
        let previousEnd = others.filter { $0.end <= section.start }.map(\.end).max() ?? .zero
        let nextStart = others.filter { $0.start >= section.end }.map(\.start).min() ?? .positiveInfinity
        return (timeline, section, previousEnd, nextStart)
    }

    private mutating func updateSection(_ id: UUID, in timelineID: UUID, _ change: (inout TimelineSection) -> Void) {
        guard let tIndex = timelines.firstIndex(id: timelineID),
              let sIndex = timelines[tIndex].sections.firstIndex(id: id)
        else {
            return
        }
        change(&timelines[tIndex].sections[sIndex])
        timelines[tIndex].sections.sort { $0.start < $1.start }
    }
}

extension Timeline {
    /// `sections` with `followers` (those that followed their songs) kept
    /// where they went, and no two overlapping. A follower is cut off at
    /// zero and by the next follower. Any other section is cut back to its
    /// longest stretch still free, its markers staying where they are, or
    /// goes to the first room after it when none is: pushed later like a
    /// clip, a section before a run of followers would land after them all.
    /// Each keeps at least a frame.
    func makingRoom(for followers: Set<UUID>, among sections: [TimelineSection]) -> [TimelineSection] {
        let frame = frameDuration
        var placed: [TimelineSection] = []
        for section in sections.filter({ followers.contains($0.id) }).sorted(by: { $0.start < $1.start }) {
            var section = section
            let earliest = placed.last.map { CMTimeAdd($0.start, frame) } ?? .zero
            if section.start < earliest { section = section.starting(at: earliest) }
            section.end = CMTimeMaximum(section.end, CMTimeAdd(section.start, frame))
            if let last = placed.last, last.end > section.start { placed[placed.count - 1].end = section.start }
            placed.append(section)
        }

        var covered: [TimelineSection] = []
        for section in sections where !followers.contains(section.id) {
            let free = Self.gaps(between: placed)
                .map { (start: CMTimeMaximum($0.start, section.start), end: CMTimeMinimum($0.end, section.end)) }
                .filter { CMTimeSubtract($0.end, $0.start) >= frame }
                .max { CMTimeSubtract($0.end, $0.start) < CMTimeSubtract($1.end, $1.start) }
            guard let free else {
                covered.append(section)
                continue
            }
            var kept = section.start == free.start ? section : section.starting(at: free.start)
            kept.end = free.end
            placed.append(kept)
            placed.sort { $0.start < $1.start }
        }
        for section in covered {
            // The last gap runs on forever, so there is always one.
            guard let gap = Self.gaps(between: placed).first(where: { $0.start >= section.start && CMTimeSubtract($0.end, $0.start) >= frame })
            else { continue }
            var moved = section
            moved.start = gap.start
            moved.end = CMTimeMinimum(CMTimeAdd(gap.start, section.duration), gap.end)
            placed.append(moved)
            placed.sort { $0.start < $1.start }
        }
        return placed
    }

    /// The stretches between sections in order, the last running on forever.
    static func gaps(between sections: [TimelineSection]) -> [(start: CMTime, end: CMTime)] {
        var gaps: [(start: CMTime, end: CMTime)] = []
        var cursor = CMTime.zero
        for section in sections {
            if section.start > cursor { gaps.append((cursor, section.start)) }
            cursor = CMTimeMaximum(cursor, section.end)
        }
        gaps.append((cursor, .positiveInfinity))
        return gaps
    }
}
