import CoreMedia
import SwiftUI

/// What VoiceOver reads of a clip on the timeline, and the edits it
/// offers in place of the drags.
extension ClipBlockView {
    // MARK: VoiceOver

    /// What the clip is: its name and kind.
    var accessibilityName: String {
        let kind = switch model.info {
        case .timeline(let timeline) where timeline.isPattern: "pattern"
        case .timeline: "nested timeline"
        case .adjustment: "adjustment clip"
        case .graphic(let title): title == nil ? "shape clip" : "text clip"
        case .media(let media) where media.kind == .audio || model.clip.streams == .audio: "audio clip"
        case .media(let media) where media.kind == .image: "still"
        case .media: "video clip"
        case nil: "missing clip"
        }
        return "\(model.info?.name ?? "Unknown"), \(kind)"
    }

    /// Where it is and what it carries, read after its name. Made each
    /// time the block is drawn, as a drag draws it at every step, so the
    /// timecodes, the costly part, are kept while they read the same.
    var accessibilityDescription: String {
        let times = timecodes.timecodes(of: model.clip, frameRate: model.frameRate)
        var parts = [
            "starts at \(times.start)",
            "\(times.duration) long",
        ]
        if model.isLocked { parts.insert("open in the Motion Designer, can't be edited here", at: 0) }
        if let iterations = model.clip.iterationsText { parts.append("looped, plays \(iterations) times") }
        if let transition = model.clip.transitionIn { parts.append("\(transition.kind.name) at the start") }
        if let transition = model.clip.transitionOut { parts.append("\(transition.kind.name) at the end") }
        if !model.clip.enabled { parts.append("turned off") }
        if model.hasLinkedAudio { parts.append("with its own sound") }
        if model.playsSound, model.clip.soundMuted { parts.append("sound muted") }
        if let reach = model.reach { parts.append("reaches \(reach.summary)") }
        if let sung = sungDescription { parts.append(sung) }
        if let time = musicPointTime(of: model.clip) { parts.append("tied to the music at \(time.timecode(frameRate: model.frameRate))") }
        let marked = placedMarkers(of: model.clip)
        if !marked.isEmpty {
            parts.append("marked at " + marked.map { marker in
                let time = marker.time.timecode(frameRate: model.frameRate)
                return marker.name.isEmpty ? time : "\(time), \(marker.name)"
            }.joined(separator: "; "))
        }
        return parts.joined(separator: ", ")
    }

    /// Where the clip is sung, by the timeline's timecode: what
    /// `ClipSungMarks` draws. Nil when it isn't marked.
    private var sungDescription: String? {
        guard model.marksSinging, case .media(let media) = model.info,
              let sung = SungRangesCache.shared.singing(in: media, starts: false)
        else { return nil }
        // At a scale of its own, so zooming doesn't change what is read.
        let scale: CGFloat = 50, clip = model.clip
        let width = CGFloat(clip.placedDuration.seconds) * scale
        let places = ClipBlockView.waveformFileTimes(of: clip, media: media, pixelsPerSecond: scale, inset: 0, width: width)
            .places(of: sung.ranges, width: width)
        guard !places.isEmpty else { return media.sungEdits == nil ? "no singing heard" : "not sung" }
        func timecode(_ x: CGFloat) -> String {
            CMTimeAdd(clip.startOffset, CMTime(seconds: Double(x / scale), preferredTimescale: 48_000)).timecode(frameRate: model.frameRate)
        }
        return "sung from " + places.map { "\(timecode($0.lowerBound)) to \(timecode($0.upperBound))" }.joined(separator: "; ")
    }

    /// Moves and trims a frame at a time, and the clip's menu, for VoiceOver.
    /// They go through the same placement rules as dragging.
    /// A clip open in the motion designer offers only what leaves it as it
    /// is.
    @ViewBuilder
    var accessibilityEditActions: some View {
        if model.isLocked {
            Button("Copy") { handlers.onClipboard(.copy) }
            if let piece = model.clip.footagePiece {
                Button("Show in assets") { NotificationCenter.default.post(name: .revealInBrowser, object: piece) }
            }
        } else {
            unlockedEditActions
        }
    }

