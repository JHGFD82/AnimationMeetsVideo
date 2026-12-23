import CoreMedia
import SwiftUI

/// The strip along the top of the Pattern Designer's card: its name, play
/// and step, what the viewer shows, snapping, and Cancel and Done.
struct PatternDesignerBar: View {
    @Bindable var design: PatternDesignController
    let session: PatternDesignSession
    let playback: PlaybackModel
    let playhead: PlayheadState
    let frameRate: Double
    let frame: CMTime
    let onSeek: (CMTime) -> Void
    @AppStorage(Preferences.snapping) private var snapping = true

    var body: some View {
        // Narrow, without what the window says elsewhere.
        ViewThatFits(in: .horizontal) {
            row(isCompact: false)
            row(isCompact: true)
        }
        .font(Design.Typeface.label)
        .controlSize(.small)
        .padding(.horizontal, Design.Space.rail)
        .frame(height: Self.height)
        .rail(.raised)
        .toolEdge(.patternDesigner)
        .background(WindowReader { [weak card = design.card] window in card?.attach(to: window) })
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Pattern Designer")
    }

    private func row(isCompact: Bool) -> some View {
        HStack(spacing: Design.Space.step) {
            ToolGlyph(tone: .patternDesigner)
            if !isCompact {
                Text(design.card?.title ?? Design.ToolTone.patternDesigner.name)
                    .font(Design.Typeface.panelTitle)
                    .foregroundStyle(Design.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(minWidth: 180, idealWidth: 180, maxWidth: 260, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
            }
            Groove(axis: .vertical).frame(height: 18)
            transport
            Groove(axis: .vertical).frame(height: 18)
            Picker("View", selection: $design.view) {
                ForEach(PatternView.allCases) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("What the viewer shows while this is open: the art alone, the art among its neighbors, dimmed, or the finished pattern")
            .accessibilityLabel("Viewer Shows")
            Toggle(isCompact ? "Last Frame" : "Show Last Frame", isOn: $design.showsLastFrame)
                .toggleStyle(.button)
                .fixedSize()
                .accessibilityLabel("Show Last Frame")
                .help("Show the finished pattern's first and last frames side by side, to judge how it loops")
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
            history
            // ⌘. rather than Escape, which lets go of what is selected, as in
            // the other designers.
            Button("Cancel", action: design.cancel)
                .keyboardShortcut(".", modifiers: .command)
                .help(session.opened == nil ? "Close without keeping the new pattern (⌘.)" : "Put the pattern back as it was and close (⌘.)")
            Button("Done") { design.done() }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                .tint(Design.accentFill)
                .help("Keep the pattern and close (⌘Return)")
        }
    }

    static let height: CGFloat = 36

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

    private var history: some View {
        HStack(spacing: 0) {
            Button(action: session.undo) { Image(systemName: Design.Symbol.undo) }
                .disabled(!session.canUndo)
                .help("\(session.undoManager.undoMenuItemTitle) (⌘Z)")
                .accessibilityLabel(session.undoManager.undoMenuItemTitle)
            Button(action: session.redo) { Image(systemName: Design.Symbol.redo) }
                .disabled(!session.canRedo)
                .help("\(session.undoManager.redoMenuItemTitle) (⇧⌘Z)")
                .accessibilityLabel(session.undoManager.redoMenuItemTitle)
        }
        .buttonStyle(.icon)
    }

    private var transport: some View {
        HStack(spacing: 0) {
            step("backward.end", "Go to the Start") { onSeek(.zero) }
            step("chevron.left", "Previous Frame") { onSeek(CMTimeMaximum(.zero, CMTimeSubtract(playhead.actionTime, frame))) }
            Button(action: playback.togglePlayback) {
                Image(systemName: playback.isPlaying ? Design.Symbol.pause : Design.Symbol.play).frame(width: 18)
            }
            .help(playback.isPlaying ? "Pause (Space)" : "Play (Space)")
            .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")
            step("chevron.right", "Next Frame") { onSeek(CMTimeAdd(playhead.actionTime, frame)) }
            PlayheadReader(playhead: playhead) { time in
                Text(time.timecode(frameRate: frameRate))
                    .font(Design.Typeface.timecode)
                    .foregroundStyle(Design.textPrimary)
                    .frame(width: 100)
                    .accessibilityLabel("Playhead")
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
