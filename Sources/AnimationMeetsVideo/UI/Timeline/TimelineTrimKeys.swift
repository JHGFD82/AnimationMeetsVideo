import AppKit
import CoreMedia
import SwiftUI

// The Trim tool's keys, which do all its drags do, and a tool's key held.
extension TimelineView {
    /// With the Trim tool: [, ] and \ pick the end of the clip before the
    /// edit point nearest the playhead, the start of the one after it, or
    /// both. Then , and . ripple or roll it a frame, ten with Shift. With
    /// none picked they slip the selected clip, or with Option slide it.
    /// Nil for any other key.
    func handleTrimKey(_ event: NSEvent, flags: NSEvent.ModifierFlags) -> Bool? {
        guard flags.isDisjoint(with: [.command, .control]), let key = event.charactersIgnoringModifiers?.first else { return nil }
        if let frames = Self.edgeKeyFrames[key] {
            return nudgeTrim(byFrames: frames, sliding: flags.contains(.option))
        }
        guard flags.isDisjoint(with: [.option, .shift]) else { return nil }
        switch key {
        case "[": return pickEditPoint(.left)
        case "]": return pickEditPoint(.right)
        case "\\": return pickEditPoint(.both)
        default: return nil
        }
    }

    /// Picks the edit point nearest the playhead on the selected clip's
    /// layer, or the selected layer, or else on the layer where one is
    /// nearest.
    func pickEditPoint(_ side: EditPointSide) -> Bool {
        let time = timeline.snappedToFrame(livePlayheadTime)
        let chosen = selection?.timelineID == timelineID ? selection?.layerID : selectedLayerID
        let layers = chosen.map { [$0] } ?? timeline.layers.map(\.id)
        let points = layers.compactMap { project.editPoint(nearest: time, side: side, in: timelineID, layer: $0) }
        func distance(_ point: EditPoint) -> Double {
            guard let clip = timeline.layer(id: point.layerID)?.clips.first(id: point.clipID) else { return .infinity }
            return abs(CMTimeSubtract(point.edit == .ripple(.trailing) ? clip.endOffset : clip.startOffset, time).seconds)
        }
        guard let point = points.min(by: { distance($0) < distance($1) }),
              let clip = timeline.layer(id: point.layerID)?.clips.first(id: point.clipID)
        else {
            RefusalNotice.shared.tell(side == .both ? "No two clips meet on this layer." : "There is no clip here to trim.")
            return true
        }
        host.dispatch(.selectClip(layer: point.layerID, clip: clip))
        editPoint = point
        let name = project.resolvedInfo(for: clip)?.name ?? "clip"
        let picked = switch side {
        case .left: "End of \(name)"
        case .right: "Start of \(name)"
        case .both: "Cut before \(name)"
        }
        AccessibilityNotification.Announcement("\(picked) picked. Comma and period move it.").post()
        return true
    }

    /// Moves what is picked `frames` frames to the right (left if negative):
    /// the edit point, else the selected clip, slipped or slid.
    private func nudgeTrim(byFrames frames: Int, sliding: Bool) -> Bool {
        guard !timeline.isOnePicture else { return true }
        let distance = CMTimeMultiply(timeline.frameDuration, multiplier: Int32(clamping: frames))
        if let editPoint, timeline.layer(id: editPoint.layerID)?.clips.first(id: editPoint.clipID) != nil {
            return makeTrimEdit(editPoint.edit, of: editPoint.clipID, on: editPoint.layerID, by: distance)
        }
        guard groupSelection.isEmpty else {
            RefusalNotice.shared.tell("Select one clip to slip or slide it.")
            return true
        }
        guard let selection, selection.timelineID == timelineID else { return false }
        if sliding { return makeTrimEdit(.slide, of: selection.timelineClipID, on: selection.layerID, by: distance) }
        // As the drag: to the right brings earlier footage in.
        host.dispatch(.slipClip(layer: selection.layerID, clip: selection.timelineClipID, by: CMTimeSubtract(.zero, distance)))
        return true
    }

    private func makeTrimEdit(_ edit: TrimEdit, of clipID: UUID, on layerID: UUID, by distance: CMTime) -> Bool {
        if let reason = host.readProject().refusal(of: edit, to: clipID, in: timelineID, layer: layerID) {
            RefusalNotice.shared.tell(reason)
        } else {
            host.dispatch(.trimEdit(layer: layerID, clip: clipID, edit, by: distance))
        }
        return true
    }

    // MARK: A tool's key held

    /// A tool's key went down: picks the tool, until the key is let go if it
    /// is held (`ToolHold`).
    func pressToolKey(_ event: NSEvent, for chosen: TimelineTool) {
        guard !event.isARepeat else { return }
        toolHold = chosen == tool
            ? nil : ToolHold(previous: tool, chosen: chosen, keyCode: event.keyCode, pressedAt: event.timestamp, presses: ClickKeys.pressNumber)
        tool = chosen
    }

    /// A key came up, or the mouse button did.
    func keyReleased(_ event: NSEvent) {
        guard var hold = toolHold else { return }
        // Another tool was picked meanwhile, which stays.
        guard tool == hold.chosen else { return toolHold = nil }
        if event.type == .leftMouseUp {
            guard hold.waitsForDrag else { return }
            toolHold = nil
            // After the drag's own end, which needs the tool's views.
            DispatchQueue.main.async { tool = hold.previous }
            return
        }
        guard event.keyCode == hold.keyCode, !hold.waitsForDrag else { return }
        let isDragging = DragEscape.isActive || NSEvent.pressedMouseButtons & 1 != 0
        switch hold.released(at: event.timestamp, presses: ClickKeys.pressNumber, isDragging: isDragging) {
        case .keeps:
            toolHold = nil
        case .restores:
            toolHold = nil
            tool = hold.previous
        case .waits:
            toolHold = hold
        }
    }
}
