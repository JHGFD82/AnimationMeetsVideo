import AppKit
import CoreMedia
import SwiftUI

/// A transition joining two clips, drawn over the cut on top of both: the
/// shaded area is its curve, the line the cut. Click to select,
/// double-click to open it in the Transition Designer (a sound's, which
/// has none, expands below the layer instead), right-click for curves and
/// to expand it (its footage, and its sound when attached;
/// `TransitionSoundLane`), and drop another transition on it to swap kinds.
struct JoinedTransitionBridge: View {
    let joint: TransitionJoint
    let isSelected: Bool
    let pixelsPerSecond: CGFloat
    let height: CGFloat
    let onSelect: () -> Void
    let onEdit: () -> Void
    let onSetKind: (TransitionKind) -> Void
    /// Another transition is dragged over it, or off it; whether it can
    /// take that one's place.
    var onHoverTransition: (Bool) -> Bool = { _ in true }
    let onSetCurve: (TransitionCurve) -> Void
    let onRemove: () -> Void
    /// Opens the Transition Designer on it.
    var onDesign: () -> Void = {}
    /// Not on a pattern's timeline, as with the clips there.
    var opensOnDoubleClick = true
    /// The joint after an edit of its length, for the drag.
    let previewResize: (JointEdit) -> TransitionJoint?
    let onResize: (JointEdit) -> Void

    @State private var isDropTarget = false
    /// The joint as a side drag in progress leaves it.
    @State private var draft: (edit: JointEdit, joint: TransitionJoint)?
    /// Escape during a drag of a side, which drops it.
    @State private var escape = EscapableDrag()
    /// The transition's length over the pointer while a side is dragged.
    @Environment(DragTimecodeReadout.self) private var readout: DragTimecodeReadout?

    private var clicksHelp: String {
        guard opensOnDoubleClick else { return "right-click to expand its video and audio" }
        return joint.transition.kind.isAudio ? "double-click to expand it"
            : "double-click for the Transition Designer, right-click to expand its video and audio"
    }

