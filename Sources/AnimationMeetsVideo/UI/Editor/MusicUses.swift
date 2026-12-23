import CoreMedia
import SwiftUI

/// Through which of the clips playing it each timeline is open, in one
/// window, for where the project's music lies along it (docs/project-music.md).
/// A timeline not here is open on its first use in Main. How the window is
/// looking, not part of the project.
@MainActor @Observable
final class MusicUses {
    private(set) var paths: [UUID: MusicPath] = [:]

    func view(of timelineID: UUID) -> MusicView {
        MusicView(timelineID: timelineID, path: paths[timelineID])
    }

    func show(_ timelineID: UUID, through path: MusicPath?) {
        paths[timelineID] = path
    }

    /// Goes into a nested timeline from `clipID` in `outerID`, as it is open.
    func enter(_ nestedID: UUID, from clipID: UUID?, in outerID: UUID, of project: EditingProject) {
        guard let clipID else { return show(nestedID, through: nil) }
        let uses = project.musicUses(of: outerID)
        let outer = (uses.first { $0.path == paths[outerID] } ?? uses.first)?.path ?? MusicPath(root: outerID, clips: [])
        show(nestedID, through: MusicPath(root: outer.root, clips: outer.clips + [clipID]))
    }
}

extension EnvironmentValues {
    /// The timeline the editor around a view has open, and through which
    /// clip, for reading a held drag as the editor shows the project.
    @Entry var musicView: MusicView?
}

extension ProjectState {
    /// The drag held, as the editor open on `view` shows the project.
    func held(in view: MusicView?) -> EditingProject? {
        guard let view else { return held }
        return held?[musicIn: view]
    }
}

/// Picks which use of the open timeline its music lines up with, beside
/// its name, when it is used in several places.
struct MusicUsePicker: View {
    let project: EditingProject
    let view: MusicView
    let onPick: (MusicPath) -> Void

    var body: some View {
        // A pattern shows no music to line up.
        let uses = project.timeline(id: view.timelineID)?.isPattern == true ? [] : project.musicUses(of: view.timelineID)
        if uses.count > 1, let shown = uses.first(where: { $0.path == view.path }) ?? uses.first {
            Menu {
                Picker("Music From", selection: Binding(get: { shown.path }, set: { onPick($0) })) {
                    ForEach(uses, id: \.path) { use in Text(name(of: use)).tag(use.path) }
                }
                .pickerStyle(.inline)
            } label: {
                Text(name(of: shown))
                    .font(Design.Typeface.label)
            }
            .menuStyle(.borderlessButton)
            .tint(Design.textSecondary)
            .fixedSize()
            .help("This timeline is used in \(uses.count) places. Pick the one its music lines up with.")
            .accessibilityLabel("Music lines up with")
            .accessibilityValue(name(of: shown))
        }
    }

    private func name(of use: MusicUse) -> String {
        guard let root = project.timeline(id: use.path.root) else { return "Timeline" }
        return "\(root.name) at \(use.start.timecode(frameRate: root.frameRate))"
    }
}
