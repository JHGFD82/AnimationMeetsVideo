import CoreMedia
import Foundation

/// Names an edit for the Edit menu by comparing the project before and
/// after it, as `ProjectHistory` finds edits: what was done and to what,
/// such as "Undo Trim End of Scene 23 of video.mp4" or "Undo Change Blur
/// Radius on Scene 4 of interview.mov". A clip is named by the scene of
/// its video it plays, once the video's scenes are found, and by its file
/// otherwise. No call site has to say what it did, so a new kind of edit
/// still gets a name, if only a general one ("Edit Scene 4 of …").
///
/// Each step also has an identity that is never shown: a hash of what was
/// done and the IDs of what it was done to. Quick changes merge into one
/// undo step only when their identities match, so the same control
/// stepped by the arrow keys is one step, while the same edit to two
/// clips, or two edits to one clip, are always two, even when their names
/// read the same (two clips of one scene).
enum ProjectChange {
    struct Step: Equatable {
        /// For the Edit menu: "Undo" and "Redo" go before it.
        let name: String
        /// What was done and to which things, hashed; equal only for the
        /// same edit to the same things.
        let identity: Int
    }

    /// The scenes of a video asset in a project, in order, or nil while
    /// they aren't known (see `EditingProject.scenes(ofAsset:track:)`).
    typealias SceneLookup = (EditingProject, UUID) -> [SceneRange]?

    /// File names longer than this are shortened in the middle, keeping
    /// the extension: "A very long name of…take 3.mp4".
    static let longestFileName = 32

    /// What the change from `before` to `after` did, or nil when nothing
    /// changed. `scenes` finds the scenes clips are named by.
    static func step(from before: EditingProject, to after: EditingProject, scenes: SceneLookup? = nil) -> Step? {
        guard let found = Describer(scenes: scenes).describe(before, after) else { return nil }
        var hasher = Hasher()
        hasher.combine(found.what)
        for id in found.ids { hasher.combine(id) }
        return Step(name: found.name, identity: hasher.finalize())
    }

    /// `name` no longer than `longestFileName`, cut in the middle of the
    /// part before the extension.
    static func shortened(fileName name: String) -> String {
        guard name.count > longestFileName else { return name }
        let ext = (name as NSString).pathExtension
        let suffix = ext.isEmpty ? "" : "." + ext
        let base = ext.isEmpty ? name : String(name.dropLast(suffix.count))
        let room = max(longestFileName - suffix.count - 1, 2)
        let head = (room * 2) / 3
        return base.prefix(head) + "…" + base.suffix(room - head) + suffix
    }

    static func quoted(_ name: String) -> String {
        "\u{201C}\(name)\u{201D}"
    }
}

// MARK: - Describing

/// A step before it is hashed: its name, a token for the kind of edit,
/// and the IDs of what it changed, in a stable order.
private struct Found {
    let name: String
    let what: String
    let ids: [UUID]
}

/// An edit to one clip, named with a place for which clip ("%@"), so the
/// same edit to several clips can be named together.
private struct ClipEdit {
    let template: String
    let what: String
    /// What inside the clip it changed, such as an effect and control.
    var ids: [UUID] = []

    func name(for label: String) -> String {
        template.replacingOccurrences(of: "%@", with: label)
    }
}

private struct PlacedClip {
    let clip: TimelineClip
    let layerID: UUID
}

private struct Describer {
    let scenes: ProjectChange.SceneLookup?

    private func quoted(_ name: String) -> String { ProjectChange.quoted(name) }

    func describe(_ before: EditingProject, _ after: EditingProject) -> Found? {
        if before.timelines != after.timelines {
            return timelinesChange(before, after)
        }
        if let found = creditsChange(before, after) {
            return found
        }
        if let found = keywordChange(before, after) {
            return found
        }
        if before.clips != after.clips {
            return mediaChange(before.clips, after.clips)
        }
        if before.clipBin != after.clipBin {
            return clipBinChange(before, after)
        }
        if before.name != after.name {
            return Found(name: "Rename Project to \(quoted(after.name))", what: "rename-project", ids: [])
        }
        if before != after { return Found(name: "Change Project Settings", what: "project-settings", ids: []) }
        return nil
    }

    // MARK: Clip bin

    /// Clips put in the bin or taken out of it, with nothing else changed:
    /// one used on a timeline is named for the timeline's change.
    private func clipBinChange(_ before: EditingProject, _ after: EditingProject) -> Found {
        let added = after.clipBin.filter { clip in !before.clipBin.contains { $0.id == clip.id } }
        let removed = before.clipBin.filter { clip in !after.clipBin.contains { $0.id == clip.id } }
        func label(_ clips: [BinClip], _ project: EditingProject) -> String {
            guard clips.count == 1, let media = project.mediaClip(id: clips[0].assetID) else { return "\(clips.count) Clips" }
            return fileLabel(media)
        }
        switch (added.isEmpty, removed.isEmpty) {
        case (false, true):
            return Found(name: "Add \(label(added, after)) to Clip Bin", what: "add-to-clip-bin", ids: added.map(\.id))
        case (true, false):
            return Found(name: "Remove \(label(removed, before)) from Clip Bin", what: "remove-from-clip-bin", ids: removed.map(\.id))
        default:
            return Found(name: "Change Clip Bin", what: "clip-bin", ids: (added + removed).map(\.id))
        }
    }

