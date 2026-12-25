import CoreMedia
import SwiftUI

/// A transition's length, its place on the cut when it joins two clips,
/// and what its kind can be set to, in the Transition Designer.
struct TransitionSettings: View {
    let hud: KeyframeGraphHUDs
    let key: KeyframeDesignerKey
    let edge: TransitionEdge
    let transition: ClipTransition
    let sceneTracks: () -> [UUID: ChangeScoreTrack]

    var body: some View {
        let project = hud.project
        ScrollView {
            VStack(alignment: .leading, spacing: Design.Space.group) {
                Label(transition.kind.name, systemImage: transition.kind.systemImage)
                    .font(Design.Typeface.bodyEmphasis)
                    .foregroundStyle(Design.textPrimary)
                if let timeline = project.timeline(id: key.timelineID) { length(timeline) }
                if edge == .leading, let span = project.transitionSpan(at: edge, of: key.clipID, in: key.timelineID), span.cut != nil {
                    placement(project)
                }
                TransitionSettingsControls(transition: transition, videos: project.clips.filter { $0.kind == .video }) { options in
                    edit { project, layerID in project.setTransitionOptions(options, at: edge, of: key.clipID, in: key.timelineID, layer: layerID) }
                }
                if transition.kind.settings.contains(.center) {
                    Text("Drag the ring on the picture to place the center.")
                        .foregroundStyle(Design.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(Design.Typeface.label)
            .controlSize(.small)
            .padding(Design.Space.rail)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Length

    private func length(_ timeline: Timeline) -> some View {
        let frame = timeline.frameDuration, frames = max(Int((transition.duration.seconds / frame.seconds).rounded()), 1)
        return HStack(spacing: Design.Space.step) {
            Text("Length").foregroundStyle(Design.textSecondary)
            Spacer(minLength: 0)
            NumericField(value: Double(frames), unit: " f", fractionDigits: 0, dragStep: 0.25, dragRange: 1...10_000, accessibilityName: "Length in frames") {
                set(frames: Int($0.rounded()), frame)
            }
            Stepper("Length", value: Binding(get: { frames }, set: { set(frames: $0, frame) }), in: 1...10_000)
                .labelsHidden()
                .accessibilityValue("\(frames) frames")
        }
        .help("How long it lasts, in frames: no longer than the clips, and the footage past their ends, leave room for")
    }

    private func set(frames: Int, _ frame: CMTime) {
        let tracks = sceneTracks()
        edit { project, layerID in
            project.setTransitionDuration(
                CMTimeMultiply(frame, multiplier: Int32(frames.clamped(between: 1, and: 10_000))), at: edge, of: key.clipID, in: key.timelineID, layer: layerID, sceneTracks: tracks
            )
        }
    }

    // MARK: Placement

    private func placement(_ project: EditingProject) -> some View {
        let possible = project.transitionPlacements(of: key.clipID, in: key.timelineID, sceneTracks: sceneTracks())
        let current = project.transitionPlacement(of: key.clipID, in: key.timelineID)
        return HStack(spacing: Design.Space.step) {
            Text("On the Cut").foregroundStyle(Design.textSecondary)
            Spacer(minLength: 0)
            PanelTrack {
                ForEach(TransitionPlacement.allCases) { placement in
                    PanelSegmentButton(
                        glyph: Self.glyph(placement), name: placement.name, isOn: placement == current,
                        help: possible.contains(placement) ? placement.name : "\(placement.name): the clips have too little footage past the cut for it at this length"
                    ) { place(placement) }
                    .disabled(!possible.contains(placement) && placement != current)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("On the Cut")
        }
    }

    private func place(_ placement: TransitionPlacement) {
        guard let frame = hud.project.timeline(id: key.timelineID)?.frameDuration else { return }
        let tracks = sceneTracks(), duration = transition.duration
        edit { project, layerID in
            project.applyJointEdit(
                .place(duration: duration, lead: placement.lead(of: duration, frame: frame)), at: key.clipID, in: key.timelineID, layer: layerID, sceneTracks: tracks
            )
        }
    }

    /// The transition as a bar on the line of the cut.
    private static func glyph(_ placement: TransitionPlacement) -> PanelGlyph {
        .drawn { context, size, ink in
            let middle = size.width / 2, length = size.width * 0.44
            let start = switch placement {
            case .ends: middle - length
            case .centered: middle - length / 2
            case .starts: middle
            }
            context.fill(Path(CGRect(x: start, y: size.height * 0.28, width: length, height: size.height * 0.44)), with: .color(ink.opacity(0.6)))
            context.fill(Path(CGRect(x: middle - 0.5, y: 0, width: 1, height: size.height)), with: .color(ink))
        }
    }

    private func edit(_ change: (inout EditingProject, UUID) -> Void) {
        guard let layerID = hud.project.clipAndLayer(key.clipID, in: key.timelineID)?.layer.id else { return }
        hud.onEdit { change(&$0, layerID) }
    }
}
