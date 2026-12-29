import CoreMedia
import SwiftUI

/// A keyframe as the lane draws it: where, which sides are eased, whether
/// it holds, and whether a Keyframing effect wrote it.
struct KeyframeMark: Hashable {
    var time: CMTime
    var easedIn: Bool
    var easedOut: Bool
    var isGenerated = false
    var holds = false
    /// The half of a diamond it is drawn as, where a clip's end and the
    /// next clip's start both have a keyframe; nil is a whole one.
    var half: KeyframeHalf?
    /// Whose it is, for a half: "end of Beach".
    var place: String?
    /// The only keyframe of its value, with no stretch to put an ease
    /// template on.
    var isAlone = false

    /// Names it among a lane's: two can be at one time, as halves.
    struct ID: Hashable {
        var time: CMTime
        var half: KeyframeHalf?
    }

    var id: ID { ID(time: time, half: half) }
}

/// Which clip's keyframe a half diamond at a cut is.
enum KeyframeHalf: Hashable {
    /// The clip ending there: the left half.
    case ending
    /// The clip starting there: the right half.
    case starting
}

extension AnimatedValue {
    var marks: [KeyframeMark] {
        keyframes.map {
            KeyframeMark(
                time: $0.time, easedIn: $0.easeIn != nil, easedOut: $0.easeOut != nil, isGenerated: $0.generatedBy != nil, holds: $0.hold,
                isAlone: keyframes.count == 1
            )
        }
    }
}

/// How a lane's keyframes are picked with others' and moved together, in
/// the lane's own times (see `LaneKeyframePicks`); nil where they aren't
/// picked, as on the timeline's volume rows.
struct KeyframePicking {
    var isPicked: (CMTime) -> Bool
    var click: (CMTime, SelectClick) -> Void
    /// A drag begins on a keyframe: picks it as the keys say, and says
    /// whether others move with it.
    var pressForDrag: (CMTime, SelectClick) -> Bool
    /// A step of a drag of the picked keyframes by a shift; what it is
    /// held to.
    var drag: (CMTime) -> CMTime
    /// The drag ends: made, or dropped.
    var endDrag: (Bool) -> Void
    /// How far the picked keyframes are drawn shifted while one of them is
    /// dragged.
    var shift: () -> CMTime?
    /// Moves the keyframe, with the others picked if it is one of them, a
    /// number of frames: VoiceOver's way to drag it.
    var nudge: (CMTime, Int) -> Void
}

/// Copying and pasting from the menu of one of a lane's keyframes.
struct KeyframeLaneClipboard {
    /// How many are copied from that one: the others picked with it too.
    var count: (KeyframeMark) -> Int = { _ in 1 }
    var copy: (KeyframeMark) -> Void
    /// Pastes on the lane, for a row of several clips on that keyframe's.
    var paste: (KeyframeMark) -> Void
}

/// A property's keyframes as diamonds under the layer's clips, each side
/// pinched like an hourglass where it is eased. Clicking a diamond moves
/// the playhead to it; dragging retimes it, snapping to frames, and
/// Option-dragging copies it there; its menu sets its ease. With
/// `picking`, a click also picks it (Command and Shift as everywhere), a
/// picked one is ringed, and dragging one of several picked moves them all.
struct KeyframeLane: View {
    let marks: [KeyframeMark]
    let currentTime: CMTime
    let pixelsPerSecond: CGFloat
    let width: CGFloat
    let height: CGFloat
    let snap: (CMTime) -> CMTime
    let onSeek: (CMTime) -> Void
    /// The keyframe, where to, and whether Option copies it instead.
    let onMove: (KeyframeMark, CMTime, Bool) -> Void
    let onDelete: (KeyframeMark) -> Void
    let onEase: (KeyframeMark, EaseChoice) -> Void
    /// The timeline's time at a time on the lane, for the timecode shown
    /// while a keyframe is dragged; the same time when the lane spans the
    /// timeline.
    var timelineTime: (CMTime) -> CMTime = { $0 }
    var picking: KeyframePicking?
    /// Copies the keyframe, with the others picked if it is one of them,
    /// and pastes the keyframes copied last on the lane at the playhead;
    /// nil where a lane doesn't offer it.
    var clipboard: KeyframeLaneClipboard?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.18)
                .allowsHitTesting(false)
            ForEach(marks, id: \.id) { mark in
                KeyframeDiamond(
                    mark: mark,
                    isAtPlayhead: mark.time == currentTime,
                    pixelsPerSecond: pixelsPerSecond,
                    height: height,
                    snap: snap,
                    onSeek: onSeek,
                    onMove: onMove,
                    onDelete: onDelete,
                    onEase: onEase,
                    timelineTime: timelineTime,
                    picking: picking,
                    clipboard: clipboard
                )
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }
}

