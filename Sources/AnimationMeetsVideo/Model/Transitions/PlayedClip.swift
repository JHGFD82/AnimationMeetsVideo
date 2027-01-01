import CoreMedia

extension EditingProject {
    /// How far past its ends `clip` plays under transitions joining it to
    /// its neighbors: before its start, and after its end, as far as its
    /// footage goes (docs/transitions.md, "Transitions joining two clips").
    func playedReach(of clip: TimelineClip, among clips: [TimelineClip]) -> (head: CMTime, tail: CMTime) {
        let under = CompositionExporter.jointUnderlay(of: clip, among: clips, project: self)
        let head = CMTimeMaximum(joinedLead(of: clip, among: clips) ?? .zero, under.head)
        guard head > .zero || under.tail > .zero else { return (.zero, .zero) }
        let spare = spareFootage(outgoing: clip, incoming: clip)
        return (CMTimeMinimum(head, spare.head), CMTimeMinimum(under.tail, spare.tail))
    }

    /// `clip` drawn out to all that it plays, under its transitions too:
    /// what its keyframes play in. The clip itself with no transition
    /// joining it to another.
    func playedClip(_ clip: TimelineClip, among clips: [TimelineClip]) -> TimelineClip {
        let reach = playedReach(of: clip, among: clips)
        guard reach.head > .zero || reach.tail > .zero else { return clip }
        var played = clip
        if reach.tail > .zero { played.setTrailingEdge(at: CMTimeAdd(clip.endOffset, reach.tail)) }
        if reach.head > .zero { played.setLeadingEdge(at: CMTimeSubtract(clip.startOffset, reach.head)) }
        // An edge is settled by a hair at the trim's end, which mustn't
        // leave out a keyframe right on it.
        played.trimStart = CMTimeMinimum(played.trimStart, clip.trimStart)
        played.trimEnd = CMTimeMaximum(played.trimEnd, clip.trimEnd)
        return played
    }

    func playedClip(id clipID: UUID, in timelineID: UUID) -> TimelineClip? {
        clipAndLayer(clipID, in: timelineID).map { playedClip($0.clip, among: $0.layer.clips) }
    }
}
