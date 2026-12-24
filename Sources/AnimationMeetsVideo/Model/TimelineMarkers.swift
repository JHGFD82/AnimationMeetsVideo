import CoreMedia
import Foundation

/// A moment marked with M, to line things up with: on a timeline, on one
/// of its sections or on a clip (`MarkerOwner`). Edges and the playhead
/// snap to it, and the graph editors and designers show it. It changes
/// nothing that plays. See docs/timeline.md, "Markers".
struct TimelineMarker: Identifiable, Equatable {
    /// Its own among its owner's markers only: the halves of a split clip,
    /// and copies, keep the IDs they had.
    var id = UUID()
    /// In its owner's time: the timeline's; from the start of its section,
    /// so it moves with it; or the clip's source time, as keyframes are, so
    /// it stays on the picture it was put on however the clip is moved,
    /// trimmed or retimed.
    var time: CMTime
    /// Empty until the person names it.
    var name = ""
}

/// What a marker is on.
enum MarkerOwner: Hashable {
    case timeline
    case section(UUID)
    case clip(UUID)
}

/// A marker where it is in the timeline.
struct PlacedMarker: Identifiable, Equatable {
    struct ID: Hashable {
        var owner: MarkerOwner
        var marker: UUID
    }

    var id: ID
    var name: String
    /// In the timeline's time, on a frame unless its clip isn't.
    var time: CMTime

    /// What it is as a snap target (`SnapTargets.Target.ownerID`): its clip
    /// or section, which doesn't snap to what moves with it, or itself.
    var snapOwnerID: UUID {
        switch id.owner {
        case .timeline: id.marker
        case .section(let id), .clip(let id): id
        }
    }

    /// Its name, or "Marker" for one without.
    var title: String { name.isEmpty ? "Marker" : name }
}

// MARK: - Where they are

extension TimelineSection {
    /// Its markers inside it. One left outside by a shorter section is
    /// kept, and shows again once the section reaches it.
    var placedMarkers: [PlacedMarker] {
        markers.compactMap { marker in
            guard marker.time >= .zero, marker.time < duration else { return nil }
            return PlacedMarker(id: .init(owner: .section(id), marker: marker.id), name: marker.name, time: CMTimeAdd(start, marker.time))
        }
    }

    /// The section with its start at `time`, its markers staying where they
    /// are on the timeline.
    func starting(at time: CMTime) -> TimelineSection {
        var changed = self
        let shift = CMTimeSubtract(start, time)
        changed.start = time
        for m in changed.markers.indices { changed.markers[m].time = CMTimeAdd(changed.markers[m].time, shift) }
        return changed
    }
}

extension TimelineClip {
    /// Its markers on what it plays, in a timeline with frames `frame`
    /// long. Ones on footage trimmed away are kept, and show again once it
    /// is back.
    func placedMarkers(frame: CMTime) -> [PlacedMarker] {
        guard !markers.isEmpty else { return [] }
        return markers.compactMap { marker in
            var time = timelineTime(forShownSourceTime: marker.time, frame: frame)
            // A retimed clip's source time comes back a hair off the frame.
            let framed = Timeline.frameAligned(time, toFramesOf: frame, .nearest)
            if CMTimeAbsoluteValue(CMTimeSubtract(framed, time)) < Timeline.abutmentTolerance { time = framed }
            guard time >= startOffset, time < endOffset else { return nil }
            return PlacedMarker(id: .init(owner: .clip(id), marker: marker.id), name: marker.name, time: time)
        }
    }
}

extension Timeline {
    /// Every marker that shows on the timeline, in order: its own, its
    /// sections' and its clips', or only those of the clips `clipIDs`.
    func placedMarkers(ofClips clipIDs: Set<UUID>? = nil) -> [PlacedMarker] {
        var placed = markers.map { PlacedMarker(id: .init(owner: .timeline, marker: $0.id), name: $0.name, time: $0.time) }
        for section in sections where !section.markers.isEmpty { placed += section.placedMarkers }
        let frame = frameDuration
        for layer in layers {
            for clip in layer.clips where !clip.markers.isEmpty && clipIDs?.contains(clip.id) ?? true {
                placed += clip.placedMarkers(frame: frame)
            }
        }
        return placed.sorted { $0.time < $1.time }
    }

    /// The timeline without its markers, which nothing plays or draws from.
    func withoutMarkers() -> Timeline {
        var copy = self
        copy.markers = []
        for s in copy.sections.indices { copy.sections[s].markers = [] }
        for l in copy.layers.indices {
            for c in copy.layers[l].clips.indices where !copy.layers[l].clips[c].markers.isEmpty { copy.layers[l].clips[c].markers = [] }
        }
        return copy
    }

    /// Whether `owner` is at `time`, to put a marker on there.
    func canMark(_ owner: MarkerOwner, at time: CMTime) -> Bool {
        markerTime(at: snappedToFrame(time), on: owner) != nil
    }

