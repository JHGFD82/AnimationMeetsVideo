import Foundation

/// The timelines gone into to reach the one shown, outermost first: what the
/// header's breadcrumb offers to go back to (docs/timeline.md, "Going
/// into a nested timeline").
struct TimelineTrail: Equatable {
    private struct Place: Equatable {
        var timelineID: UUID
        var trail: [UUID]
    }

    private(set) var timelines: [UUID] = []
    /// The timeline the last step into or out of a nested one chose, to
    /// tell it from one chosen another way (the browser, the menu), whose
    /// trail is the timelines it is inside.
    private var target: UUID?
    /// The timeline the Pattern Designer was opened from, and its trail.
    private var beforeDesigner: Place?

    /// How a timeline came to be shown.
    enum Arrival {
        /// By a step along the trail, or into or out of the Pattern
        /// Designer: it is shown through the clips it was reached by.
        case stepped
        /// Chosen some other way.
        case chosen
    }

    /// The trail to `timelineID` as a window opens on it.
    mutating func start(at timelineID: UUID, in project: EditingProject) {
        timelines = project.containingTimelines(of: timelineID)
    }

    /// Goes into `nested`, which is to be shown, from `timelineID`.
    mutating func enter(_ nested: UUID, from timelineID: UUID) {
        timelines.append(timelineID)
        target = nested
    }

    /// Goes back out to the timeline at `index`, dropping it and what is
    /// after it. Returns it, to be shown.
    mutating func leave(to index: Int) -> UUID? {
        guard timelines.indices.contains(index) else { return nil }
        target = timelines[index]
        timelines = Array(timelines[..<index])
        return target
    }

    /// `timelineID` is shown now, after `last`; `forDesigner`, as the
    /// pattern the Pattern Designer opened on.
    mutating func arrive(at timelineID: UUID, from last: UUID, in project: EditingProject, forDesigner: Bool) -> Arrival {
        defer { target = nil }
        if forDesigner {
            beforeDesigner = Place(timelineID: last, trail: timelines)
            timelines = project.containingTimelines(of: timelineID)
        } else if let before = beforeDesigner, before.timelineID == timelineID {
            // Back where it was, through the clips it was reached by.
            timelines = before.trail
            beforeDesigner = nil
        } else if timelineID != target {
            timelines = project.containingTimelines(of: timelineID)
            return .chosen
        }
        return .stepped
    }
}
