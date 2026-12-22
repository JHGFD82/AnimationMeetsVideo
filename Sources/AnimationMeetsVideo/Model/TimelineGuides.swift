import CoreGraphics
import Foundation

/// A line across a timeline's frame that drags in the viewer catch on (see
/// docs/viewer-handles.md, "Snapping"). It is saved with the timeline and
/// drawn only in the viewer.
struct TimelineGuide: Identifiable, Equatable, Sendable {
    enum Axis: String, CaseIterable, Sendable {
        /// Stands up and down, at a distance from the frame's left edge.
        case vertical
        /// Lies across, at a distance from the frame's top edge.
        case horizontal

        var name: String { self == .vertical ? "Vertical" : "Horizontal" }

        /// The part of `point` a guide of this axis is placed by.
        func position(of point: CGPoint) -> Double { Double(self == .vertical ? point.x : point.y) }
    }

    var id = UUID()
    var axis: Axis
    /// In the frame's pixels, from its left or top edge; it can be outside
    /// the frame.
    var position: Double

    /// Where it is, for VoiceOver: "120 pixels from the left".
    var spokenPosition: String {
        "\(HandleFormat.number(position)) pixels from the \(axis == .vertical ? "left" : "top")"
    }

    /// The guide as a target, `frameSize` long.
    func snapTarget(in frameSize: CGSize) -> SnapFeature {
        switch axis {
        case .vertical:
            .line(from: CGPoint(x: position, y: 0), to: CGPoint(x: position, y: Double(frameSize.height)), name: "Guide")
        case .horizontal:
            .line(from: CGPoint(x: 0, y: position), to: CGPoint(x: Double(frameSize.width), y: position), name: "Guide")
        }
    }
}

extension EditingProject {
    /// Puts `guide` in the timeline, or moves the one with its ID there.
    mutating func setGuide(_ guide: TimelineGuide, in timelineID: UUID) {
        guard guide.position.isFinite else { return }
        updateTimeline(timelineID) { timeline in
            if let index = timeline.guides.firstIndex(where: { $0.id == guide.id }) {
                timeline.guides[index] = guide
            } else {
                timeline.guides.append(guide)
            }
        }
    }

    mutating func deleteGuide(_ id: UUID, in timelineID: UUID) {
        updateTimeline(timelineID) { $0.guides.removeAll { $0.id == id } }
    }

    mutating func clearGuides(in timelineID: UUID) {
        updateTimeline(timelineID) { $0.guides = [] }
    }
}