    // MARK: Labels

    /// A media file as named in steps: its file name, shortened when long.
    private func fileLabel(_ media: MediaClip) -> String {
        ProjectChange.shortened(fileName: media.url?.lastPathComponent ?? media.name)
    }

    /// A clip as named in steps: the scene or scenes of its video it plays
    /// ("Scene 23 of video.mp4", "Scenes 3–5 of video.mp4"), its file
    /// while the scenes aren't known, or what else it plays.
    private func clipLabel(_ clip: TimelineClip, in project: EditingProject) -> String {
        guard case .media(let assetID) = clip.source, let media = project.mediaClip(id: assetID) else {
            return quoted(project.resolvedInfo(for: clip)?.name ?? "Clip")
        }
        let file = fileLabel(media)
        guard let ranges = scenes?(project, assetID), ranges.count > 1 else { return file }
        let start = clip.playedRange.start, end = clip.playedRange.end
        // The scenes it overlaps; touching a scene at an edge isn't playing it.
        let played = ranges.indices.filter { ranges[$0].end > start && ranges[$0].start < end }
        guard let first = played.first, let last = played.last else { return file }
        return first == last ? "Scene \(first + 1) of \(file)" : "Scenes \(first + 1)–\(last + 1) of \(file)"
    }

    /// One clip, or how many: "Scene 4 of video.mp4", "3 Clips".
    private func clipsLabel(_ clips: [PlacedClip], in project: EditingProject) -> String {
        clips.count == 1 ? clipLabel(clips[0].clip, in: project) : "\(clips.count) Clips"
    }

    // MARK: Sections

    /// A change to one section is named for it, so the Edit menu says which
    /// section Undo brings back or takes away: "Delete Section “Chorus”".
    private func sectionsChange(_ old: [TimelineSection], _ new: [TimelineSection], in timeline: Timeline) -> Found {
        let oldByID = Dictionary(uniqueKeysWithValues: old.map { ($0.id, $0) })
        let newByID = Dictionary(uniqueKeysWithValues: new.map { ($0.id, $0) })
        let added = new.filter { oldByID[$0.id] == nil }
        let removed = old.filter { newByID[$0.id] == nil }
        let changed = new.compactMap { section in oldByID[section.id].flatMap { $0 != section ? ($0, section) : nil } }
        switch (added.count, removed.count, changed.count) {
        case (1, 0, 0):
            return Found(name: "Add Section \(quoted(added[0].name))", what: "add-section", ids: [added[0].id])
        case (0, 1, 0):
            return Found(name: "Delete Section \(quoted(removed[0].name))", what: "delete-section", ids: [removed[0].id])
        case (0, 0, 1):
            let (was, now) = changed[0]
            var remarked = was
            remarked.markers = now.markers
            if remarked == now {
                let edit = markersEdit(was.markers, now.markers)
                return Found(name: edit.name(for: "Section \(quoted(now.name))"), what: "section-" + edit.what, ids: [now.id] + edit.ids)
            }
            var recolored = was
            recolored.color = now.color
            if recolored == now {
                return Found(name: "Change Color of Section \(quoted(now.name))", what: "section-color", ids: [now.id])
            }
            if was.followsMusic != now.followsMusic {
                let name = now.followsMusic ? "Make Section \(quoted(now.name)) Follow Music" : "Stop Section \(quoted(now.name)) Following Music"
                return Found(name: name, what: "section-music", ids: [now.id])
            }
            if was.name != now.name, was.start == now.start, was.end == now.end {
                return Found(name: "Rename Section \(quoted(was.name)) to \(quoted(now.name))", what: "rename-section", ids: [now.id])
            }
            if was.duration == now.duration, was.name == now.name {
                return Found(name: "Move Section \(quoted(now.name))", what: "move-section", ids: [now.id])
            }
            if was.name == now.name {
                return Found(name: "Resize Section \(quoted(now.name))", what: "resize-section", ids: [now.id])
            }
            return Found(name: "Edit Section \(quoted(now.name))", what: "edit-section", ids: [now.id])
        case (0, 0, _) where changed.allSatisfy({ $0.0.followsMusic != $0.1.followsMusic }):
            let follow = changed.contains { $0.1.followsMusic }
            return Found(name: follow ? "Make Sections Follow Music" : "Stop Sections Following Music", what: "sections-music", ids: [timeline.id])
        case (0, let count, 0) where count > 1:
            return Found(name: "Delete \(count) Sections", what: "delete-sections", ids: removed.map(\.id))
        case (0, 0, let count) where count > 1 && changed.allSatisfy({ $0.0.placed(like: $0.1) == $0.1 }):
            return Found(name: "Move \(count) Sections", what: "move-sections", ids: changed.map(\.1.id))
        case (0, 0, let count) where count > 1 && changed.allSatisfy({ $0.0.colored(like: $0.1) == $0.1 }):
            return Found(name: "Change Color of \(count) Sections", what: "sections-color", ids: changed.map(\.1.id))
        default:
            return Found(name: "Edit Sections of \(quoted(timeline.name))", what: "sections", ids: [timeline.id])
        }
    }

    // MARK: Markers

