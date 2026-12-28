import Foundation

/// A tool's key held down picks the tool only until it is let go, as in
/// Final Cut Pro: tapped, the tool stays; held a moment, or used while it
/// is down, the one before comes back.
struct ToolHold: Equatable {
    /// Down for less than this, and not used, the key was tapped.
    static let tapLength: TimeInterval = 0.35

    let previous: TimelineTool
    let chosen: TimelineTool
    let keyCode: UInt16
    let pressedAt: TimeInterval
    /// How many mouse presses there had been (`ClickKeys.pressNumber`).
    let presses: Int
    /// The key is up, but a drag begun with the tool is still running: the
    /// tool before comes back when that ends.
    private(set) var waitsForDrag = false

    init(previous: TimelineTool, chosen: TimelineTool, keyCode: UInt16, pressedAt: TimeInterval, presses: Int) {
        self.previous = previous
        self.chosen = chosen
        self.keyCode = keyCode
        self.pressedAt = pressedAt
        self.presses = presses
    }

    enum Outcome: Equatable {
        /// The tool stays picked.
        case keeps
        /// Back to the tool before.
        case restores
        /// Back to it once the drag ends.
        case waits
    }

    /// The key came up at `time`, the mouse having been pressed `presses`
    /// times by then, and with its button down if `isDragging`.
    mutating func released(at time: TimeInterval, presses: Int, isDragging: Bool) -> Outcome {
        guard time - pressedAt >= Self.tapLength || presses != self.presses else { return .keeps }
        guard isDragging else { return .restores }
        waitsForDrag = true
        return .waits
    }
}
