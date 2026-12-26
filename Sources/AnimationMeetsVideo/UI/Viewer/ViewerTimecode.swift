import AppKit
import CoreMedia
import SwiftUI

/// The playhead's timecode under the picture: the one number meant to be
/// read from across the desk. A view of its own so following the time
/// rebuilds only this. It keeps its width and its one line whatever is
/// beside it.
///
/// A click makes it a field to type where to go in, as `FrameTimecode`
/// reads it. Return goes there, or beeps and leaves the field as it is for
/// what isn't a time, or isn't in the timeline; Escape, or a click
/// elsewhere, leaves the playhead where it is.
struct ViewerTimecode: View {
    let playback: PlaybackModel
    let frameRate: Double
    /// Goes to a frame of the timeline; false when it has no such frame.
    /// Nil where there is nowhere to go.
    var onGo: ((Int) -> Bool)?

    @State private var isEditing = false
    @State private var isHovering = false

    var body: some View {
        let shown = playback.currentTime.timecode(frameRate: frameRate)
        if let onGo {
            Button { isEditing = true } label: { text(shown) }
                .buttonStyle(.plain)
                .opacity(isEditing ? 0 : 1)
                .background {
                    RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous)
                        .fill(Design.Surface.overlay.color)
                        .padding(.horizontal, -4)
                        .opacity(isHovering && !isEditing ? 1 : 0)
                }
                .onHover { isHovering = $0 }
                .overlay(alignment: .leading) {
                    if isEditing { ViewerTimecodeField(shown: shown, frameRate: frameRate, isEditing: $isEditing, onGo: onGo) }
                }
                .help("Click to type a time to go to: 3: or 3s, 1:12, 3m 2s, or 48f")
                .accessibilityLabel("Timecode")
                .accessibilityValue(shown)
                .accessibilityHint("Type a time to go to")
        } else {
            text(shown)
        }
    }

    private func text(_ shown: String) -> some View {
        Text(shown)
            .font(Design.Typeface.timecode)
            .foregroundStyle(Design.textPrimary)
            .lineLimit(1)
            .fixedSize()
            .contentShape(Rectangle())
    }
}

/// The field a click on the timecode opens, over it, so that nothing beside
/// it moves.
private struct ViewerTimecodeField: View {
    let shown: String
    let frameRate: Double
    @Binding var isEditing: Bool
    let onGo: (Int) -> Bool

    @State private var draft = ""
    @FocusState private var isFocused: Bool
    /// Return was refused: the field keeps the keyboard it may let go of.
    @State private var isRefused = false

    var body: some View {
        TextField("Time", text: $draft)
            .textFieldStyle(.plain)
            .labelsHidden()
            .font(Design.Typeface.timecode)
            .foregroundStyle(Design.textPrimary)
            .focused($isFocused)
            .background(Design.Surface.well.color, in: RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous)
                    .strokeBorder(isRefused ? Design.statusDanger : Design.accent, lineWidth: 1.5)
                    .padding(.horizontal, -4)
            }
            .accessibilityLabel("Time to go to")
            .onSubmit(submit)
            .onExitCommand { isEditing = false }
            .onChange(of: draft) { _, _ in isRefused = false }
            .onChange(of: isFocused) { _, focused in
                guard !focused else { return }
                if isRefused { isFocused = true } else { isEditing = false }
            }
            .onAppear {
                draft = shown
                isFocused = true
            }
    }

    private func submit() {
        if let frame = FrameTimecode.frames(draft, frameRate: frameRate), onGo(frame) {
            isEditing = false
        } else {
            NSSound.beep()
            isRefused = true
            isFocused = true
        }
    }
}

extension Timeline {
    /// When `frame` begins, for going there; nil before the start and past
    /// the end, where the playhead can't go.
    func time(ofFrame frame: Int) -> CMTime? {
        guard frame >= 0, let count = Int32(exactly: frame) else { return nil }
        let time = CMTimeMultiply(frameDuration, multiplier: count)
        return time <= duration ? time : nil
    }
}

extension ViewerHandlesSource {
    /// Goes to a frame of the timeline shown, by `seek`; false when it has
    /// no such frame.
    @MainActor func go(toFrame frame: Int, by seek: (CMTime) -> Void) -> Bool {
        guard let time = project.wrappedValue.timeline(id: timelineID)?.time(ofFrame: frame) else { return false }
        seek(time)
        return true
    }
}