    /// A change to the markers of one thing, named with a place for what
    /// that is ("%@"): "Add Marker to Section “Chorus”".
    private func markersEdit(_ old: [TimelineMarker], _ new: [TimelineMarker]) -> ClipEdit {
        let added = new.filter { marker in !old.contains { $0.id == marker.id } }
        let removed = old.filter { marker in !new.contains { $0.id == marker.id } }
        let changed = new.compactMap { marker in old.first { $0.id == marker.id && $0 != marker }.map { ($0, marker) } }
        switch (added.count, removed.count, changed.count) {
        case (1, 0, 0): return ClipEdit(template: "Add Marker to %@", what: "add-marker", ids: [added[0].id])
        case (0, 1, 0): return ClipEdit(template: "Delete Marker from %@", what: "delete-marker", ids: [removed[0].id])
        case (0, 0, 1):
            let (was, now) = changed[0]
            return was.time == now.time
                ? ClipEdit(template: "Rename Marker on %@", what: "rename-marker", ids: [now.id])
                : ClipEdit(template: "Move Marker on %@", what: "move-marker", ids: [now.id])
        default: return ClipEdit(template: "Edit Markers on %@", what: "markers")
        }
    }

    // MARK: Timelines

    private func timelinesChange(_ before: EditingProject, _ after: EditingProject) -> Found {
        let beforeIDs = before.timelines.map(\.id)
        let afterIDs = after.timelines.map(\.id)
        if let added = after.timelines.first(where: { !beforeIDs.contains($0.id) }) {
            return Found(name: "New Timeline \(quoted(added.name))", what: "new-timeline", ids: [added.id])
        }
        if let removed = before.timelines.first(where: { !afterIDs.contains($0.id) }) {
            return Found(name: "Delete Timeline \(quoted(removed.name))", what: "delete-timeline", ids: [removed.id])
        }
        // A change reaching into several timelines at once, such as putting
        // clips in a new nested timeline, is named by the first.
        for new in after.timelines {
            guard let old = before.timeline(id: new.id), old != new else { continue }
            return timelineChange(old, new, before: before, after: after)
        }
        return Found(name: "Reorder Timelines", what: "reorder-timelines", ids: [])
    }

    private func timelineChange(_ old: Timeline, _ new: Timeline, before: EditingProject, after: EditingProject) -> Found {
        if old.name != new.name {
            return Found(name: "Rename Timeline to \(quoted(new.name))", what: "rename-timeline", ids: [new.id])
        }
        if old.frameSize != new.frameSize || old.frameRate != new.frameRate || old.colorSpace != new.colorSpace {
            return Found(name: "Change Settings of \(quoted(new.name))", what: "timeline-settings", ids: [new.id])
        }
        let oldClips = clipsByID(old)
        let newClips = clipsByID(new)
        let added = new.layers.flatMap(\.clips).filter { oldClips[$0.id] == nil }.compactMap { newClips[$0.id] }
        let removed = old.layers.flatMap(\.clips).filter { newClips[$0.id] == nil }.compactMap { oldClips[$0.id] }
        if !added.isEmpty || !removed.isEmpty {
            return clipsAddedOrRemoved(added: added, removed: removed, in: new, before: before, after: after)
        }
        if old.layers.map(\.id) != new.layers.map(\.id) {
            return layersChange(old, new, project: before, after: after)
        }
        if old.markers != new.markers {
            let edit = markersEdit(old.markers, new.markers)
            return Found(name: edit.name(for: quoted(new.name)), what: "timeline-" + edit.what, ids: [new.id] + edit.ids)
        }

        // Clips that changed in place, in timeline order.
        let changed = new.layers.flatMap(\.clips).compactMap { clip -> (old: PlacedClip, new: PlacedClip)? in
            guard let was = oldClips[clip.id], let now = newClips[clip.id],
                  was.clip != now.clip || was.layerID != now.layerID
            else { return nil }
            return (was, now)
        }
        if !changed.isEmpty {
            let edits = changed.map { clipEdit($0.old, $0.new, in: new, project: after) }
            let ids = changed.map(\.new.clip.id)
            if edits.count == 1, let edit = edits.first {
                // Named as it was: a trim can move a clip into another scene.
                return Found(name: edit.name(for: clipLabel(changed[0].old.clip, in: before)), what: edit.what, ids: ids + edit.ids)
            }
            if let found = trimEdit(changed.map { (old: $0.old.clip, new: $0.new.clip) }, ids: ids, before: before) { return found }
            // The same edit to several clips reads as one; different edits
            // as a general one.
            if let first = edits.first, edits.allSatisfy({ $0.template == first.template }) {
                return Found(name: first.name(for: "\(edits.count) Clips"), what: first.what, ids: ids + edits.flatMap(\.ids))
            }
            return Found(name: "Edit \(edits.count) Clips", what: "edit-clips", ids: ids)
        }

        // After the clips: sections that moved with a song are part of
        // moving it, and no edit of a section changes a clip.
        if old.sections != new.sections {
            return sectionsChange(old.sections, new.sections, in: new)
        }
        for (oldLayer, newLayer) in zip(old.layers, new.layers) where oldLayer != newLayer {
            return layerChange(oldLayer, newLayer, label: quoted(after.displayName(of: newLayer, in: new)))
        }
        return Found(name: "Edit \(quoted(new.name))", what: "edit-timeline", ids: [new.id])
    }