/// A keyframe's mark: a diamond, with each eased side pinched in so the
/// two together read as an hourglass, and a hold keyframe's outgoing side
/// squared off, as in After Effects.
struct KeyframeMarkShape: Shape {
    var easedIn: Bool
    var easedOut: Bool
    var holds = false
    /// Only that half of it, a little apart from the other.
    var half: KeyframeHalf?

    func path(in rect: CGRect) -> Path {
        guard let half else { return whole(in: rect) }
        let gap = rect.width / 12
        return whole(in: rect).intersection(Path(half.side(of: rect).offsetBy(dx: half == .ending ? -gap : gap, dy: 0)))
    }

    private func whole(in rect: CGRect) -> Path {
        let pinch = rect.width * 0.18
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        if holds {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        } else if easedOut {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX + pinch, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        } else {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        if easedIn {
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.midX - pinch, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        } else {
            path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        }
        path.closeSubpath()
        return path
    }
}

extension KeyframeHalf {
    func side(of rect: CGRect) -> CGRect {
        CGRect(x: self == .ending ? rect.minX : rect.midX, y: rect.minY, width: rect.width / 2, height: rect.height)
    }
}

/// Where a keyframe's mark is pressed: all of its frame, or its half's
/// side, so each of two halves takes its own clicks.
private struct KeyframePressShape: Shape {
    var half: KeyframeHalf?

    func path(in rect: CGRect) -> Path { Path(half?.side(of: rect) ?? rect) }
}

/// Sets a keyframe's ease from a menu: the presets, and the templates in a
/// submenu.
struct KeyframeEaseMenuItems: View {
    /// Whether there is a stretch to put a template on.
    var hasStretch = true
    let onEase: (EaseChoice) -> Void

    var body: some View {
        KeyframeEasePresetItems { onEase(.preset($0)) }
        EaseTemplateMenu { onEase(.template($0, $1)) }
            .disabled(!hasStretch)
    }
}

/// The presets alone, as the Clip menu has them for the keyframes at the
/// playhead.
struct KeyframeEasePresetItems: View {
    let onEase: (KeyframeEase.Preset) -> Void

    var body: some View {
        ForEach(KeyframeEase.Preset.allCases) { preset in
            item(preset)
                .help(preset.detail)
        }
    }

    /// With its After Effects keys, which `TimelineView.handleKey` hears.
    @ViewBuilder
    private func item(_ preset: KeyframeEase.Preset) -> some View {
        let button = Button(preset.name) { onEase(preset) }
        switch preset {
        case .linear: button
        case .easyEase: button.keyboardShortcut(.f9, modifiers: [])
        case .easeIn: button.keyboardShortcut(.f9, modifiers: .shift)
        case .easeOut: button.keyboardShortcut(.f9, modifiers: [.command, .shift])
        case .hold: button.menuKey("h", modifiers: [.control, .option])
        }
    }
}

private struct KeyframeDiamond: View {
    let mark: KeyframeMark
    let isAtPlayhead: Bool
    let pixelsPerSecond: CGFloat
    let height: CGFloat
    let snap: (CMTime) -> CMTime
    let onSeek: (CMTime) -> Void
    /// The keyframe, where to, and whether Option copies it instead.
    let onMove: (KeyframeMark, CMTime, Bool) -> Void
    let onDelete: (KeyframeMark) -> Void
    let onEase: (KeyframeMark, EaseChoice) -> Void
    let timelineTime: (CMTime) -> CMTime
    let picking: KeyframePicking?
    let clipboard: KeyframeLaneClipboard?

