import SwiftUI

/// Over the viewer's bottom right corner while Subject Masks' mattes are
/// being made: which file, how far, and how many scenes are left, since
/// until a frame's matte is made its Subject Mask cuts nothing.
struct SubjectMaskProgress: View {
    @Environment(RenderScheduler.self) private var renderer: RenderScheduler?

    var body: some View {
        if let maker = renderer?.subjectMasks, let note = maker.progressNote {
            SubjectMaskProgressChip(name: note.name, progress: note.progress, scenesLeft: maker.stretchesLeft)
                .padding(Design.Space.group)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
    }
}

/// The chip itself, from plain values, so a snapshot can draw it.
struct SubjectMaskProgressChip: View {
    let name: String
    /// 0...1, of the scene under way.
    let progress: Double
    /// The scene under way included.
    let scenesLeft: Int

    /// A long file name with its middle left out, so the chip stays clear
    /// of the Center and Fit chips.
    static func shortened(_ name: String, to length: Int = 28) -> String {
        guard name.count > length else { return name }
        let half = (length - 1) / 2
        return name.prefix(half) + "…" + name.suffix(length - 1 - half)
    }

    private var percent: Int { Int((progress * 100).rounded()) }

    private var others: String? {
        switch scenesLeft {
        case ...1: nil
        case 2: "1 more scene"
        default: "\(scenesLeft - 1) more scenes"
        }
    }

    var body: some View {
        HStack(spacing: Design.Space.close) {
            ProgressView(value: min(max(progress, 0), 1))
                .progressViewStyle(.circular)
                .controlSize(.mini)
            Text("Subject Mask: \(Self.shortened(name)) \(percent)%")
                .font(Design.Typeface.label)
            if let others {
                Text(others)
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textSecondary)
                    .lineLimit(1)
            }
        }
        .foregroundStyle(Design.textPrimary)
        .padding(.horizontal, Design.Space.close)
        .padding(.vertical, 3)
        .fixedSize()
        .beveledChip(fill: Design.Surface.overlay.color, radius: Design.Radius.control, strong: true)
        .help("Finding the subject in \(name) for its Subject Masks. Until a frame's is found, they cut nothing there.")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Finding the subject in \(name)")
        .accessibilityValue("\(percent) percent" + (others.map { ", \($0)" } ?? ""))
    }
}
