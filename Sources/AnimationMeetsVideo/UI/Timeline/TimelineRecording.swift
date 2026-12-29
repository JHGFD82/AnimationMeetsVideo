import SwiftUI

// Recording takes from the header's record button (see `RecordPopover`
// and `TakeRecording`).
extension TimelineView {
    /// The button, and the popover it opens. A pattern has no Sound layers
    /// for a take to go on; one begun on another timeline can still be
    /// stopped.
    @ViewBuilder var recordButton: some View {
        if !timeline.isPattern || takeRecording.isInUse {
            let isRecording = takeRecording.recorder.isRecording
            Button {
                takeRecording.isShown = true
            } label: {
                Image(systemName: isRecording ? "record.circle.fill" : Design.Symbol.record)
                    .foregroundStyle(isRecording ? Design.statusDanger : Design.textSecondary)
            }
            .help(isRecording ? "Recording: open to stop" : "Record a take from a microphone or an app onto a new Sound layer")
            .accessibilityLabel(isRecording ? "Recording" : "Record")
            .popover(isPresented: $takeRecording.isShown) {
                RecordPopover(
                    recorder: takeRecording.recorder, isSaving: takeRecording.isSaving, onRecord: startRecording,
                    onStop: { [takeRecording] in Task { await takeRecording.stopAndKeep() } }, error: takeRecording.error
                )
            }
        }
    }

    private func startRecording(_ source: RecordingSource, playing: Bool) {
        let place = TakeRecording.Place(
            timelineID: timelineID, playback: playback, window: hostWindow.window,
            packageURL: { [renderer] in renderer?.packageURL },
            add: { [host] clip, start, timelineID in
                host.dispatch(.editProject { $0.addRecording(clip, at: start, in: timelineID) })
            }
        )
        Task { [takeRecording, playheadTime] in await takeRecording.start(source, playing: playing, from: playheadTime, in: place) }
    }
}