    // MARK: Clips

    private func clipsByID(_ timeline: Timeline) -> [UUID: PlacedClip] {
        var found: [UUID: PlacedClip] = [:]
        for layer in timeline.layers {
            for clip in layer.clips { found[clip.id] = PlacedClip(clip: clip, layerID: layer.id) }
        }
        return found
    }

    private func clipsAddedOrRemoved(
        added: [PlacedClip], removed: [PlacedClip], in timeline: Timeline, before: EditingProject, after: EditingProject
    ) -> Found {
        if removed.isEmpty {
            let ids = added.map(\.clip.id)
            if let taken = loopTakenApart(added: added, in: timeline, before: before) { return taken }
            if added.count == 1, let layer = timeline.layer(id: added[0].layerID) {
                let layerName = quoted(after.displayName(of: layer, in: timeline))
                return Found(name: "Add \(clipLabel(added[0].clip, in: after)) to \(layerName)", what: "add-clips", ids: ids)
            }
            return Found(name: "Add \(added.count) Clips", what: "add-clips", ids: ids)
        }
        let removedIDs = removed.map(\.clip.id)
        if added.isEmpty {
            // Every clip of one layer, two or more, gone and the layer
            // still there: Clear Layer. A layer of one clip reads as that
            // clip's deletion, which it is.
            if removed.count >= 2, let layerID = removed.first?.layerID, removed.allSatisfy({ $0.layerID == layerID }),
               let layer = timeline.layer(id: layerID), layer.clips.isEmpty,
               before.timeline(id: timeline.id)?.layer(id: layerID)?.clips.count == removed.count {
                return Found(name: "Clear Layer \(quoted(after.displayName(of: layer, in: timeline)))", what: "clear-layer", ids: [layerID])
            }
            return Found(name: "Delete \(clipsLabel(removed, in: before))", what: "delete-clips", ids: removedIDs)
        }
        // Splitting and joining give the pieces new IDs, from the same
        // footage as the clips they replace.
        let sources = removed.map(\.clip.source)
        if added.allSatisfy({ sources.contains($0.clip.source) }) {
            if added.count > removed.count {
                return Found(name: "Split \(clipsLabel(removed, in: before))", what: "split", ids: removedIDs)
            }
            if added.count < removed.count {
                return Found(name: "Join \(clipsLabel(added, in: after))", what: "join", ids: removedIDs)
            }
        }
        return Found(name: "Replace \(clipsLabel(removed, in: before))", what: "replace-clips", ids: removedIDs + added.map(\.clip.id))
    }

    /// Clips added beside looped ones that got shorter: iterations broken
    /// off by a trim, or the loops broken apart.
    private func loopTakenApart(added: [PlacedClip], in timeline: Timeline, before: EditingProject) -> Found? {
        guard let was = before.timeline(id: timeline.id) else { return nil }
        let now = clipsByID(timeline), then = clipsByID(was)
        let loops = was.layers.flatMap(\.clips).compactMap { clip -> PlacedClip? in
            guard clip.loop != nil, let left = now[clip.id], left.clip != clip else { return nil }
            return then[clip.id]
        }
        guard !loops.isEmpty, added.allSatisfy({ new in loops.contains { $0.layerID == new.layerID && $0.clip.source == new.clip.source } }) else { return nil }
        let label = clipsLabel(loops, in: before), ids = loops.map(\.clip.id)
        let isWhole = loops.allSatisfy { loop in
            now[loop.clip.id]?.clip.startOffset == loop.clip.startOffset
                && added.contains { $0.layerID == loop.layerID && $0.clip.endOffset == loop.clip.endOffset }
        }
        if isWhole { return Found(name: "Break Apart Loop of \(label)", what: "break-apart-loop", ids: ids) }
        guard loops.count == 1, added.count == 1, let rest = now[loops[0].clip.id]?.clip else { return nil }
        return rest.startOffset == loops[0].clip.startOffset
            ? Found(name: "Trim End of \(label)", what: "trim-end", ids: ids)
            : Found(name: "Trim Start of \(label)", what: "trim-start", ids: ids)
    }

