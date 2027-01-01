import Foundation
import Observation

/// A timeline just made of clips in the editor, waiting to be named: the
/// browser goes to its Timelines tab, picks it and starts editing its name
/// there, with the timeline worked in left open. One for each editor, so
/// another window of the project doesn't start naming it too.
@MainActor
@Observable
final class TimelineNaming {
    /// Nil once its name is being edited.
    var toName: UUID?
}