    var body: some View {
        let joint = draft?.joint ?? self.joint
        let transition = joint.transition
        let x = joint.start.seconds * pixelsPerSecond
        let width = max(6, transition.duration.seconds * pixelsPerSecond)
        let cutX = joint.lead.seconds * pixelsPerSecond
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous)
                .fill(Color.black.opacity(0.45))
            TransitionWedge(curve: transition.curve, edge: .leading)
                .fill(Color.white.opacity(isSelected ? 0.32 : 0.22))
            Rectangle()
                .fill(Design.textOnColor.opacity(0.75))
                .frame(width: 1, height: height)
                .offset(x: cutX)
            Image(systemName: transition.kind.systemImage)
                .font(Design.Typeface.micro)
                .foregroundStyle(Design.textOnColor.opacity(0.9))
                .frame(width: width, height: height)
            sideHandle(.leading, atX: 0)
            sideHandle(.trailing, atX: width)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .overlay(
            RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous)
                .strokeBorder(isSelected || isDropTarget ? Design.accent : Design.textOnColor.opacity(0.6), lineWidth: isSelected || isDropTarget ? 1.5 : 1)
        )
        .contentShape(Rectangle())
        .gesture(TapGesture(count: 2).onEnded { if opensOnDoubleClick { (transition.kind.isAudio ? onEdit : onDesign)() } }.exclusively(before: TapGesture().onEnded(onSelect)))
        .contextMenu {
            let current = transition.curve.preset
            ForEach(TransitionCurve.Preset.allCases) { preset in
                Button {
                    onSetCurve(TransitionCurve(preset: preset))
                } label: {
                    if current == preset {
                        Label(preset.name, systemImage: "checkmark")
                    } else {
                        Text(preset.name)
                    }
                }
            }
            if !transition.kind.isAudio {
                EaseTemplateMenu(subject: .transition) { template, _ in onSetCurve(TransitionCurve(template)) }
            }
            Divider()
            Button("Expand Transition", action: onEdit)
            if !transition.kind.isAudio { Button("Transition Designer…", action: onDesign) }
            Button("Remove \(transition.kind.name)", action: onRemove)
        }
        .dropDestination(for: TransitionDragPayload.self) { payloads, _ in
            guard let payload = payloads.first else { return false }
            onSetKind(payload.kind)
            return true
        } isTargeted: {
            let canTake = onHoverTransition($0)
            isDropTarget = $0 && canTake
        }
        .help("\(transition.kind.name) joining two clips: drag a side to move that end, with Option both ends about its center, \(clicksHelp)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(transition.kind.name) joining two clips")
        .accessibilityValue("\(transition.duration.formatted) long, \(transition.curve.preset?.name ?? "custom curve")")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { onSelect() }
        .accessibilityActions {
            Button("Expand transition", action: onEdit)
            if !transition.kind.isAudio { Button("Open in transition designer", action: onDesign) }
            ForEach(TransitionCurve.Preset.allCases) { preset in
                Button("Use \(preset.name) curve") { onSetCurve(TransitionCurve(preset: preset)) }
            }
            Button("Remove \(transition.kind.name)", action: onRemove)
        }
        .offset(x: x)
    }

    /// A side of the transition, which a drag moves (`JointEdit.resized`).
    private func sideHandle(_ edge: TransitionEdge, atX x: CGFloat) -> some View {
        Rectangle()
            .fill(Color.clear)
            .frame(width: 6, height: height)
            .contentShape(Rectangle())
            .timelinePointer(.transitionLength, .transition)
            .offset(x: x - 3)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        guard escape.follow(onEscape: {
                            readout?.hide()
                            draft = nil
                        }) else { return }
                        let edit = JointEdit.resized(edge, by: CMTime(seconds: Double(value.translation.width / pixelsPerSecond), preferredTimescale: 600))
                        if let joint = previewResize(edit) {
                            draft = (edit, joint)
                            readout?.showLength(joint.transition.duration, from: self.joint.transition.duration, pointer: value.location)
                        }
                    }
                    .onEnded { _ in
                        guard escape.end() else { return }
                        readout?.hide()
                        if let draft { onResize(draft.edit) }
                        draft = nil
                    }
            )
    }
}

extension JointEdit {
    /// A drag of one end of a transition so far: that end alone moves, or
    /// with Option held both do, about its center.
    @MainActor static func resized(_ edge: TransitionEdge, by delta: CMTime) -> JointEdit {
        guard NSEvent.modifierFlags.contains(.option) else { return .resize(edge, delta) }
        return .widen(edge == .leading ? CMTimeSubtract(.zero, delta) : delta)
    }
}

/// The footage a joining transition draws on, opened under the layer by
/// Expand Transition in the transition's menu. The top row is the outgoing clip, the
/// bottom the incoming one; the faint parts are their spare footage past
/// the trims, which the transition plays. Drag the transition to move it
/// across the cut, either edge to move that end (with Option both, about its
/// center), and the cut line to roll the cut (trimming one clip as the other grows). Edits keep to
/// the spare footage and are committed when a drag ends.
struct TransitionFootageLane: View {
    let joint: TransitionJoint
    let frameRate: Double
    let outgoingName: String
    let incomingName: String
    let pixelsPerSecond: CGFloat
    let width: CGFloat
    let visibleX: ClosedRange<CGFloat>
    let preview: (JointEdit) -> TransitionJoint?
    let onCommit: (JointEdit) -> Void
    /// With the slip tool the cut line slips instead of rolling: its top
    /// half the outgoing clip's footage, its bottom half the incoming clip's.
    let tool: TimelineTool
    /// The clip a slip drag is changing, for the viewer; nil when it ends.
    let onTrimPreview: (TimelineClip?, TrimPreviewFrames) -> Void

    static let height: CGFloat = 68