    @ViewBuilder
    private var unlockedEditActions: some View {
        let frame = Timeline.frameDuration(for: model.frameRate)
        if model.isInGroup {
            if !model.hasNoTime {
                Button("Move selection one frame earlier") { _ = handlers.onMoveGroup(CMTimeSubtract(.zero, frame), nil) }
                Button("Move selection one frame later") { _ = handlers.onMoveGroup(frame, nil) }
            }
            Button("Move selection up a layer") { handlers.onMoveLayers(-1) }
            Button("Move selection down a layer") { handlers.onMoveLayers(1) }
        } else {
            if !model.hasNoTime {
                Button("Move one frame earlier") {
                    _ = handlers.onMove(CMTimeSubtract(model.clip.startOffset, frame), nil)
                }
                Button("Move one frame later") { _ = handlers.onMove(CMTimeAdd(model.clip.startOffset, frame), nil) }
            }
            Button("Move up a layer") { handlers.onMoveLayers(-1) }
            Button("Move down a layer") { handlers.onMoveLayers(1) }
        }
        if let onOpenNested = handlers.onOpenNested { Button(model.isPattern ? "Edit in pattern designer" : "Open timeline", action: onOpenNested) }
        if let piece = model.clip.footagePiece {
            Button("Show in assets") { NotificationCenter.default.post(name: .revealInBrowser, object: piece) }
        }
        if let onConformTimeline = handlers.onConformTimeline { Button("Conform timeline to clip", action: onConformTimeline) }
        Button(model.isInGroup ? "Remove from selection" : "Add to selection", action: handlers.onToggleInGroup)
        Button(model.clip.enabled ? "Turn off" : "Turn on") { handlers.onEditClip { [enabled = !model.clip.enabled] in $0.enabled = enabled } }
        if model.playsSound {
            Button(model.clip.soundMuted ? "Unmute sound" : "Mute sound") { handlers.onEditClip { [muted = !model.clip.soundMuted] in $0.soundMuted = muted } }
        }
        // Two, not the menu's 64 swatches: the color picker has its own.
        Button("Choose color…", action: handlers.onPickColor)
        if model.clip.color != nil { Button("Use default color") { handlers.onEditClip { $0.color = nil } } }
        Button(model.isInGroup ? "Cut selection" : "Cut") { handlers.onClipboard(.cut) }
        Button(model.isInGroup ? "Copy selection" : "Copy") { handlers.onClipboard(.copy) }
        Button(model.isInGroup ? "Duplicate selection" : "Duplicate") { handlers.onClipboard(.duplicate) }
        Button(model.isInGroup ? "Put selection in new timeline" : "Put in new timeline") { handlers.onClipboard(.nest) }
        if model.acceptsEffects || model.isInGroup {
            let from = model.isInGroup ? "New pattern from selection" : "New pattern from clip"
            Button(from) { handlers.onClipboard(.newPattern(hidingOriginals: false)) }
            Button("\(from), hiding the original\(model.isInGroup ? "s" : "")") { handlers.onClipboard(.newPattern(hidingOriginals: true)) }
        }
        markerEditActions(frame)
        if !model.hasNoTime {
            trimActions(frame)
            retimeActions(frame)
            if model.tool == .trim, !model.isInGroup { trimToolActions(frame) }
            if model.canLoop { loopActions(frame) }
        }
        if let transition = model.clip.transitionIn, model.joinedLead == nil {
            Button("Remove \(transition.kind.name) at start") { handlers.onRemoveTransition(.leading) }
        }
        if let transition = model.clip.transitionOut {
            Button("Remove \(transition.kind.name) at end") { handlers.onRemoveTransition(.trailing) }
        }
        if model.hasLinkedAudio, let onDetachAudio = handlers.onDetachAudio {
            Button("Detach audio", action: onDetachAudio)
        }
        if let onBeatMatch = handlers.onBeatMatch {
            Button("Beat match", action: onBeatMatch)
        }
        if let onRemoveBeats = handlers.onRemoveBeats {
            Button("Remove beats", action: onRemoveBeats)
        }
        if let corrected = correctedSinging, !model.isInGroup {
            Button("Start singing at playhead") { handlers.onSingingCommand(.start) }
            Button("End singing at playhead") { handlers.onSingingCommand(.end) }
            Button("Break in singing at playhead") { handlers.onSingingCommand(.pause) }
            Button("Not sung at playhead") { handlers.onSingingCommand(.remove) }
            if corrected { Button("Use detected singing") { handlers.onCorrectSinging(nil) } }
        }
        if let onAttachToMusic = handlers.onAttachToMusic {
            Button(model.clip.followsMusic ? "Stop following music" : "Follow music") { handlers.onEditClip { [follows = !model.clip.followsMusic] in $0.followsMusic = follows } }
            Button("Attach to music at playhead", action: onAttachToMusic)
        }
        if let onSetMusicPoint = handlers.onSetMusicPoint, let time = musicPointTime(of: model.clip) {
            let frame = Timeline.frameDuration(for: model.frameRate)
            Button("Music point one frame earlier") { onSetMusicPoint(clampedMusicPoint(CMTimeSubtract(time, frame))) }
            Button("Music point one frame later") { onSetMusicPoint(clampedMusicPoint(CMTimeAdd(time, frame))) }
        }
        if let onMaskDesign = handlers.onMaskDesign, model.acceptsEffects, !model.isInGroup {
            Button("Open in mask designer", action: onMaskDesign)
        }
        if !model.isInGroup {
            ForEach(handlers.effectDesigners) { kind in
                Button(kind.openAction) { handlers.onDesignEffect(kind) }
            }
            if model.clip.designedTransition() != nil {
                Button("Open in transition designer") { handlers.onDesignTransition(nil) }
            }
        }
        if let onAddFreezeFrame = handlers.onAddFreezeFrame {
            Button("Add freeze frame of clip", action: onAddFreezeFrame)
        }
        if let onMotionDesign = handlers.onMotionDesign {
            Button(model.isInGroup ? "Open selection in motion designer" : "Open in motion designer", action: onMotionDesign)
        }
        if let reach = model.reach {
            Button("Reach all layers below") { handlers.onSetReach(nil) }
            ForEach(reach.options) { option in
                Button("Reach down to \(option.name)") { handlers.onSetReach(option.id) }
            }
        }
    }

