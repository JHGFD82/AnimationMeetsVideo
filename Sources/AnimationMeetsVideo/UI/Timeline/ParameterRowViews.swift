import AppKit
import CoreMedia
import SwiftUI

// A layer's parameter rows in the timeline (see docs/parameter-rows.md):
// in the names column, each effect as a row with an arrow and its
// controls under it, each with its value at the playhead, its stopwatch
// and keyframe buttons and a menu; under the clips, each control's
// keyframes as diamonds, in the timeline's time.

enum ParameterRowMetrics {
    /// An effect's row, which holds its arrow and name.
    static let groupHeight: CGFloat = 20
    /// A control's row.
    static let rowHeight: CGFloat = 24

    /// How tall a layer's rows are, effects closed by `isClosed` showing
    /// only their own row.
    static func height(of groups: [ParameterRowGroup], isClosed: (String) -> Bool) -> CGFloat {
        groups.reduce(0) { total, group in
            total + groupHeight + (isClosed(group.effectKey) ? 0 : CGFloat(group.rows.count) * rowHeight)
        }
    }
}

/// A layer's parameter rows in the names column.
struct ParameterRowHeaders: View {
    let groups: [ParameterRowGroup]
    let isClosed: (String) -> Bool
    /// Opens or closes an effect's rows; with every other effect's too when
    /// Option is held, as in the Finder.
    let onToggle: (_ effectKey: String, _ all: Bool) -> Void
    /// What a row shows and changes at the playhead.
    let state: (TimelineParameterRow) -> ParameterRowState
    let onSetComponent: (TimelineParameterRow, Int, Double) -> Void
    let onToggleAnimated: (TimelineParameterRow) -> Void
    let onToggleKeyframe: (TimelineParameterRow) -> Void
    let onRemove: (TimelineParameterRow) -> Void
    let onSeek: (CMTime) -> Void
    /// The playhead, snapped to a frame.
    let time: CMTime
    /// Copies the row's keyframes on the first clip it acts on that has
    /// some, and pastes the keyframes copied last on every clip it acts on.
    var onCopyKeyframes: (TimelineParameterRow) -> Void = { _ in }
    var onPasteKeyframes: (TimelineParameterRow) -> Void = { _ in }
    /// Opens the Keyframe Designer on the row's control.
    var onDesign: (TimelineParameterRow) -> Void = { _ in }
    /// Not on a pattern's timeline, as with its clips.
    var opensOnDoubleClick = true

    var body: some View {
        // Tab goes from value to value within this panel.
        panelContent.numericFieldTabOrder()
    }