    @State private var draft: (edit: JointEdit, joint: TransitionJoint)?
    /// Escape during a drag, which drops it.
    @State private var escape = EscapableDrag()
    /// The timecode over the pointer while the transition, an edge or the
    /// cut is dragged.
    @Environment(DragTimecodeReadout.self) private var readout: DragTimecodeReadout?

    private let rowHeight: CGFloat = 24
    private let handleWidth: CGFloat = 8

    private var shown: TransitionJoint { draft?.joint ?? joint }

    var body: some View {
        let joint = shown
        let cutX = x(joint.cut)
        let startX = x(joint.start)
        let endX = x(joint.end)
        let topY: CGFloat = 8, bottomY = 8 + rowHeight + 4

        ZStack(alignment: .topLeading) {
            // Outgoing clip, then its spare tail.
            bar(from: x(joint.outgoing.startOffset), to: cutX, y: topY, color: Design.ClipTone.video.color, opacity: 0.45, label: "Out: \(outgoingName)", alignLabel: .trailing)
            bar(from: cutX, to: x(CMTimeAdd(joint.cut, joint.spareTail)), y: topY, color: Design.ClipTone.video.color, opacity: 0.15,
                label: "spare \(joint.spareTail.compactTimecode(frameRate: frameRate))", alignLabel: .leading)
            // Incoming clip's spare head, then the clip.
            bar(from: x(CMTimeSubtract(joint.cut, joint.spareHead)), to: cutX, y: bottomY, color: Design.ClipTone.video.color, opacity: 0.15,
                label: "spare \(joint.spareHead.compactTimecode(frameRate: frameRate))", alignLabel: .trailing)
            bar(from: cutX, to: x(joint.incoming.endOffset), y: bottomY, color: Design.ClipTone.video.color, opacity: 0.45, label: "In: \(incomingName)", alignLabel: .leading)

            // The transition across both rows.
            RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous)
                .fill(Design.accent.opacity(0.18))
                .overlay(RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous).strokeBorder(Design.accent, lineWidth: 1.5))
                .frame(width: max(4, endX - startX), height: Self.height - 8)
                .contentShape(Rectangle())
                .offset(x: startX, y: 4)
                .gesture(drag { delta in .place(duration: self.joint.transition.duration, lead: CMTimeSubtract(self.joint.lead, delta)) })
                .help("Drag to move the transition across the cut")
            edgeHandle(atX: startX) { delta in .resized(.leading, by: delta) }
            edgeHandle(atX: endX) { delta in .resized(.trailing, by: delta) }