    private func clipEdit(_ old: PlacedClip, _ new: PlacedClip, in timeline: Timeline, project: EditingProject) -> ClipEdit {
        if old.layerID != new.layerID {
            let layer = timeline.layer(id: new.layerID).map { quoted(project.displayName(of: $0, in: timeline)) } ?? "Another Layer"
            return ClipEdit(template: "Move %@ to \(layer)", what: "move-to-layer", ids: [new.layerID])
        }
        let a = old.clip
        let b = new.clip
        if a.enabled != b.enabled {
            return b.enabled ? ClipEdit(template: "Turn On %@", what: "turn-on") : ClipEdit(template: "Turn Off %@", what: "turn-off")
        }
        // Without the color in its identity, so the color panel's stream
        // of changes to the same clips is one step.
        if a.changingOnly(b, \.color) { return ClipEdit(template: "Change Color of %@", what: "clip-color") }
        if a.changingOnly(b, \.markers) { return markersEdit(a.markers, b.markers) }
        if a.changingOnly(b, \.startOffset) { return ClipEdit(template: "Move %@", what: "move") }
        var timing = a
        timing.startOffset = b.startOffset
        timing.trimStart = b.trimStart
        timing.trimEnd = b.trimEnd
        if timing == b {
            if a.trimmedDuration == b.trimmedDuration && a.startOffset == b.startOffset {
                return ClipEdit(template: "Slip %@", what: "slip")
            }
            if a.endOffset == b.endOffset { return ClipEdit(template: "Trim Start of %@", what: "trim-start") }
            if a.startOffset == b.startOffset {
                // A ripple of its start leaves it where it is on the timeline.
                return Self.isTrimmedAtStart(a, b)
                    ? ClipEdit(template: "Trim Start of %@", what: "trim-start") : ClipEdit(template: "Trim End of %@", what: "trim-end")
            }
            return ClipEdit(template: "Trim %@", what: "trim")
        }
        if let was = a.loop, let loop = b.loop, was.length == loop.length, was.start != loop.start {
            // Slipped, it takes its keyframes along in the source.
            var slipped = timing
            slipped.loop = loop
            slipped.shiftSourceTimes(by: CMTimeSubtract(loop.start, was.start))
            if slipped == b { return ClipEdit(template: "Slip %@", what: "slip") }
        }
        if a.loop != nil, b.loop != nil {
            // Retimed, or given iterations of another length: its keyframes
            // move with its footage either way.
            if a.time.speed != b.time.speed { return ClipEdit(template: "Change Speed of %@", what: "speed") }
            if a.loop != b.loop { return ClipEdit(template: "Change Loop of %@", what: "change-loop") }
        }
        timing.loop = b.loop
        // Its source times can have moved with either end of its trim.
        let shifts = a.loop == b.loop ? [] : [CMTimeSubtract(b.trimStart, a.trimStart), CMTimeSubtract(b.trimEnd, a.trimEnd)]
        let isLoopEdit = timing == b || shifts.contains { shift in
            var shifted = timing
            // Its speed is kept in the part repeated already.
            shifted.moveSourceTimes { CMTimeAdd($0, shift) }
            return shifted == b
        }
        if isLoopEdit {
            if a.loop == nil { return ClipEdit(template: "Loop %@", what: "loop") }
            if b.loop == nil { return ClipEdit(template: "Remove Loop from %@", what: "remove-loop") }
            return ClipEdit(template: "Change Loop of %@", what: "change-loop")
        }
        if a.transitionIn != b.transitionIn {
            return transitionEdit(a.transitionIn, b.transitionIn, end: "Start", what: "transition-in")
        }
        if a.transitionOut != b.transitionOut {
            return transitionEdit(a.transitionOut, b.transitionOut, end: "End", what: "transition-out")
        }
        if a.effects != b.effects { return effectsEdit(a.effects, b.effects, stack: "effects") }
        if a.audioEffects != b.audioEffects { return effectsEdit(a.audioEffects, b.audioEffects, stack: "sound-effects") }
        if a.volume != b.volume { return ClipEdit(template: "Change Volume of %@", what: "volume") }
        if a.pan != b.pan { return ClipEdit(template: "Change Pan of %@", what: "pan") }
        if a.soundMuted != b.soundMuted {
            return b.soundMuted ? ClipEdit(template: "Mute %@", what: "mute") : ClipEdit(template: "Unmute %@", what: "unmute")
        }
        if a.streams != b.streams { return ClipEdit(template: "Detach Audio from %@", what: "detach-audio") }
        if a.time.speed != b.time.speed { return ClipEdit(template: "Change Speed of %@", what: "speed") }
        if a.time != b.time { return ClipEdit(template: "Change Time Settings of %@", what: "time") }
        if a.shutter != b.shutter { return ClipEdit(template: "Change Motion Blur of %@", what: "shutter") }
        if a.anchorPoint != b.anchorPoint { return ClipEdit(template: "Move Anchor Point of %@", what: "anchor") }
        if a.music != b.music || a.followsMusic != b.followsMusic {
            return ClipEdit(template: "Change Music Attachment of %@", what: "music")
        }
        return ClipEdit(template: "Edit %@", what: "edit-clip")
    }

    /// Whether only the footage at the clip's start changed, give or take
    /// what `TimelineClip.settled` nudges the end by.
    private static func isTrimmedAtStart(_ a: TimelineClip, _ b: TimelineClip) -> Bool {
        let (was, now) = a.isReversed ? (a.trimStart, b.trimStart) : (a.trimEnd, b.trimEnd)
        return CMTimeAbsoluteValue(CMTimeSubtract(now, was)) < Timeline.abutmentTolerance
    }

