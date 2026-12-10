import CoreMedia
import SwiftUI

/// Under a Subject Mask's controls (docs/subject-mask.md): how far its
/// mattes are made where the playhead is, Paint in Viewer, which picks the
/// brush, the fixes at its Fix Point in one menu (the keys' way to what a
/// click or the brush in the viewer does), and its fixes counted in a menu
/// that takes them away.
struct SubjectMaskSection: View {
    /// What it says of the mattes at the playhead.
    let status: String
    /// The mattes are being made: the status says how far.
    let isWorking: Bool
    /// The fixes can be made here: the footage's matte at the playhead is.
    let canFix: Bool
    let fixCount: Int
    /// Of them, those on the frame at the playhead.
    let fixesHere: Int
    /// The frames of the footage the clip plays that are worth a look:
    /// repaired from the colors of others, or unsure.
    var hardFrames: [HardFrame] = []
    let onFix: (SubjectEdit.Kind) -> Void
    /// Picks the viewer's brush; nil where there is no viewer to paint in.
    var onBrush: (() -> Void)?
    let onRemoveFixesHere: () -> Void
    let onRemoveAllFixes: () -> Void
    var onGo: (CMTime) -> Void = { _ in }

    struct HardFrame: Identifiable, Equatable {
        /// Where the clip shows it, in its timeline.
        var time: CMTime
        var timecode: String
        var outcome: SubjectMasker.Outcome
        var id: String { "\(time.value)/\(time.timescale)" }
    }

    /// How many hard frames are listed; the rest are counted.
    static let listed = 9

    /// A timecode without its leading zero hours and minutes, which a
    /// shot's frames seldom need: "02:01" for "00:00:02:01".
    static func short(_ timecode: String) -> String {
        var parts = timecode.split(separator: ":", omittingEmptySubsequences: false)
        while parts.count > 2, Int(parts[0]) == 0 { parts.removeFirst() }
        return parts.joined(separator: ":")
    }

    private var kinds: [SubjectEdit.Kind] {
        if #available(macOS 27, *) { return [.add, .remove, .object] }
        return [.add, .remove]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 4) {
                if isWorking {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "info.circle").font(Design.Typeface.glyphSmall)
                }
                Text(status)
                    .font(Design.Typeface.micro)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Design.textTertiary)
            .accessibilityElement(children: .combine)
            HStack(spacing: 6) {
                if let onBrush {
                    Button("Paint in Viewer", action: onBrush)
                        .help("Pick the viewer's brush, to paint roughly over what is wrong: the drawing's lines set the edges. It adds to the mask; Option or ⊖ under the viewer removes.")
                }
                Menu("Fix at Fix Point") {
                    ForEach(kinds, id: \.self) { kind in
                        Button(Self.title(kind)) { onFix(kind) }
                    }
                    Divider()
                    ForEach([SubjectEdit.Kind.brushIn, .brushOut], id: \.self) { kind in
                        Button(Self.title(kind)) { onFix(kind) }
                    }
                }
                .fixedSize()
                .disabled(!canFix)
                .help("Fix the matte at the effect's Fix Point, as a click or the brush in the viewer does there: the keys' way to them")
                if fixCount > 0 {
                    Menu(fixCount == 1 ? "1 Fix" : "\(fixCount) Fixes") {
                        Button("Remove Fixes Here", action: onRemoveFixesHere)
                            .disabled(fixesHere == 0)
                        Button("Remove All Fixes", action: onRemoveAllFixes)
                    }
                    .fixedSize()
                    .help("This Subject Mask's fixes, \(fixesHere) of them on the frame at the playhead: take those or all of them away")
                }
            }
            if !hardFrames.isEmpty {
                Text(Self.hardTitle(hardFrames))
                    .font(Design.Typeface.micro)
                    .foregroundStyle(Design.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                FlowingButtons(frames: Array(hardFrames.prefix(Self.listed)), onGo: onGo)
            }
        }
        .controlSize(.small)
        .padding(.leading, EffectsPanelMetrics.controlIndent)
        .padding(.trailing, 8)
        .padding(.vertical, 3)
    }

    private static func hardTitle(_ frames: [HardFrame]) -> String {
        let unsure = frames.filter { $0.outcome == .unsure }.count
        let repaired = frames.count - unsure
        var parts: [String] = []
        if repaired > 0 { parts.append("\(repaired) repaired from other frames") }
        if unsure > 0 { parts.append("\(unsure) unsure") }
        let more = frames.count > listed ? ", the first \(listed) here" : ""
        return "Worth a look: " + parts.joined(separator: ", ") + more + "."
    }

    /// The hard frames as buttons that move the playhead to each, in rows.
    private struct FlowingButtons: View {
        let frames: [HardFrame]
        let onGo: (CMTime) -> Void

        var body: some View {
            let rows = stride(from: 0, to: frames.count, by: 3).map { Array(frames[$0..<min($0 + 3, frames.count)]) }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(rows.indices, id: \.self) { index in
                    HStack(spacing: 4) {
                        ForEach(rows[index]) { frame in
                            Button(frame.timecode) { onGo(frame.time) }
                                .help("Go to this frame, \(frame.outcome == .unsure ? "unsure" : "repaired from other frames")")
                                .accessibilityLabel("Go to \(frame.timecode), \(frame.outcome == .unsure ? "unsure" : "repaired")")
                        }
                    }
                }
            }
        }
    }

    /// A fix's item in the Fix at Fix Point menu, saying what the viewer's
    /// own way to it is.
    static func title(_ kind: SubjectEdit.Kind) -> String {
        switch kind {
        case .add: "Add Area (Click)"
        case .remove: "Remove Area (Option-Click)"
        case .object: "Add Object (Shift-Click)"
        case .brushIn: "Add a Brush Dab"
        case .brushOut: "Remove a Brush Dab"
        }
    }
}
