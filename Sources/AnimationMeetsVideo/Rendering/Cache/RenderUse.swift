import Foundation

/// Which renders a package's project still uses: those of each timeline's
/// plan as the project is now and as it was one undo step before (or
/// after, once undone), which pruning keeps; the rest of `Cache/Renders`
/// is deleted (docs/rendering.md). One per package, shared by the
/// schedulers of the windows showing it, since each sees only the
/// timeline it shows.
///
/// A timeline no window has shown since the project opened is known from
/// the survey, which plans every timeline once; until it is done nothing
/// is pruned, so a render of a timeline not looked at yet isn't taken for
/// one nothing uses.
@MainActor
final class RenderUse {
    private static var byPackage: [String: RenderUse] = [:]

    /// The one for the package at `url`.
    static func of(package url: URL) -> RenderUse {
        let path = url.standardizedFileURL.path
        if let use = byPackage[path] { return use }
        let use = RenderUse()
        byPackage[path] = use
        return use
    }

    enum Survey: Equatable {
        case notStarted, running, done
        /// A timeline couldn't be planned, so its renders aren't known:
        /// nothing is pruned while the package is open.
        case failed
    }

    var survey: Survey = .notStarted

    private struct TimelineKeys {
        /// The plan of the project as a step left it.
        var landed: Set<String>
        /// The step `landed` is of.
        var step: Int
        /// The plan of the step before it: what undo (or redo) goes back to.
        var previous: Set<String> = []
        /// The latest plan, of a change a gesture still holds, perhaps.
        var live: Set<String> = []
    }

    private var timelines: [UUID: TimelineKeys] = [:]

    /// Takes a viewer's plan of `timelineID`. A plan `landed` is of the
    /// project as step `step` left it; one made during a gesture isn't,
    /// and is kept only until the next. The first landed plan of a new
    /// step moves the last step's to `previous`.
    func plan(_ keys: Set<String>, timelineID: UUID, landed: Bool, step: Int) {
        var entry = timelines[timelineID] ?? TimelineKeys(landed: keys, step: step)
        entry.live = keys
        if landed {
            if entry.step != step {
                entry.previous = entry.landed
                entry.step = step
            }
            entry.landed = keys
        }
        timelines[timelineID] = entry
    }

    /// Takes the survey's plan of a timeline, unless a viewer's, which is
    /// newer, came first.
    func surveyed(_ keys: Set<String>, timelineID: UUID) {
        guard timelines[timelineID] == nil else { return }
        timelines[timelineID] = TimelineKeys(landed: keys, step: .min, live: keys)
    }

    /// The keys pruning keeps.
    var kept: Set<String> {
        timelines.values.reduce(into: Set<String>()) { kept, entry in
            kept.formUnion(entry.landed)
            kept.formUnion(entry.previous)
            kept.formUnion(entry.live)
        }
    }
}