    /// The Trim tool's edits that change several clips: a ripple, a roll or
    /// a slide, named for the clip it was made to. Nil for anything else.
    private func trimEdit(_ changed: [(old: TimelineClip, new: TimelineClip)], ids: [UUID], before: EditingProject) -> Found? {
        var moved: [(old: TimelineClip, new: TimelineClip)] = []
        var trimmed: [(old: TimelineClip, new: TimelineClip)] = []
        for (old, new) in changed {
            var same = old
            // What follows from the edit: a transition fitted to the
            // footage left, and the music it is tied to where it is now.
            same.transitionIn?.duration = new.transitionIn?.duration ?? .zero
            same.transitionIn?.lead = new.transitionIn?.lead ?? .zero
            same.music = new.music
            if same == new { continue }
            same.startOffset = new.startOffset
            if same == new {
                moved.append((old, new))
                continue
            }
            same.trimStart = new.trimStart
            same.trimEnd = new.trimEnd
            guard same == new else { return nil }
            trimmed.append((old, new))
        }
        func found(_ verb: String, _ clip: TimelineClip) -> Found {
            Found(name: "\(verb) \(clipLabel(clip, in: before))", what: verb.lowercased(), ids: ids)
        }
        func meet(_ end: CMTime, _ start: CMTime) -> Bool { EditingProject.meet(end, start) }
        trimmed.sort { $0.old.startOffset < $1.old.startOffset }
        if trimmed.count == 1, !moved.isEmpty {
            let (old, new) = trimmed[0]
            if old.startOffset == new.startOffset, old.endOffset != new.endOffset, moved.allSatisfy({ $0.old.startOffset >= old.endOffset }) {
                return found("Ripple", old)
            }
        }
        if trimmed.count == 2, moved.isEmpty {
            let (a, b) = (trimmed[0], trimmed[1])
            if a.old.startOffset == a.new.startOffset, b.old.endOffset == b.new.endOffset,
               meet(a.old.endOffset, b.old.startOffset), meet(a.new.endOffset, b.new.startOffset) {
                return found("Roll Cut after", a.old)
            }
        }
        if moved.count == 1, (1...2).contains(trimmed.count) {
            let slid = moved[0]
            let follow = trimmed.allSatisfy { old, new in
                meet(old.endOffset, slid.old.startOffset) && meet(new.endOffset, slid.new.startOffset)
                    || meet(slid.old.endOffset, old.startOffset) && meet(slid.new.endOffset, new.startOffset)
            }
            if follow { return found("Slide", slid.old) }
        }
        return nil
    }

    private func transitionEdit(_ old: ClipTransition?, _ new: ClipTransition?, end: String, what: String) -> ClipEdit {
        switch (old, new) {
        case (nil, let new?):
            return ClipEdit(template: "Add \(new.kind.name) to \(end) of %@", what: "add-" + what)
        case (let old?, nil):
            return ClipEdit(template: "Remove \(old.kind.name) from \(end) of %@", what: "remove-" + what)
        case (let old?, let new?) where old.kind != new.kind:
            return ClipEdit(template: "Change \(end) Transition of %@ to \(new.kind.name)", what: "kind-" + what)
        case (let old?, let new?) where old.duration != new.duration:
            return ClipEdit(template: "Change Length of \(new.kind.name) on %@", what: "length-" + what)
        case (_, let new?):
            return ClipEdit(template: "Change \(new.kind.name) on %@", what: what)
        case (nil, nil):
            return ClipEdit(template: "Edit %@", what: what)
        }
    }

    // MARK: Effects

    /// An edit to a clip's or layer's effect stack, naming the effect and,
    /// for a value, its control.
    private func effectsEdit(_ old: [Effect], _ new: [Effect], stack: String) -> ClipEdit {
        let oldIDs = old.map(\.id)
        let newIDs = new.map(\.id)
        if let added = new.first(where: { !oldIDs.contains($0.id) }) {
            return ClipEdit(template: "Add \(added.displayName) to %@", what: "add-effect", ids: [added.id])
        }
        if let removed = old.first(where: { !newIDs.contains($0.id) }) {
            return ClipEdit(template: "Remove \(removed.displayName) from %@", what: "remove-effect", ids: [removed.id])
        }
        if oldIDs != newIDs { return ClipEdit(template: "Reorder Effects on %@", what: "reorder-" + stack) }
        for (a, b) in zip(old, new) where a != b {
            if a.enabled != b.enabled {
                return ClipEdit(template: "Turn \(b.enabled ? "On" : "Off") \(b.displayName) on %@", what: "effect-enabled", ids: [b.id])
            }
            if a.name != b.name {
                return ClipEdit(template: "Rename \(a.displayName) to \(quoted(b.displayName)) on %@", what: "rename-effect", ids: [b.id])
            }
            for (control, was) in zip(b.controls, a.controls) where control != was {
                return ClipEdit(
                    template: "Change \(b.displayName) \(control.kind.name) on %@", what: "control", ids: [b.id, control.id]
                )
            }
            // What a method starts from, edited as its control's base.
            if a.keyframing?.base != b.keyframing?.base, case .control(let effectID, let controlID)? = b.keyframing?.target,
               let holder = new.first(id: effectID), let control = holder.controls.first(id: controlID) {
                return ClipEdit(template: "Change \(holder.displayName) \(control.kind.name) Base on %@", what: "keyframing-base", ids: [b.id])
            }
            return ClipEdit(template: "Change \(b.displayName) on %@", what: "effect", ids: [b.id])
        }
        return ClipEdit(template: "Change Effects on %@", what: stack)
    }

    // MARK: Layers

