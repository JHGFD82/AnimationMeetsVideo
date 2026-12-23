import Foundation

/// What is said when an edit is refused because of a timeline open in a tool
/// (`ProjectState.TimelineLock`): a pattern in the Pattern Designer.
enum TimelineLockRefusal {
    static func message(_ refusal: ProjectState.Refusal, in project: EditingProject) -> String {
        switch refusal {
        case .keptItem(let id):
            let name = project.mediaClip(id: id)?.name ?? project.timeline(id: id)?.name ?? "That"
            return "\u{201C}\(name)\u{201D} is used by the pattern open in the Pattern Designer. Finish or cancel the pattern first."
        case .lockedTimeline(let id):
            return "\u{201C}\(project.timeline(id: id)?.name ?? "That pattern")\u{201D} is open in the Pattern Designer. Finish or cancel it there first."
        case .lockedClip, .drivenKeyframes:
            return "That is open in another tool."
        }
    }
}
