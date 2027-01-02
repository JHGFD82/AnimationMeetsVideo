import SwiftUI

/// Over the middle of the viewer while Subject Masks' mattes are being
/// made: what is being done in the part of it under way, which file, how
/// far, and how many scenes are left, since until a frame's matte is made
/// its Subject Mask cuts nothing. The picture isn't dimmed and the pointer
/// goes through it, so the timeline can be scrubbed and the picture worked
/// on meanwhile.
struct SubjectMaskProgress: View {
    let playback: PlaybackModel
    @Environment(RenderScheduler.self) private var renderer: RenderScheduler?

    /// The notice of a clip still being copied has the middle of the viewer
    /// to itself.
    private func isCovered(_ renderer: RenderScheduler) -> Bool {
        !renderer.processing.isEmpty && !playback.isPlaying
            && ProcessingNotice.span(in: renderer.processing, playhead: playback.currentTime, skim: playback.skimTime) != nil
    }

    var body: some View {
        if let renderer, let note = renderer.subjectMasks.progressNote, !isCovered(renderer) {
            SubjectMaskProgressCard(name: note.name, progress: note.progress, scenesLeft: renderer.subjectMasks.stretchesLeft)
                .padding(Design.Space.group)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false)
        }
    }
}

/// The card itself, from plain values, so a snapshot can draw it.
struct SubjectMaskProgressCard: View {
    let name: String
    /// 0...1, of the scene under way, both parts of it.
    let progress: Double
    /// The scene under way included.
    let scenesLeft: Int

    private var phase: SubjectMaskMaker.Phase { SubjectMaskMaker.Phase(at: progress) }
    private var percent: Int { Int((min(max(progress, 0), 1) * 100).rounded()) }

    /// What is being done, in a few words.
    static func summary(of phase: SubjectMaskMaker.Phase) -> String {
        switch phase {
        case .finding: "Studying the scene…"
        case .cutting: "Tracing every edge…"
        }
    }

    private var step: String { "Subject Mask, step \(phase.rawValue) of \(SubjectMaskMaker.Phase.allCases.count)" }

    private var others: String? {
        switch scenesLeft {
        case ...1: nil
        case 2: "1 more scene"
        default: "\(scenesLeft - 1) more scenes"
        }
    }

    /// A long file name with its middle left out, so the card stays narrow.
    static func shortened(_ name: String, to length: Int = 28) -> String {
        guard name.count > length else { return name }
        let half = (length - 1) / 2
        return name.prefix(half) + "…" + name.suffix(length - 1 - half)
    }

    var body: some View {
        HStack(spacing: Design.Space.group) {
            ProgressRing(progress: progress, lineWidth: 4, color: Design.accent)
                .frame(width: 44, height: 44)
                .overlay {
                    Text("\(percent)%")
                        .font(Design.Typeface.numericSmall)
                        .foregroundStyle(Design.textPrimary)
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.summary(of: phase))
                    .font(Design.Typeface.title)
                    .foregroundStyle(Design.textPrimary)
                Text(step)
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textPrimary)
                Text(Self.shortened(name) + (others.map { " · \($0)" } ?? ""))
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textSecondary)
            }
            .lineLimit(1)
        }
        .padding(.horizontal, Design.Space.sheet)
        .padding(.vertical, Design.Space.group)
        .fixedSize()
        .beveledChip(fill: Design.Surface.overlay.color, radius: Design.Radius.panel, strong: true)
        .shadow(color: .black.opacity(0.5), radius: 12, y: 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Finding the subject in \(name)")
        .accessibilityValue("\(Self.summary(of: phase)) Step \(phase.rawValue) of \(SubjectMaskMaker.Phase.allCases.count), \(percent) percent" + (others.map { ", \($0)" } ?? ""))
        .accessibilityHint("Until it is found in a frame, its Subject Masks cut nothing there")
    }
}
