import CoreMedia
import SwiftUI

/// The loop tool's handles on a looped clip's loop points, where one
/// iteration ends and the next begins: dragging one gives every iteration
/// the same new length, and the clip keeps its own (docs/clip-loop.md).
extension ClipBlockView {
    /// How wide the handle on a loop point is: narrower where iterations
    /// are, so there is room between two to grab the clip and move it.
    static func loopPointHandleWidth(forIterationWidth width: CGFloat) -> CGFloat {
        min(8, width / 3)
    }

    /// The indexes of the loop points of `clip` that have a handle: those in
    /// view, unless they are too close together to tell apart.
    static func draggableLoopPoints(
        of clip: TimelineClip, pixelsPerSecond: CGFloat, visibleX: ClosedRange<CGFloat>
    ) -> Range<Int> {
        guard clip.loop != nil, CGFloat(clip.placedIteration.seconds) * pixelsPerSecond >= ClipThumbnails.nearestRestarts else { return 0..<0 }
        func time(_ x: CGFloat) -> CMTime {
            CMTime(seconds: Double(x / pixelsPerSecond), preferredTimescale: EditingProject.audioPlacementTimescale)
        }
        // The view's sides are endless where they don't cut the clip.
        let start = CGFloat(clip.startOffset.seconds) * pixelsPerSecond, end = CGFloat(clip.endOffset.seconds) * pixelsPerSecond
        return clip.loopPointIndexes(from: time(max(start, visibleX.lowerBound)), to: time(min(end, visibleX.upperBound)))
    }

    /// A line on each loop point of the clip as it is drawn, and a handle
    /// over each of the clip's as it is in the project. Those stay put while
    /// one is dragged, so the drag isn't lost with its view when iterations
    /// get longer and there are fewer of them.
    @ViewBuilder
    func loopPointHandles(of shown: TimelineClip, fold: SourceFold?, liveX: CGFloat, liveWidth: CGFloat) -> some View {
        let points = Self.draggableLoopPoints(of: model.clip, pixelsPerSecond: model.pixelsPerSecond, visibleX: model.visibleX)
        if !points.isEmpty {
            if shown.loop != nil {
                let from = max(0, model.visibleX.lowerBound - liveX), to = min(liveWidth, model.visibleX.upperBound - liveX)
                ForEach(
                    ClipThumbnails.restarts(of: shown, folding: fold, pixelsPerSecond: model.pixelsPerSecond, from: from, width: to - from), id: \.self
                ) { x in
                    Rectangle()
                        .fill(Design.textOnColor.opacity(0.85))
                        .frame(width: 1.5, height: model.height)
                        .offset(x: liveX + x - 0.75)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            if let loopPointStop {
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(Design.footageLimit)
                    .frame(width: 3, height: model.height + 4)
                    .offset(x: CGFloat(loopPointStop.seconds) * model.pixelsPerSecond - 1.5, y: -2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            // VoiceOver has the clip's actions instead, and the keyboard the
            // Time rows' Iteration.
            ForEach(points, id: \.self) { index in
                if let time = model.clip.loopPoint(index) { loopPointHandle(index, at: time) }
            }
            .accessibilityHidden(true)
        }
    }

    private func loopPointHandle(_ index: Int, at time: CMTime) -> some View {
        let width = Self.loopPointHandleWidth(forIterationWidth: CGFloat(model.clip.placedIteration.seconds) * model.pixelsPerSecond)
        return Color.clear
            .frame(width: width, height: model.height)
            .contentShape(Rectangle())
            .timelinePointer(.sideways(.loop), .loopPoint)
            .offset(x: CGFloat(time.seconds) * model.pixelsPerSecond - width / 2)
            .gesture(
                // From no distance, so a click still selects the clip; the
                // drag begins past three points, as an edge's does.
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { value in
                        guard hypot(value.translation.width, value.translation.height) >= 3 else { return }
                        loopPointDragChanged(index, from: time, translation: value.translation.width, pointer: value.location)
                    }
                    .onEnded { _ in loopPointDragEnded() }
            )
            .help("Drag to change how long each iteration is")
    }

    private func loopPointDragChanged(_ index: Int, from time: CMTime, translation: CGFloat, pointer: CGPoint) {
        if drag.kind == nil { drag.begin(.loopPoint) { cancelDrag() } }
        guard !drag.isCancelledDrag else { return }
        if !isTrimming {
            isTrimming = true
            handlers.onDragging(true)
        }
        tellRefusal()
        let pulled = CMTimeAdd(time, timeDelta(translation))
        let snapped = handlers.snapTime(pulled)
        guard let edit = handlers.resolveLoopPoint(index, snapped ?? pulled) else { return }
        drag.iterationLength = edit.length
        // Every iteration is a whole number of frames, so a later point
        // can't always land on what it snapped to.
        let begins = model.clip.firstIterationStart ?? model.clip.startOffset
        let landed = CMTimeAdd(begins, CMTimeMultiply(edit.length, multiplier: Int32(clamping: index)))
        sendSnapIndicator(snapped.flatMap { CMTimeAbsoluteValue(CMTimeSubtract($0, landed)) <= SourceFold.tolerance ? $0 : nil })
        let stop = edit.isOutOfFootage ? landed : nil
        if loopPointStop != stop { loopPointStop = stop }
        showPreview(edit.clip)
        readout?.showLength(edit.length, from: model.clip.placedIteration, times: edit.clip.iterationsText, pointer: pointer)
    }

    private func loopPointDragEnded() {
        defer { drag.finish() }
        guard !drag.isCancelledDrag else { return }
        readout?.hide()
        sendSnapIndicator(nil)
        loopPointStop = nil
        if let preview, preview != model.clip, let length = drag.iterationLength {
            commitDrop { handlers.onSetIteration(length) }
        } else {
            if !isTrimming { clicked() }
            endDrop()
        }
        drag.iterationLength = nil
        if isTrimming {
            isTrimming = false
            handlers.onDragging(false)
        }
    }
}
