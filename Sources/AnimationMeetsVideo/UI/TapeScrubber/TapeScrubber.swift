import Observation
import SwiftUI

/// The Tape Scrubber, a tool of the viewer's beside Arrow and Pen
/// (`ViewerTool.tape`): picked, its dial stands in the viewer's rail
/// (`TapeScrubberView`). It plays only the Main timeline, so the editor
/// says here whether Main is open, and the viewer reads it from the
/// environment. A tool in the window rather than a window of its own, so
/// sharing the window's screen shows it.
@MainActor
@Observable
final class TapeScrubber {
    /// Whether the editor shows the Main timeline, the only one the
    /// scrubber plays.
    var isMainTimeline = true
}
