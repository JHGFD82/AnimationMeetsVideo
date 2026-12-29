import SwiftUI

/// The key of the project at the last step of a held drag, kept rather
/// than worked out again at the next (`TimelineEditorSurface.drawHeld`).
/// Not observed: nothing drawn reads it.
@MainActor
final class LastHeld {
    var key: CompositionKey?
}

/// Follows a value drag held to one side of the project (see
/// `ProjectState`) for the surface. Only this reads `held`, so a step of
/// the drag runs this body rather than the surface's.
struct HeldDragFollower: View {
    let state: ProjectState
    /// Shows a step; returns whether the viewer drew it.
    let draw: (_ held: EditingProject, _ previous: EditingProject?) -> Bool
    /// The drag is no longer held: it ended, or was let go.
    let end: (_ drew: Bool) -> Void
    /// Whether the viewer drew any step of this drag.
    @State private var drew = false

    var body: some View {
        Color.clear
            .onChange(of: state.held) { previous, held in
                if let held {
                    if draw(held, previous) { drew = true }
                } else {
                    end(drew)
                    drew = false
                }
            }
    }
}
