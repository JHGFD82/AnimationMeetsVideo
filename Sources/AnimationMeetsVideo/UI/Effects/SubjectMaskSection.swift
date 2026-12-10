import CoreMedia
import SwiftUI

/// Under a Subject Mask's controls (docs/subject-mask.md): how far its
/// mattes are made where the playhead is, the fixes at its Fix Point as
/// buttons (the keys' way to what a click or the brush in the viewer
/// does), the brush, and its fixes, which can be taken away.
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
        if #available(macOS 27, *) { return [.remove, .add, .object] }
        return [.remove, .add]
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
                ForEach(kinds, id: \.self) { kind in
                    Button(SubjectFixHandles.name(of: kind)) { onFix(kind) }
                        .help(Self.help(kind))
                }
            }
            .disabled(!canFix)
            HStack(spacing: 6) {
                if let onBrush {
                    Button("Paint in Viewer", action: onBrush)
                        .help("Pick the viewer's brush, to paint roughly over what is wrong: the drawing's lines set the edges")
                }
                ForEach([SubjectEdit.Kind.brushOut, .brushIn], id: \.self) { kind in
                    Button(SubjectFixHandles.name(of: kind)) { onFix(kind) }
                        .help(Self.help(kind))
                        .disabled(!canFix)
                }
            }
            if fixCount > 0 {
                HStack(spacing: 6) {
                    Text(fixCount == 1 ? "1 fix" : "\(fixCount) fixes")
                        .font(Design.Typeface.micro)
                        .foregroundStyle(Design.textTertiary)
                    Button("Remove Fixes Here", action: onRemoveFixesHere)
                        .disabled(fixesHere == 0)
                        .help("Take away the fixes to the frame at the playhead")
                    Button("Remove All", action: onRemoveAllFixes)
                        .help("Take away every fix of this Subject Mask")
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

    private static func help(_ kind: SubjectEdit.Kind) -> String {
        switch kind {
        case .remove: "Make the flat area at the Fix Point the background, on every frame of this drawing (a click in the viewer does it where clicked)"
        case .add: "Make the flat area at the Fix Point, and its outline, the subject (Option-click in the viewer)"
        case .object: "Make the whole thing at the Fix Point the subject, as macOS finds it (Shift-click in the viewer)"
        case .brushOut: "Make a dab the brush's size at the Fix Point the background, on every frame of this drawing (the brush in the viewer paints it)"
        case .brushIn: "Make a dab the brush's size at the Fix Point the subject (Option with the brush in the viewer)"
        }
    }
}
