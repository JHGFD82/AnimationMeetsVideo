import CoreMedia
import SwiftUI

/// The strip under the title of the Pattern Designer's card, as the Mask
/// Designer's: play and step, how long the pattern is, what the viewer
/// shows, snapping, and Undo, Cancel and Done. A pattern of one frame has
/// nothing to play or step through, and no last frame to look at.
struct PatternDesignerBar: View {
    @Bindable var design: PatternDesignController
    let session: PatternDesignSession
    let playback: PlaybackModel
    let playhead: PlayheadState
    let frameRate: Double
    let frame: CMTime
    let hasArt: Bool
    let isOnePicture: Bool
    /// Whether it has a ripple that is on, to show or not.
    var hasRipple = false
    let duration: PatternDurationField?
    let onSeek: (CMTime) -> Void
    @AppStorage(Preferences.snapping) private var snapping = true
    @Environment(KeyframeGraphHUDs.self) private var graphs: KeyframeGraphHUDs?

    var body: some View {
        // Narrow, with shorter names.
        ViewThatFits(in: .horizontal) {
            row(isCompact: false)
            row(isCompact: true)
        }
        .font(Design.Typeface.label)
        .controlSize(.small)
        .padding(.leading, Design.Space.rail)
        .frame(minHeight: 36)
        .rail(.raised)
        .toolEdge(.patternDesigner)
        .background(WindowReader { [weak card = design.card] window in card?.attach(to: window) })
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Pattern Designer")
        // The Pattern menu, which is there while this is. It stays under a
        // designer's card opened over it, dimmed, rather than going.
        .focusedSceneValue(\.patternActions, PatternActions(
            design: design, isResting: graphs?.designerCard != nil, hasRipple: hasRipple, isOnePicture: isOnePicture,
            now: { [playhead] in playhead.actionTime }, seek: onSeek
        ))
    }

    private func row(isCompact: Bool) -> some View {
        HStack(spacing: Design.Space.step) {
            ToolGlyph(tone: .patternDesigner)
            if !isOnePicture {
                transport(isCompact: isCompact)
                Groove(axis: .vertical).frame(height: 18)
            }
            // Here as well as in the settings, which a narrow window has no
            // room for while a clip is selected.
            duration
            Groove(axis: .vertical).frame(height: 18)
            Picker("View", selection: $design.view) {
                ForEach(PatternView.allCases) { view in
                    Text(isCompact && view == .neighbors ? "Neighbors" : view.name).accessibilityLabel(view.name).tag(view)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("What the viewer shows while this is open: the art alone, the art among its neighbors, dimmed, or the finished pattern")
            .accessibilityLabel("Viewer Shows")
            if hasRipple {
                Toggle(isCompact ? "Ripple" : "Show Ripple", isOn: $design.seesRipple)
                    .toggleStyle(.button)
                    .fixedSize()
                    .accessibilityLabel("Show Ripple")
                    .help("Show the finished pattern with its ripple, or at rest. Clips of it and exports always have it.")
            }
            if !isOnePicture {
                Toggle(isCompact ? "Last Frame" : "Show Last Frame", isOn: $design.showsLastFrame)
                    .toggleStyle(.button)
                    .fixedSize()
                    .accessibilityLabel("Show Last Frame")
                    .help("Show the finished pattern's first and last frames side by side, to judge how it loops")
            }
            Toggle(isOn: $snapping) { Image(systemName: Design.Symbol.snap) }
                .toggleStyle(.icon)
                .help(snapping ? "Snapping on (N)" : "Snapping off (N)")
                .accessibilityLabel("Snapping")
            Groove(axis: .vertical).frame(height: 18)
            Button(isCompact ? "Fit Cell" : "Fit Cell to Art") { design.fitCell(at: playhead.actionTime) }
                .fixedSize()
                .accessibilityLabel("Fit Cell to Art")
                .help("Make the cell the smallest that holds the art shown, with its Spacing, and center it on the art. No clip is moved.")
            check
            Spacer(minLength: 0)
            DraftCardFooter(
                undo: session.draftUndo,
                cancelHelp: session.opened == nil ? "Close without keeping the new pattern" : "Put the pattern back as it was and close",
                doneHelp: "Keep the pattern and close", onCancel: design.cancel, onDone: { design.done() }
            )
            .fixedSize()
        }
    }

    /// Runs in the background, counting as it goes; pressed again it goes to
    /// the next fault, or stops one still looking.
    private var check: some View {
        let checker = design.checker
        return Button {
            if checker.isRunning { checker.stop() } else { design.check(from: playhead.actionTime, seek: onSeek) }
        } label: {
            Text(checker.progress.map { "Checking \(Int($0 * 100))%" } ?? "Check").monospacedDigit().frame(minWidth: 40)
        }
        .help(checker.isRunning ? "Stop looking" : "Look through the pattern for gaps and overlaps, and go to the next frame with one")
        .accessibilityLabel(checker.isRunning ? "Stop Checking" : "Check")
        .accessibilityValue(checker.progress.map { "\(Int($0 * 100)) percent" } ?? checker.report ?? "")
    }

    /// Compact, the playhead's time is left to the timeline's header under it.
    private func transport(isCompact: Bool) -> some View {
        HStack(spacing: 0) {
            step("backward.end", "Go to the Start") { onSeek(.zero) }
            step("chevron.left", "Previous Frame") { onSeek(CMTimeMaximum(.zero, CMTimeSubtract(playhead.actionTime, frame))) }
            Button(action: playback.togglePlayback) {
                Image(systemName: playback.isPlaying ? Design.Symbol.pause : Design.Symbol.play).frame(width: 18)
            }
            .disabled(!hasArt)
            .help(playback.isPlaying ? "Pause (Space)" : "Play (Space)")
            .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")
            step("chevron.right", "Next Frame") { onSeek(CMTimeAdd(playhead.actionTime, frame)) }
            if !isCompact {
                PlayheadReader(playhead: playhead) { time in
                    Text(time.timecode(frameRate: frameRate))
                        .font(Design.Typeface.timecode)
                        .foregroundStyle(Design.textPrimary)
                        .frame(width: 100)
                        .accessibilityLabel("Playhead")
                }
            }
        }
        .buttonStyle(.icon)
    }

    private func step(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button {
            if playback.isPlaying { playback.togglePlayback() }
            action()
        } label: { Image(systemName: symbol) }
            .help(label)
            .accessibilityLabel(label)
    }
}
