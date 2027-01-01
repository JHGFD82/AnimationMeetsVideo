import CoreMedia

/// Where the playhead may be while a designer works on one clip: inside
/// it, however it is moved (docs/timeline.md, "In the designers"). The
/// player keeps to it (`PlaybackModel.hold(playheadTo:)`), so the rulers,
/// the arrows, the viewer's own controls and playing all do.
extension KeyframeGraphHUDs {
    /// What the open designer holds the playhead to; nil with none open, or
    /// with the Keyframe Designer let past its clip's ends.
    func designerHold() -> PlayheadHold? {
        !designsOnPicture && goesPastClip ? nil : designedStretch()
    }

    /// What of the timeline the open designer works on; nil with none open.
    private func designedStretch() -> PlayheadHold? {
        guard let key = designerKey, let timeline = project.timeline(id: key.timelineID),
              // The graph shows what the clip plays under transitions too.
              let clip = designsOnPicture
                ? project.clipAndLayer(key.clipID, in: key.timelineID)?.clip : project.playedClip(id: key.clipID, in: key.timelineID)
        else { return nil }
        let frame = timeline.frameDuration
        let start = timeline.snappedToFrame(clip.startOffset), end = timeline.snappedToFrame(clip.endOffset)
        let ofClip = CMTimeRange(start: start, end: CMTimeMaximum(end, CMTimeAdd(start, frame)))
        if let transitionDesign {
            // A transition runs over two clips, and is judged by what is on
            // either side of it.
            guard let span = project.transitionSpan(at: transitionDesign.edge, of: key.clipID, in: key.timelineID) else {
                return PlayheadHold(ofClip, frame: frame)
            }
            let around = TransitionCurveChart.shownRange(of: span, in: timeline)
            let from = timeline.snappedToFrame(around.start), to = timeline.snappedToFrame(around.end)
            return PlayheadHold(CMTimeRangeGetUnion(ofClip, otherRange: CMTimeRange(start: from, end: to)), frame: frame)
        }
        // A move that goes on into the next clip is timed to its first
        // frame in the graph, which shows it (`ClipSpanMarks`).
        return PlayheadHold(ofClip, frame: frame, withEnd: !designsOnPicture)
    }

    /// Holds the playhead to what the open designer works on, or lets it go
    /// with none open; with `bringing`, as one opens, sends it to what it
    /// works on too, held there or not.
    /// An edit that moves the ends leaves the playhead until it is moved.
    func holdPlayhead(bringing: Bool = false) {
        let hold = designerHold()
        guard hold != playheadHold || bringing else { return }
        playheadHold = hold
        guard let playback else { return }
        playback.hold(playheadTo: hold)
        let now = playback.isPlaying ? playback.currentTime : playhead
        if bringing, let inside = designedStretch()?.held(now), inside != now { onSeek(inside) }
    }
}