    private func layersChange(_ old: Timeline, _ new: Timeline, project: EditingProject, after: EditingProject) -> Found {
        let oldIDs = old.layers.map(\.id)
        let newIDs = new.layers.map(\.id)
        if let added = new.layers.first(where: { !oldIDs.contains($0.id) }) {
            return Found(name: "Add Layer \(quoted(after.displayName(of: added, in: new)))", what: "add-layer", ids: [added.id])
        }
        let gone = old.layers.filter { !newIDs.contains($0.id) }
        if gone.count > 1, gone.allSatisfy({ $0.clips.isEmpty }) {
            return Found(name: "Remove Unused Layers", what: "remove-unused-layers", ids: gone.map(\.id))
        }
        if let removed = gone.first {
            return Found(name: "Delete Layer \(quoted(project.displayName(of: removed, in: old)))", what: "delete-layer", ids: [removed.id])
        }
        // The layer moved is the one without which the order is unchanged;
        // it's named as it was, since a default name follows its place.
        let moved = old.layers.first { layer in
            oldIDs.filter { $0 != layer.id } == newIDs.filter { $0 != layer.id }
        }
        if let moved {
            return Found(name: "Move Layer \(quoted(project.displayName(of: moved, in: old)))", what: "move-layer", ids: [moved.id])
        }
        return Found(name: "Reorder Layers of \(quoted(new.name))", what: "reorder-layers", ids: [new.id])
    }

    private func layerChange(_ old: TimelineLayer, _ new: TimelineLayer, label: String) -> Found {
        let edit: ClipEdit
        if old.customName != new.customName {
            edit = ClipEdit(template: "Rename Layer to %@", what: "rename-layer")
        } else if old.isHidden != new.isHidden {
            edit = ClipEdit(template: new.isHidden ? "Hide %@" : "Show %@", what: new.isHidden ? "hide-layer" : "show-layer")
        } else if old.mask != new.mask {
            if old.mask != nil, let mask = new.mask, old.mask?.source == mask.source {
                edit = ClipEdit(template: "Change Mask Mode of %@", what: "layer-mask-mode")
            } else {
                edit = ClipEdit(template: new.mask == nil ? "Unmask %@" : "Mask %@", what: new.mask == nil ? "unmask-layer" : "mask-layer")
            }
        } else if old.showsAsMask != new.showsAsMask {
            edit = ClipEdit(template: new.showsAsMask ? "Also Show %@" : "Use %@ Only as Mask", what: "shows-as-mask")
        } else if old.audioEffects != new.audioEffects {
            edit = effectsEdit(old.audioEffects, new.audioEffects, stack: "layer-sound-effects")
        } else if old.volume != new.volume {
            edit = ClipEdit(template: "Change Volume of %@", what: "layer-volume")
        } else if old.pan != new.pan {
            edit = ClipEdit(template: "Change Pan of %@", what: "layer-pan")
        } else {
            edit = ClipEdit(template: "Edit %@", what: "edit-layer")
        }
        return Found(name: edit.name(for: label), what: edit.what, ids: [new.id] + edit.ids)
    }

    // MARK: Credits

    /// An edit to nothing but openings and endings marked.
    private func creditsChange(_ before: EditingProject, _ after: EditingProject) -> Found? {
        let changed = after.clips.filter { new in before.mediaClip(id: new.id).map { $0.credits != new.credits } ?? false }
        guard let first = changed.first, let old = before.mediaClip(id: first.id) else { return nil }
        var creditless = after
        for index in creditless.clips.indices {
            creditless.clips[index].credits = before.mediaClip(id: creditless.clips[index].id)?.credits ?? []
        }
        guard creditless == before else { return nil }
        let place = changed.count == 1 ? fileLabel(first) : "\(changed.count) Files"
        if let mark = old.credits.first, changed.allSatisfy({ new in
            let was = before.mediaClip(id: new.id)?.credits ?? []
            return !was.isEmpty && !new.credits.isEmpty && Set(was.map(\.sequence)) == Set(new.credits.map(\.sequence))
        }) {
            let kind = first.credits.first { !old.credits.contains($0) }?.kind ?? mark.kind
            return Found(name: "Change \(kind.name) of \(place)", what: "change-credits", ids: changed.map(\.id))
        }
        if let added = first.credits.first(where: { !old.credits.contains($0) }) {
            return Found(name: "Mark \(added.kind.name) of \(place)", what: "mark-credits", ids: changed.map(\.id))
        }
        let gone = old.credits.first { !first.credits.contains($0) }
        return Found(name: "Remove \(gone?.kind.name ?? "Credits") Mark of \(place)", what: "remove-credits", ids: changed.map(\.id))
    }

    // MARK: Keywords