    /// `time` in the time `owner` keeps its markers in, or nil where the
    /// owner isn't there to mark.
    fileprivate func markerTime(at time: CMTime, on owner: MarkerOwner) -> CMTime? {
        switch owner {
        case .timeline:
            return time >= .zero ? time : nil
        case .section(let id):
            guard let section = sections.first(id: id), time >= section.start, time < section.end else { return nil }
            return CMTimeSubtract(time, section.start)
        case .clip(let id):
            guard let clip = layers.lazy.compactMap({ $0.clips.first(id: id) }).first, time >= clip.startOffset, time < clip.endOffset
            else { return nil }
            return clip.shownSourceTime(atTimelineTime: time, frame: frameDuration)
        }
    }
}

// MARK: - Editing

/// What pressing M did, and to how many things.
enum MarkerToggle: Equatable {
    case added(Int)
    case removed(Int)
}

extension EditingProject {
    /// Marks the frame at `time` on each of `owners` that is there, or
    /// takes the markers there away when all of them have one already. Nil
    /// when none is there.
    @discardableResult
    mutating func toggleMarkers(on owners: [MarkerOwner], at time: CMTime, in timelineID: UUID) -> MarkerToggle? {
        guard let timeline = timeline(id: timelineID) else { return nil }
        let at = timeline.snappedToFrame(time)
        let there = owners.filter { timeline.markerTime(at: at, on: $0) != nil }
        guard !there.isEmpty else { return nil }
        let found = timeline.placedMarkers().filter { there.contains($0.id.owner) && timeline.snappedToFrame($0.time) == at }
        let marked = Set(found.map(\.id.owner))
        if marked.count == there.count {
            for marker in found { deleteMarker(marker.id, in: timelineID) }
            return .removed(marked.count)
        }
        let unmarked = there.filter { !marked.contains($0) }
        for owner in unmarked {
            guard let own = timeline.markerTime(at: at, on: owner) else { continue }
            editMarkers(on: owner, in: timelineID) { markers in
                markers.append(TimelineMarker(time: own))
                markers.sort { $0.time < $1.time }
            }
        }
        return .added(unmarked.count)
    }

    mutating func deleteMarker(_ id: PlacedMarker.ID, in timelineID: UUID) {
        editMarkers(on: id.owner, in: timelineID) { $0.removeAll { $0.id == id.marker } }
    }

    mutating func renameMarker(_ id: PlacedMarker.ID, in timelineID: UUID, to name: String) {
        editMarkers(on: id.owner, in: timelineID) { markers in
            if let index = markers.firstIndex(id: id.marker) { markers[index].name = name }
        }
    }

    /// Where a marker dragged to `time` lands: on a frame of what it is on.
    func resolvedMarkerMove(_ id: PlacedMarker.ID, in timelineID: UUID, to time: CMTime) -> CMTime? {
        guard let timeline = timeline(id: timelineID) else { return nil }
        let first: CMTime, last: CMTime
        switch id.owner {
        case .timeline:
            (first, last) = (.zero, .positiveInfinity)
        case .section(let sectionID):
            guard let section = timeline.sections.first(id: sectionID) else { return nil }
            (first, last) = (section.start, CMTimeSubtract(section.end, timeline.frameDuration))
        case .clip(let clipID):
            guard let clip = clipAndLayer(clipID, in: timelineID)?.clip else { return nil }
            // A clip of sound alone can start and end between frames.
            first = timeline.frameAligned(clip.startOffset, .up)
            last = timeline.frameAligned(CMTimeSubtract(clip.endOffset, timeline.frameDuration), .up)
        }
        guard last >= first else { return nil }
        return CMTimeMinimum(CMTimeMaximum(timeline.snappedToFrame(CMTimeMaximum(.zero, time)), first), last)
    }

    mutating func moveMarker(_ id: PlacedMarker.ID, in timelineID: UUID, to time: CMTime) {
        guard let landing = resolvedMarkerMove(id, in: timelineID, to: time),
              let own = timeline(id: timelineID)?.markerTime(at: landing, on: id.owner)
        else { return }
        editMarkers(on: id.owner, in: timelineID) { markers in
            guard let index = markers.firstIndex(id: id.marker) else { return }
            markers[index].time = own
            markers.sort { $0.time < $1.time }
        }
    }

    private mutating func editMarkers(on owner: MarkerOwner, in timelineID: UUID, _ change: (inout [TimelineMarker]) -> Void) {
        switch owner {
        case .timeline:
            guard let t = timelines.firstIndex(id: timelineID) else { return }
            change(&timelines[t].markers)
        case .section(let id):
            guard let t = timelines.firstIndex(id: timelineID), let s = timelines[t].sections.firstIndex(id: id) else { return }
            change(&timelines[t].sections[s].markers)
        case .clip(let id):
            editClip(id, in: timelineID) { change(&$0.markers) }
        }
    }
}