    private var time: CMTime { mark.time }

    /// The timecode over the pointer while the keyframe is dragged.
    @Environment(DragTimecodeReadout.self) private var readout: DragTimecodeReadout?
    /// Scrolls the lanes with the keyframe held at an edge of them.
    @Environment(TimelineAutoScroll.self) private var autoScroll: TimelineAutoScroll?

    /// Where the diamond is dragged to, on its snapped frame. After a drop
    /// it stays there until the moved keyframe comes back from the project
    /// and replaces this diamond, so the old place never shows for a frame.
    @State private var dragX: CGFloat = 0
    /// Whether Option is held during the drag, which copies the keyframe.
    @State private var isCopying = false
    /// Whether the drag moves the other picked keyframes too: decided as
    /// it begins, nil before.
    @State private var movesGroup: Bool?
    /// Escape during the drag, which drops it.
    @State private var escape = EscapableDrag()
    /// VoiceOver's way to the templates, which are in the menu's submenu.
    @State private var showsTemplates = false

    private let size: CGFloat = 12

    var body: some View {
        let isPicked = picking?.isPicked(time) ?? false
        // Picked with one being dragged, it goes along.
        let shift = isPicked && movesGroup == nil ? picking?.shift().map { CGFloat($0.seconds) * pixelsPerSecond } ?? 0 : 0
        let x = CGFloat(time.seconds) * pixelsPerSecond + dragX + shift
        // A half dragged off its cut is a whole diamond.
        let shape = KeyframeMarkShape(
            easedIn: mark.easedIn, easedOut: mark.easedOut, holds: mark.holds, half: dragX == 0 ? mark.half : nil
        )
        shape
            .fill(isAtPlayhead ? Design.keyframe : mark.isGenerated ? Design.generatedKeyframe : Design.textSecondary)
            .overlay { shape.stroke(Color.black.opacity(0.45), lineWidth: 0.5) }
            .overlay { if isPicked { shape.stroke(Design.accent, lineWidth: 1.5).padding(-2.5) } }
            .frame(width: size, height: size)
            .frame(width: size + 6, height: height)
            // Option-dragged, the keyframe stays: a faint one where it is.
            .background {
                if isCopying, dragX != 0 {
                    KeyframeMarkShape(easedIn: mark.easedIn, easedOut: mark.easedOut, holds: mark.holds, half: mark.half)
                        .fill(Design.textTertiary.opacity(0.6))
                        .frame(width: size, height: size)
                        .offset(x: -dragX)
                }
            }
            .contentShape(KeyframePressShape(half: mark.half))
            .contentShape(.accessibility, KeyframePressShape(half: mark.half))
            .popover(isPresented: $showsTemplates) {
                EaseTemplatePopover { onEase(mark, .template($0, $1)) }
            }
            .offset(x: x - (size + 6) / 2)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { value in
                        guard abs(value.translation.width) >= 3, escape.follow(onEscape: cancelDrag) else { return }
                        if movesGroup == nil {
                            movesGroup = picking?.pressForDrag(time, SelectClick.current) ?? false
                            autoScroll?.begin()
                        }
                        drag(by: value.translation.width, pointer: value.location)
                        autoScroll?.track(pointerX: value.location.x) {
                            if !escape.isCancelled { drag(by: value.translation.width, pointer: value.location) }
                        }
                    }
                    .onEnded { value in
                        guard escape.end() else { return }
                        readout?.hide()
                        let target = target(value.translation.width + (movesGroup == nil ? 0 : autoScroll?.scrolled ?? 0))
                        autoScroll?.end()
                        let copying = isCopying
                        isCopying = false
                        CopyDragCursor.end()
                        let group = movesGroup == true
                        movesGroup = nil
                        if group {
                            picking?.endDrag(true)
                            Task { @MainActor in
                                // The moved diamonds arrive as diamonds of
                                // their own; in case the move was refused.
                                try? await Task.sleep(for: .milliseconds(500))
                                dragX = 0
                            }
                        } else if abs(value.translation.width) < 3 || target == time {
                            dragX = 0
                            if abs(value.translation.width) < 3 {
                                // A click picks it, as the keys say; a plain
                                // one also goes to it.
                                let click = SelectClick.current
                                picking?.click(time, click)
                                if click == .only { onSeek(time) }
                            }
                        } else if copying {
                            // The copy arrives as a diamond of its own.
                            onMove(mark, target, true)
                            dragX = 0
                        } else {
                            onMove(mark, target, false)
                            Task { @MainActor in
                                // In case the move was refused and this
                                // diamond stays.
                                try? await Task.sleep(for: .milliseconds(500))
                                dragX = 0
                            }
                        }
                    }
            )
            .contextMenu {
                KeyframeEaseMenuItems(hasStretch: !mark.isAlone) { onEase(mark, $0) }
                Divider()
                if let clipboard {
                    KeyframeClipboardMenuItems(
                        count: clipboard.count(mark), onCopy: { clipboard.copy(mark) }, onPaste: { clipboard.paste(mark) }
                    )
                    Divider()
                }
                Button("Delete Keyframe", role: .destructive) { onDelete(mark) }
            }
            .help([time.formatted, mark.place].compactMap { $0 }.joined(separator: ", "))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(mark.isGenerated ? "Generated keyframe" : "Keyframe") at \(time.formatted)\(mark.place.map { ", \($0)" } ?? "")")
            .accessibilityValue(
                [easeDescription, isPicked ? "selected" : nil, isAtPlayhead ? "at the playhead" : nil].compactMap { $0 }.joined(separator: ", ")
            )
            .accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton)
            .accessibilityHint(picking == nil ? "Moves the playhead to it" : "Selects it and moves the playhead to it")
            .accessibilityAction {
                picking?.click(time, .only)
                onSeek(time)
            }
            .accessibilityActions {
                if let picking {
                    Button(isPicked ? "Remove from selection" : "Add to selection") { picking.click(time, .toggle) }
                    Button("Move a frame earlier") { picking.nudge(time, -1) }
                    Button("Move a frame later") { picking.nudge(time, 1) }
                }
                ForEach(KeyframeEase.Preset.allCases) { preset in
                    Button(preset.name) { onEase(mark, .preset(preset)) }
                }
                if !mark.isAlone { Button("Choose an ease template") { showsTemplates = true } }
                if let clipboard {
                    Button("Copy keyframe") { clipboard.copy(mark) }
                    Button("Paste keyframes at playhead") { clipboard.paste(mark) }
                }
                Button("Delete keyframe") { onDelete(mark) }
            }
    }

    /// The keyframe dragged by `translation`, and what has been scrolled
    /// under it, with those picked with it.
    private func drag(by translation: CGFloat, pointer: CGPoint) {
        var target = target(translation + (autoScroll?.scrolled ?? 0))
        if movesGroup == true, let picking {
            target = CMTimeAdd(time, picking.drag(CMTimeSubtract(target, time)))
        } else {
            isCopying = CopyDragCursor.update()
        }
        dragX = CGFloat(CMTimeSubtract(target, time).seconds) * pixelsPerSecond
        readout?.show(timelineTime(target), from: timelineTime(time), pointer: pointer)
    }

    /// Escape during a drag: the keyframe, and any picked with it, go
    /// back, nothing moved or copied, and the rest of the drag is ignored.
    private func cancelDrag() {
        readout?.hide()
        autoScroll?.end()
        isCopying = false
        CopyDragCursor.end()
        if movesGroup == true { picking?.endDrag(false) }
        movesGroup = nil
        dragX = 0
    }

    private var easeDescription: String {
        if mark.holds { return mark.easedIn ? "eased in, holds" : "holds" }
        switch (mark.easedIn, mark.easedOut) {
        case (false, false): return "linear"
        case (true, false): return "eased in"
        case (false, true): return "eased out"
        case (true, true): return "eased in and out"
        }
    }

    private func target(_ translation: CGFloat) -> CMTime {
        snap(CMTimeAdd(time, CMTime(seconds: Double(translation / pixelsPerSecond), preferredTimescale: 48_000)))
    }
}
