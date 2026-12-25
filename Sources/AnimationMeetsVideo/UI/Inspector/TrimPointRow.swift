import SwiftUI

/// A clip's in or out point in the inspector: a timecode to type into, with
/// arrows that move it a frame of the timeline at a time.
struct TrimPointRow: View {
    @Binding var project: EditingProject
    let point: TrimPoint
    let clip: TimelineClip
    let timeline: Timeline
    let layerID: UUID
    /// The assets' scene scores, so a trim stops at a cut as a dragged one
    /// does.
    let sceneTracks: () -> [UUID: ChangeScoreTrack]

    var body: some View {
        let frameRate = timeline.frameRate
        let frames = point.frames(of: clip, in: timeline)
        let name = "\(point.name) point"
        InspectorLabelledRow(point.name) {
            HStack(spacing: Design.Space.close) {
                NumericField(value: Double(frames), notation: .timecode(frameRate: frameRate), accessibilityName: name) { typed in
                    project.setTrimPoint(
                        point, of: clip.id, in: timeline.id, layer: layerID, toFrame: Int(typed), sceneTracks: sceneTracks()
                    )
                }
                Stepper(name, onIncrement: { step(later: true) }, onDecrement: { step(later: false) })
                    .labelsHidden()
                    .controlSize(.small)
                    .accessibilityValue(FrameTimecode.text(frames, frameRate: frameRate))
                    .help("Move the \(name.lowercased()) one frame")
            }
        }
    }

    private func step(later: Bool) {
        project.stepTrimPoint(point, of: clip.id, in: timeline.id, layer: layerID, later: later, sceneTracks: sceneTracks())
    }
}
