import CoreMedia
import SwiftUI

/// Under a Subject Mask's controls (docs/subject-mask.md): how far its
/// mattes are made where the playhead is, the fixes at its Fix Point as
/// buttons (the keys' way to what a click in the viewer does), and its
/// fixes, which can be taken away.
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
    let onFix: (SubjectEdit.Kind) -> Void
    let onRemoveFixesHere: () -> Void
    let onRemoveAllFixes: () -> Void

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
        }
        .controlSize(.small)
        .padding(.leading, EffectsPanelMetrics.controlIndent)
        .padding(.trailing, 8)
        .padding(.vertical, 3)
    }

    private static func help(_ kind: SubjectEdit.Kind) -> String {
        switch kind {
        case .remove: "Make the flat area at the Fix Point the background, on every frame of this drawing (a click in the viewer does it where clicked)"
        case .add: "Make the flat area at the Fix Point, and its outline, the subject (Option-click in the viewer)"
        case .object: "Make the whole thing at the Fix Point the subject, as macOS finds it (Shift-click in the viewer)"
        }
    }
}