    /// The Arrow's drags of an edge, which break the iteration there off a
    /// looped clip.
    @ViewBuilder
    private func trimActions(_ frame: CMTime) -> some View {
        // In the source, by what plays a frame of the timeline away.
        let clip = model.clip
        Button("Trim start one frame earlier") { _ = handlers.onTrimStart(clip.sourceTime(atTimelineTime: CMTimeSubtract(clip.startOffset, frame))) }
        Button("Trim start one frame later") { _ = handlers.onTrimStart(clip.sourceTime(atTimelineTime: CMTimeAdd(clip.startOffset, frame))) }
        Button("Trim end one frame earlier") { _ = handlers.onTrimEnd(clip.sourceTime(atTimelineTime: CMTimeSubtract(clip.endOffset, frame))) }
        Button("Trim end one frame later") { _ = handlers.onTrimEnd(clip.sourceTime(atTimelineTime: CMTimeAdd(clip.endOffset, frame))) }
    }

    /// The Trim tool's drags, while it is out: the menu is long as it is.
    @ViewBuilder
    private func trimToolActions(_ frame: CMTime) -> some View {
        let earlier = CMTimeSubtract(.zero, frame)
        Button("Slip to footage one frame earlier") { _ = handlers.onSlip(earlier) }
        Button("Slip to footage one frame later") { _ = handlers.onSlip(frame) }
        Button("Slide one frame earlier") { makeTrimEdit(.slide, by: earlier) }
        Button("Slide one frame later") { makeTrimEdit(.slide, by: frame) }
        Button("Ripple start one frame earlier") { makeTrimEdit(.ripple(.leading), by: earlier) }
        Button("Ripple start one frame later") { makeTrimEdit(.ripple(.leading), by: frame) }
        Button("Ripple end one frame earlier") { makeTrimEdit(.ripple(.trailing), by: earlier) }
        Button("Ripple end one frame later") { makeTrimEdit(.ripple(.trailing), by: frame) }
        if model.cuts.leading {
            Button("Roll cut at start one frame earlier") { makeTrimEdit(.roll(.leading), by: earlier) }
            Button("Roll cut at start one frame later") { makeTrimEdit(.roll(.leading), by: frame) }
        }
        if model.cuts.trailing {
            Button("Roll cut at end one frame earlier") { makeTrimEdit(.roll(.trailing), by: earlier) }
            Button("Roll cut at end one frame later") { makeTrimEdit(.roll(.trailing), by: frame) }
        }
    }