    @ViewBuilder private var panelContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(groups) { group in
                let closed = isClosed(group.effectKey)
                HStack(spacing: 4) {
                    DisclosureChevron(isExpanded: !closed, label: "\(group.name)'s rows") {
                        onToggle(group.effectKey, NSEvent.modifierFlags.contains(.option))
                    }
                    Text(group.name)
                        .font(Design.Typeface.label)
                        .foregroundStyle(Design.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 30)
                .frame(height: ParameterRowMetrics.groupHeight)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(group.name)
                .accessibilityValue(closed ? "Closed" : "Open")
                .accessibilityAction(named: closed ? "Open" : "Close") { onToggle(group.effectKey, false) }
                if !closed {
                    ForEach(group.rows) { row in
                        controlRow(row)
                    }
                }
            }
        }
    }

    private func controlRow(_ row: TimelineParameterRow) -> some View {
        let shown = state(row)
        let lowercase = row.name.lowercased()
        return HStack(spacing: 4) {
            AnimateToggle(name: lowercase, isAnimated: shown.isAnimated) { onToggleAnimated(row) }
                .disabled(shown.actingClipCount == 0)
            Text(row.name)
                .font(Design.Typeface.label)
                .foregroundStyle(Design.textSecondary)
                .lineLimit(1)
                .frame(width: 92, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { if shown.canDesign, opensOnDoubleClick { onDesign(row) } }
                .help(shown.canDesign && opensOnDoubleClick ? "\(row.name): double-click for the Keyframe Designer" : row.name)
            if let values = shown.values {
                ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                    NumericField(
                        value: value, unit: shown.unit, fractionDigits: shown.dragStep < 1 ? 2 : 1, dragStep: shown.dragStep,
                        dragRange: shown.range, accessibilityName: values.count > 1 ? "\(row.name) \(shown.componentNames[safe: index] ?? "")" : row.name
                    ) { newValue in
                        onSetComponent(row, index, newValue)
                    }
                    .frame(width: values.count > 2 ? 40 : 56, alignment: .leading)
                }
            } else {
                Text(shown.actingClipCount == 0 ? "—" : "Mixed")
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textTertiary)
                    .help(shown.actingClipCount == 0
                          ? "No clip with this setting is under the playhead or selected"
                          : "The clips it changes differ here")
                    .accessibilityLabel("\(row.name), \(shown.actingClipCount == 0 ? "no clip" : "mixed")")
            }
            Spacer(minLength: 4)
            if !shown.keyframeTimes.isEmpty {
                KeyframeNavigator(name: lowercase, keyframeTimes: shown.keyframeTimes, time: time, onSeek: onSeek) { onToggleKeyframe(row) }
            }
            Menu {
                rowMenu(row, shown)
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Design, copy or paste keyframes, or take the row off the timeline")
            .accessibilityLabel("\(row.name) options")
        }
        .padding(.leading, 34)
        .padding(.trailing, 8)
        .frame(height: ParameterRowMetrics.rowHeight)
        .contextMenu { rowMenu(row, shown) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(row.name)
        .accessibilityActions {
            if shown.canDesign { Button("Open in keyframe designer") { onDesign(row) } }
            Button("Remove from Timeline") { onRemove(row) }
        }
    }

    @ViewBuilder
    private func rowMenu(_ row: TimelineParameterRow, _ shown: ParameterRowState) -> some View {
        Button("Keyframe Designer…") { onDesign(row) }
            .disabled(!shown.canDesign)
        Divider()
        Button("Copy Keyframes") { onCopyKeyframes(row) }
            .disabled(!shown.isAnimated)
        KeyframeClipboardMenuItems(count: 0, onCopy: {}, onPaste: { onPasteKeyframes(row) })
            .disabled(shown.actingClipCount == 0)
        Divider()
        Button("Remove from Timeline") { onRemove(row) }
    }
}

/// What a parameter row shows at the playhead, worked out by the timeline.
struct ParameterRowState {
    /// Its value at the playhead, or nil when the clips it acts on differ
    /// or there are none.
    var values: [Double]?
    var actingClipCount: Int
    /// Whether the Keyframe Designer can make its keyframes.
    var canDesign = false
    var isAnimated: Bool
    /// Every keyframe of every clip on the row, in the timeline's time.
    var keyframeTimes: [CMTime]
    var unit: String
    var dragStep: Double
    var range: ClosedRange<Double>?
    var componentNames: [String]
}