    /// An edit to nothing but keywords: made, deleted or renamed in the
    /// browser's list, or put on and taken off clips, many at once.
    private func keywordChange(_ before: EditingProject, _ after: EditingProject) -> Found? {
        func keywordless(_ project: EditingProject) -> EditingProject {
            var copy = project
            copy.keywordList = []
            for index in copy.clips.indices { copy.clips[index].keywords = [] }
            return copy
        }
        guard before != after, keywordless(before) == keywordless(after) else { return nil }
        let oldNames = before.keywordNames, newNames = after.keywordNames
        let gone = oldNames.filter { !newNames.contains($0) }
        let added = newNames.filter { !oldNames.contains($0) }
        let changed = after.clips.filter { new in before.mediaClip(id: new.id)?.keywords != new.keywords }
        // Keywords a clip has now that it didn't have just so: what a
        // keyword renamed onto another joined.
        let grown = changed.flatMap { new in
            new.keywords.filter { keyword in before.mediaClip(id: new.id)?.keywords.contains(keyword) != true }.map(\.name)
        }
        if gone.count == 1, let target = added.first ?? grown.first, added.count <= 1 {
            return Found(name: "Rename Keyword \(quoted(gone[0])) to \(quoted(target))", what: "rename-keyword", ids: [])
        }
        if !gone.isEmpty, added.isEmpty {
            let name = gone.count == 1 ? "Delete Keyword \(quoted(gone[0]))" : "Delete \(gone.count) Keywords"
            return Found(name: name, what: "delete-keyword", ids: [])
        }
        if !added.isEmpty, changed.isEmpty {
            let name = added.count == 1 ? "New Keyword \(quoted(added[0]))" : "New Keywords"
            return Found(name: name, what: "new-keyword", ids: [])
        }
        let name = changed.count == 1
            ? "Edit Keywords of \(fileLabel(before.mediaClip(id: changed[0].id) ?? changed[0]))"
            : changed.isEmpty ? "Edit Keywords" : "Edit Keywords of \(changed.count) Clips"
        return Found(name: name, what: "keywords", ids: changed.map(\.id))
    }

    // MARK: Media

    private func mediaChange(_ before: [MediaClip], _ after: [MediaClip]) -> Found {
        let beforeIDs = before.map(\.id)
        let afterIDs = after.map(\.id)
        let added = after.filter { !beforeIDs.contains($0.id) }
        if !added.isEmpty {
            if added.count == 1, added[0].isFreezeFrame || added[0].frozenFrom != nil {
                let label = before.first { $0.id == added[0].frozenFrom?.assetID }.map { " of \(fileLabel($0))" } ?? ""
                return Found(name: "Add Freeze Frame\(label)", what: "freeze-frame", ids: [added[0].id])
            }
            if added.count == 1, let url = added[0].url, let original = before.first(where: { $0.url == url && added[0].name == "\($0.name) Copy" }) {
                return Found(name: "Duplicate \(fileLabel(original))", what: "duplicate-media", ids: [added[0].id])
            }
            let name = added.count == 1 ? "Import \(fileLabel(added[0]))" : "Import \(added.count) Files"
            return Found(name: name, what: "import", ids: added.map(\.id))
        }
        let removed = before.filter { !afterIDs.contains($0.id) }
        if !removed.isEmpty {
            let name = removed.count == 1 ? "Remove \(fileLabel(removed[0]))" : "Remove \(removed.count) Files"
            return Found(name: name, what: "remove-media", ids: removed.map(\.id))
        }
        // The info editor for several files, or reading episodes from
        // their names, edits many at once.
        // Several renamed to one name is that editor too.
        let infoChanged = after.filter { new in
            before.first { $0.id == new.id }.map { $0.info != new.info || $0.name != new.name } ?? false
        }
        if infoChanged.count > 1 {
            return Found(name: "Edit Info of \(infoChanged.count) Files", what: "media-info", ids: infoChanged.map(\.id))
        }
        for new in after {
            guard let old = before.first(where: { $0.id == new.id }), old != new else { continue }
            let label = fileLabel(old)
            // The info editor renames too, in the same step.
            if old.info != new.info { return Found(name: "Edit Info of \(label)", what: "media-info", ids: [new.id]) }
            if old.name != new.name {
                return Found(name: "Rename \(label) to \(quoted(new.name))", what: "rename-media", ids: [new.id])
            }
            if old.sceneEdits != new.sceneEdits { return Found(name: "Edit Scenes of \(label)", what: "scenes", ids: [new.id]) }
            if old.skipsSceneDetection != new.skipsSceneDetection {
                let name = new.skipsSceneDetection ? "Don't Detect Scenes of \(label)" : "Detect Scenes of \(label)"
                return Found(name: name, what: "scene-detection", ids: [new.id])
            }
            if old.beatMap != new.beatMap { return Found(name: "Edit Beats of \(label)", what: "beats", ids: [new.id]) }
            if old.sungEdits != new.sungEdits {
                let name = new.sungEdits == nil ? "Use Detected Singing of \(label)" : "Edit Singing of \(label)"
                return Found(name: name, what: "singing", ids: [new.id])
            }
            if old.url != new.url { return Found(name: "Replace \(label)", what: "replace-media", ids: [new.id]) }
            return Found(name: "Change \(label)", what: "media", ids: [new.id])
        }
        return Found(name: "Reorder Media", what: "reorder-media", ids: [])
    }
}

private extension TimelineClip {
    /// Whether `other` is this clip with only `field` changed.
    func changingOnly<Value>(_ other: TimelineClip, _ field: WritableKeyPath<TimelineClip, Value>) -> Bool {
        var copy = self
        copy[keyPath: field] = other[keyPath: field]
        return copy == other
    }
}

private extension TimelineSection {
    /// This section where `other` is, for telling a move from other edits:
    /// with its tie to the music, which goes with its place.
    func placed(like other: TimelineSection) -> TimelineSection {
        guard duration == other.duration else { return self }
        var section = self
        section.start = other.start
        section.end = other.end
        section.music = other.music
        return section
    }

    func colored(like other: TimelineSection) -> TimelineSection {
        var section = self
        section.color = other.color
        return section
    }
}
