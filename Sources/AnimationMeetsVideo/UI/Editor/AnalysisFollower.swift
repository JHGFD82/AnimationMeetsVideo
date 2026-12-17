import SwiftUI

/// Follows what the analysis finds, for the editor, whose body reads none
/// of it: read there, each video's scenes arriving redrew the whole editor
/// (F188 in docs/code-review-notes.md).
struct AnalysisFollower: View {
    let analysis: AssetAnalysis
    /// The beats found so far, at first and whenever they change.
    let onBeats: ([UUID: BeatTrack]) -> Void
    /// The assets with scenes changed.
    let onScenes: () -> Void

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onChange(of: analysis.beats, initial: true) { _, beats in onBeats(beats) }
            .onChange(of: Set(analysis.tracks.keys)) { _, _ in onScenes() }
            .accessibilityHidden(true)
    }
}