/// A layer's parameter rows under its clips: each control's keyframes of
/// every clip on its row, in the timeline's time, to click, drag and
/// delete as on a volume row.
struct ParameterRowLanes: View {
    let groups: [ParameterRowGroup]
    let isClosed: (String) -> Bool
    /// Each row's keyframes, and the clip and source time each is at.
    let lane: (TimelineParameterRow) -> ParameterLaneMarks
    let currentTime: CMTime
    let pixelsPerSecond: CGFloat
    let width: CGFloat
    let snap: (CMTime) -> CMTime
    let onSeek: (CMTime) -> Void
    /// Changes one clip's keyframes of a row, in its source time.
    let onEdit: (TimelineParameterRow, UUID, (inout AnimatedValue<ComponentValue>) -> Void) -> Void
    /// Copies one keyframe of a clip's, at its source time, and pastes the
    /// keyframes copied last on a clip; nil offers neither.
    var clipboard: (copy: (TimelineParameterRow, UUID, CMTime) -> Void, paste: (TimelineParameterRow, UUID) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(groups) { group in
                Color.clear.frame(width: width, height: ParameterRowMetrics.groupHeight)
                if !isClosed(group.effectKey) {
                    ForEach(group.rows) { row in
                        let marks = lane(row)
                        KeyframeLane(
                            marks: marks.marks,
                            currentTime: currentTime,
                            pixelsPerSecond: pixelsPerSecond,
                            width: width,
                            height: ParameterRowMetrics.rowHeight,
                            snap: snap,
                            onSeek: onSeek,
                            onMove: { from, to, copy in
                                guard let at = marks.places[from.id] else { return }
                                let target = at.clip.shownSourceTime(atTimelineTime: to, frame: marks.frame)
                                onEdit(row, at.clip.id) { $0.moveKeyframe(at: at.source, to: target, copying: copy) }
                            },
                            onDelete: { mark in
                                guard let at = marks.places[mark.id] else { return }
                                onEdit(row, at.clip.id) { $0.removeKeyframe(at: at.source) }
                            },
                            onEase: { mark, choice in
                                guard let at = marks.places[mark.id] else { return }
                                onEdit(row, at.clip.id) { $0.applyEase(choice, at: [at.source]) }
                            },
                            clipboard: clipboard.map { clipboard in
                                KeyframeLaneClipboard(
                                    copy: { mark in if let at = marks.places[mark.id] { clipboard.copy(row, at.clip.id, at.source) } },
                                    paste: { mark in if let at = marks.places[mark.id] { clipboard.paste(row, at.clip.id) } }
                                )
                            }
                        )
                    }
                }
            }
        }
    }
}

/// A row's keyframes as its lane draws them, in the timeline's time, and
/// the clip and source time each of them is at.
struct ParameterLaneMarks {
    private(set) var marks: [KeyframeMark] = []
    private(set) var places: [KeyframeMark.ID: (clip: TimelineClip, source: CMTime)] = [:]
    /// The timeline's frame, for where a source time is shown.
    let frame: CMTime

    /// Those of `clips` for `key`, each where it plays, only those inside
    /// the clip's trim. Where two clips' keyframes fall at one time, as one
    /// on a clip's end and one on the next clip's first frame do, each is
    /// half a diamond: the earlier clip's the left, the later's the right,
    /// named by their clips (`name`).
    init(_ key: ParameterRowKey, of clips: [TimelineClip], frame: CMTime, name: (TimelineClip) -> String) {
        self.frame = frame
        // Where a whole diamond is, by its time.
        var whole: [CMTime: Int] = [:]
        for clip in clips.sorted(by: { $0.startOffset < $1.startOffset }) {
            guard let parameter = clip.parameter(key) else { continue }
            for mark in parameter.control.number.marks where mark.time >= clip.trimStart && mark.time <= clip.trimEnd {
                var placed = mark
                placed.time = clip.timelineTime(forShownSourceTime: mark.time, frame: frame)
                if let other = whole[placed.time], let ending = places[marks[other].id], ending.clip.id != clip.id {
                    places[marks[other].id] = nil
                    marks[other].half = .ending
                    marks[other].place = "end of \(name(ending.clip))"
                    places[marks[other].id] = ending
                    whole[placed.time] = nil
                    placed.half = .starting
                    placed.place = "start of \(name(clip))"
                } else {
                    whole[placed.time] = marks.count
                }
                guard places[placed.id] == nil else { continue }
                marks.append(placed)
                places[placed.id] = (clip, mark.time)
            }
        }
        marks.sort { ($0.time, $0.half == .starting ? 1 : 0) < ($1.time, $1.half == .starting ? 1 : 0) }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
