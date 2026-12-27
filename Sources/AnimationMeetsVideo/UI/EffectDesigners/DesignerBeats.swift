import CoreMedia
import SwiftUI

/// Builds `content` with the beats a designer shows: those of the music its
/// timeline is cut to (`EditingProject.musicBeats`), or none with the beats
/// turned off (`DesignerBeatsToggle`). They are found again only when the
/// music or its beats change, not with every step of a drag.
struct DesignerBeats<Content: View>: View {
    let project: EditingProject
    let timeline: Timeline
    @ViewBuilder let content: ([BeatMarker]) -> Content

    @AppStorage(Preferences.designersShowBeats) private var showsBeats = true
    @State private var beats: [BeatMarker] = []

    /// What the beats are found from.
    private struct Source: Equatable {
        var isOn: Bool
        var music: [TimelineLayer]
        /// Each file's track, by the track's own ID.
        var tracks: [UUID: UUID]
    }

    var body: some View {
        let music = showsBeats ? timeline.layers.filter { $0.kind == .music } : []
        let tracks = music.isEmpty ? [:] : DetectedBeats.shared.tracks
        content(beats)
            .onChange(of: Source(isOn: showsBeats, music: music, tracks: tracks.mapValues(\.id)), initial: true) { _, source in
                beats = source.music.isEmpty ? [] : project.musicBeats(in: timeline, tracks: tracks)
            }
    }
}

/// Shows or hides the music's beats in every designer: one setting for all
/// of them, the Motion Designer's included.
struct DesignerBeatsToggle: View {
    @AppStorage(Preferences.designersShowBeats) private var showsBeats = true

    var body: some View {
        Toggle(isOn: $showsBeats) { Image(systemName: Design.Symbol.beats) }
            .toggleStyle(.icon)
            .help(showsBeats ? "Hide the music\u{2019}s beats" : "Show the music\u{2019}s beats")
            .accessibilityLabel("Beats")
    }
}