            // Like film under a window: dragging right brings earlier frames in.
            if tool == .slip {
                slipHandle(atX: cutX, y: 0, edit: { .slipOut(CMTimeSubtract(.zero, $0)) })
                    .help("Drag to slip the outgoing clip: the cut stays, its footage moves")
                slipHandle(atX: cutX, y: Self.height / 2, edit: { .slipIn(CMTimeSubtract(.zero, $0)) })
                    .help("Drag to slip the incoming clip: the cut stays, its footage moves")
            } else {
                cutHandle(atX: cutX)
            }
        }
        .frame(width: width, height: Self.height, alignment: .topLeading)
        .background(Design.Surface.well.color.opacity(0.7))
    }

    /// The cut, which rolls.
    private func cutHandle(atX cutX: CGFloat) -> some View {
            ZStack {
                Rectangle()
                    .fill(Color.white)
                    .frame(width: 2, height: Self.height)
                Capsule()
                    .fill(Color.white)
                    .frame(width: 8, height: 18)
            }
            .frame(width: 12, height: Self.height)
            .contentShape(Rectangle())
            .timelinePointer(.sideways(.arrow), .transition)
            .offset(x: cutX - 6)
            .gesture(drag { delta in .roll(delta) })
            .help("Drag to roll the cut: the transition draws on different footage")
    }

    /// Half of the cut line, for one clip's row, that slips that clip.
    private func slipHandle(atX cutX: CGFloat, y: CGFloat, edit: @escaping (CMTime) -> JointEdit) -> some View {
        ZStack {
            Rectangle()
                .fill(Design.snap)
                .frame(width: 2, height: Self.height / 2)
            Capsule()
                .fill(Design.snap)
                .frame(width: 8, height: 14)
        }
        .frame(width: 12, height: Self.height / 2)
        .contentShape(Rectangle())
        .timelinePointer(.sideways(.slip), .transition)
        .offset(x: cutX - 6, y: y)
        .gesture(drag(edit))
    }

    private func x(_ time: CMTime) -> CGFloat {
        time.seconds * pixelsPerSecond
    }

    /// A bar between two times, drawn only where it is on screen.
    private func bar(from minX: CGFloat, to maxX: CGFloat, y: CGFloat, color: Color, opacity: Double, label: String, alignLabel: Alignment) -> some View {
        let drawnMin = max(minX, visibleX.lowerBound - 4)
        let drawnMax = min(maxX, visibleX.upperBound + 4)
        let drawnWidth = max(0, drawnMax - drawnMin)
        return Text(label)
            .font(Design.Typeface.micro)
            .lineLimit(1)
            .foregroundStyle(Design.textSecondary)
            .padding(.horizontal, 4)
            .frame(width: drawnWidth, height: rowHeight, alignment: alignLabel)
            .clipped()
            .background(color.opacity(opacity))
            .overlay(Rectangle().strokeBorder(color.opacity(opacity + 0.3), lineWidth: 0.75))
            .offset(x: drawnMin, y: y)
            .opacity(drawnWidth > 0 ? 1 : 0)
            .allowsHitTesting(false)
    }

    private func edgeHandle(atX x: CGFloat, edit: @escaping (CMTime) -> JointEdit) -> some View {
        Rectangle()
            .fill(Color.clear)
            .frame(width: handleWidth, height: Self.height)
            .contentShape(Rectangle())
            .timelinePointer(.transitionLength, .transition)
            .offset(x: x - handleWidth / 2)
            .gesture(drag(edit))
            .help("Drag to move this end of the transition; with Option both ends move, about its center")
    }

    /// What the box over the pointer shows for `change` leaving `joint`:
    /// the transition's start when it moves, the cut when it rolls, the
    /// length when an end moves, and how far the footage went in a slip.
    private func showReading(of change: JointEdit, _ joint: TransitionJoint, pointer: CGPoint) {
        switch change {
        case .place: readout?.show(joint.start, from: self.joint.start, pointer: pointer)
        case .roll: readout?.show(joint.cut, from: self.joint.cut, pointer: pointer)
        case .resize, .widen: readout?.showLength(joint.transition.duration, from: self.joint.transition.duration, pointer: pointer)
        case .slipOut: readout?.showSlip(CMTimeSubtract(joint.outgoing.trimStart, self.joint.outgoing.trimStart), pointer: pointer)
        case .slipIn: readout?.showSlip(CMTimeSubtract(joint.incoming.trimStart, self.joint.incoming.trimStart), pointer: pointer)
        case .soundCrossfade: break
        }
    }

    /// A drag measured in time, previewed through the project's rules and
    /// committed when it ends.
    private func drag(_ edit: @escaping (CMTime) -> JointEdit) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
                guard escape.follow(onEscape: {
                    readout?.hide()
                    onTrimPreview(nil, .both)
                    draft = nil
                }) else { return }
                let delta = CMTime(seconds: Double(value.translation.width / pixelsPerSecond), preferredTimescale: 600)
                let change = edit(delta)
                guard let joint = preview(change) else { return }
                draft = (change, joint)
                switch change {
                case .slipOut: onTrimPreview(joint.outgoing, .both)
                case .slipIn: onTrimPreview(joint.incoming, .both)
                case .roll, .place, .resize, .widen, .soundCrossfade: break
                }
                showReading(of: change, joint, pointer: value.location)
            }
            .onEnded { _ in
                guard escape.end() else { return }
                readout?.hide()
                onTrimPreview(nil, .both)
                if let draft { onCommit(draft.edit) }
                draft = nil
            }
    }
}