    private func makeTrimEdit(_ edit: TrimEdit, by delta: CMTime) {
        if let reason = handlers.trimEditRefusal(edit) { return RefusalNotice.shared.tell(reason) }
        _ = handlers.onTrimEdit(edit, delta)
    }

    /// The Retime tool's drags: an edge moves and the speed follows.
    @ViewBuilder
    private func retimeActions(_ frame: CMTime) -> some View {
        Button("Retime start one frame earlier") { _ = handlers.onRetime(.leading, CMTimeSubtract(model.clip.startOffset, frame)) }
        Button("Retime start one frame later") { _ = handlers.onRetime(.leading, CMTimeAdd(model.clip.startOffset, frame)) }
        Button("Retime end one frame earlier") { _ = handlers.onRetime(.trailing, CMTimeSubtract(model.clip.endOffset, frame)) }
        Button("Retime end one frame later") { _ = handlers.onRetime(.trailing, CMTimeAdd(model.clip.endOffset, frame)) }
    }

    /// The Loop tool's drags: an edge by a frame, the end by an iteration,
    /// and the loop points by a frame more or less for each iteration.
    @ViewBuilder
    private func loopActions(_ frame: CMTime) -> some View {
        let clip = model.clip
        Button(clip.loop == nil ? "Loop once more" : "Loop one iteration more") {
            _ = handlers.onLoop(.trailing, CMTimeAdd(clip.endOffset, clip.placedIteration))
        }
        if let iterations = clip.iterations, iterations > 1 {
            Button("Loop one iteration fewer") { _ = handlers.onLoop(.trailing, CMTimeSubtract(clip.endOffset, clip.placedIteration)) }
        }
        if clip.loop != nil {
            Button("Make each iteration one frame longer") { _ = handlers.onSetIteration(CMTimeAdd(clip.placedIteration, frame)) }
            Button("Make each iteration one frame shorter") { _ = handlers.onSetIteration(CMTimeSubtract(clip.placedIteration, frame)) }
            Button(model.isInGroup ? "Break apart loops of selection" : "Break apart loop", action: handlers.onBreakApartLoop)
            Button(model.isInGroup ? "Remove loops of selection" : "Remove loop", action: handlers.onRemoveLoop)
        }
        Button("Loop start one frame earlier") { _ = handlers.onLoop(.leading, CMTimeSubtract(clip.startOffset, frame)) }
        Button("Loop start one frame later") { _ = handlers.onLoop(.leading, CMTimeAdd(clip.startOffset, frame)) }
        Button("Loop end one frame earlier") { _ = handlers.onLoop(.trailing, CMTimeSubtract(clip.endOffset, frame)) }
        Button("Loop end one frame later") { _ = handlers.onLoop(.trailing, CMTimeAdd(clip.endOffset, frame)) }
    }
}

/// A clip's start and length as timecode, for VoiceOver, kept while
/// they are the same. In a box, so keeping them redraws nothing.
@MainActor
final class ClipTimecodeCache {
    private struct Key: Equatable {
        var start: CMTime
        var duration: CMTime
        var frameRate: Double
    }

    private var key: Key?
    private var value = (start: "", duration: "")

    func timecodes(of clip: TimelineClip, frameRate: Double) -> (start: String, duration: String) {
        let key = Key(start: clip.startOffset, duration: clip.placedDuration, frameRate: frameRate)
        if key != self.key {
            self.key = key
            value = (clip.startOffset.timecode(frameRate: frameRate), clip.placedDuration.timecode(frameRate: frameRate))
        }
        return value
    }
}
