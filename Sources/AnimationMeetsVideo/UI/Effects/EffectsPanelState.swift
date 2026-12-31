import Foundation
import Observation

/// What is selected in the effects panel, shared with the timeline so the
/// Delete key goes to the panel while it has something selected.
@MainActor @Observable
final class EffectsPanelState {
    /// The effect selected, or the effect the selected control is in: the
    /// one last clicked when several rows are picked.
    var selectedEffectID: UUID?
    var selectedControlID: UUID?
    /// The effects and controls picked, by ID: the one selected, or several
    /// Command- or Shift-clicked (see `SelectClick`).
    private(set) var pickedRows = SelectionSet<UUID>()
    /// The keyframes picked in the lanes.
    let keyframes = LaneKeyframePicks()
    /// Whether the pointer is over the viewer with the pen picked: ⌘A is
    /// then its path's points (`PenOverlay`), not the lanes' keyframes.
    @ObservationIgnored var isPenOverPicture: () -> Bool = { false }
    /// Snaps the paths of masks to drawn lines, for the panel's menus and the
    /// viewer's tools.
    let lineSnap = LineSnapModel()
    /// Picks the viewer's pen to draw or edit the path of an effect (a
    /// Path or Path Mask), by its clip and its ID: the Path row's Draw with
    /// Pen. Set by the surface that has the viewer.
    @ObservationIgnored var drawWithPen: ((_ clipID: UUID, _ effectID: UUID) -> Void)?
    /// Picks the viewer's brush to paint the fixes of a Subject Mask, by
    /// its clip and its ID. Set by the surface that has the viewer.
    @ObservationIgnored var paintWithBrush: ((_ clipID: UUID, _ effectID: UUID) -> Void)?
    /// Effects folded up in the stack; the rest show their controls.
    var collapsed: Set<UUID> = []
    /// Parts of Combined Masks showing their settings; the rest are folded.
    var expandedParts: Set<UUID> = []
    /// The clip's own sections folded up, the same for every clip.
    var collapsedSections: Set<ClipSection> = []

    /// Which channel of each effect with levels its graph and rows show, by
    /// the effect's ID; the first unless another was picked.
    private var channels: [UUID: Int] = [:]

    func shownChannel(of effect: UUID) -> Int { channels[effect] ?? 0 }

    /// Shows another channel, whose rows take the place of the last one's:
    /// a control picked among those is let go for its effect, or Delete
    /// would take what is out of sight.
    func show(channel: Int, of effect: UUID) {
        guard channel != shownChannel(of: effect) else { return }
        channels[effect] = channel
        if selectedEffectID == effect, selectedControlID != nil || picksSeveralRows { select(effect: effect) }
    }

    /// A section of rows of the clip's own, outside its stack (see
    /// docs/effects.md, "Time and Shutter").
    enum ClipSection: Hashable {
        case time, shutter
    }

    /// Show Up to Here: the clip and effect the viewer shows the clip
    /// after, with later effects and its transitions skipped.
    struct ShowUpTo: Equatable {
        var clipID: UUID
        var effectID: UUID
    }

    var showUpTo: ShowUpTo?

    /// Clips picked together on a timeline, which the panel shows one of,
    /// `lead`, its edits going to the matching effects of all of them
    /// (see docs/effects.md, "Several clips at once").
    struct PickedClips: Equatable {
        var timelineID: UUID
        var ids: Set<UUID>
        /// The one shown: the one clicked last, if it is among them.
        var lead: UUID
    }

    /// Set by the timeline as its clips picked together change; nil with
    /// fewer than two.
    var pickedClips: PickedClips?

    /// The clips something added from the library goes on: the one
    /// selected, or the clips picked together, led by the one the panel
    /// shows. Nil with none.
    func clipsToAddTo(selection: TimelineSelection?, in timelineID: UUID) -> (lead: UUID, all: Set<UUID>)? {
        if let selection {
            return selection.timelineID == timelineID ? (selection.timelineClipID, [selection.timelineClipID]) : nil
        }
        guard let pickedClips, pickedClips.timelineID == timelineID else { return nil }
        return (pickedClips.lead, pickedClips.ids)
    }

    var hasSelection: Bool { selectedEffectID != nil || !keyframes.isEmpty }

    /// Whether more than one effect or control is picked.
    var picksSeveralRows: Bool { pickedRows.count > 1 }

    func isPicked(_ id: UUID) -> Bool { pickedRows.contains(id) }

    func select(effect: UUID?, control: UUID? = nil) {
        selectedEffectID = effect
        selectedControlID = control
        let id = control ?? effect
        pickedRows.set(id.map { [$0] } ?? [], anchor: id)
    }

    /// A click on an effect's row, or a control's: picks it alone, or with
    /// Command adds it or takes it out, or with Shift picks the rows from
    /// the one last clicked, in `order` (the stack's, top to bottom).
    func click(effect: UUID, control: UUID? = nil, in order: [UUID], as click: SelectClick = .current) {
        guard click != .only else { return select(effect: effect, control: control) }
        let id = control ?? effect
        pickedRows.click(id, click, in: order)
        if pickedRows.isEmpty {
            clear()
        } else if pickedRows.contains(id) {
            selectedEffectID = effect
            selectedControlID = control
        }
    }

    func clear() {
        select(effect: nil)
    }

    /// The press that last highlighted a control outside the panel's rows.
    @ObservationIgnored private var highlightingPress: Int?

    /// Picks a Fill or Stroke of `clip` from its row in the inspector, or
    /// from its gradient's bar: the viewer then has its gradient's handles
    /// (`ViewerHandleSets`), as when its row in the effects panel is picked.
    func highlight(_ controlID: UUID, in clip: TimelineClip) {
        highlightingPress = ClickKeys.pressNumber
        guard selectedControlID != controlID, let effect = clip.effects.first(where: { $0.controls.first(id: controlID) != nil }) else { return }
        select(effect: effect.id, control: controlID)
    }

    /// A press in the inspector lets go of the Fill or Stroke highlighted
    /// there, unless it was on it.
    func pressedInInspector(of clip: TimelineClip?) {
        guard highlightingPress != ClickKeys.pressNumber, let selectedControlID, let selectedEffectID,
              clip?.effect(id: selectedEffectID)?.controls.first(id: selectedControlID)?.kind.takesGradient ?? true
        else { return }
        clear()
    }

    /// The clip a designer selected as it opened on one of its effects.
    @ObservationIgnored private var openedOn: TimelineSelection?

    /// Picks an effect of a clip selected in the same turn, which the
    /// panel, hearing of the clip after, would otherwise clear.
    func open(effect: UUID, on selection: TimelineSelection) {
        openedOn = selection
        select(effect: effect)
    }

    /// The panel shows another clip: nothing in it is picked, but for what
    /// `open` picked with it.
    func selectionChanged(to selection: TimelineSelection?) {
        let isOpened = selection != nil && selection == openedOn
        openedOn = nil
        if !isOpened { clear() }
    }

    func isCollapsed(_ id: UUID) -> Bool { collapsed.contains(id) }

    func toggleCollapsed(_ id: UUID) {
        if collapsed.contains(id) { collapsed.remove(id) } else { collapsed.insert(id) }
    }

    func isCollapsed(_ section: ClipSection) -> Bool { collapsedSections.contains(section) }

    func toggleCollapsed(_ section: ClipSection) {
        if collapsedSections.contains(section) { collapsedSections.remove(section) } else { collapsedSections.insert(section) }
    }
}
