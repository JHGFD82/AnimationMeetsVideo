import Foundation
import Observation

/// How far a project is on its way to the screen, for the loading screen
/// over its window (`ProjectLoadingCover`): its package is read, its media
/// files one by one, and then the viewer draws its first picture, which is
/// waited for too, since the editor is there before it with a black viewer.
///
/// Apart from the session, so a file read redraws the loading screen and
/// not the window.
@MainActor
@Observable
final class ProjectOpening {
    enum Step: Equatable {
        case reading, drawing
    }

    /// Nil while nothing is opening: the loading screen is gone.
    private(set) var step: Step?
    /// The project's name, kept as the loading screen fades.
    private(set) var name = ""
    /// Of `fileCount` media files, which is 0 until the project file says
    /// how many there are.
    private(set) var filesRead = 0
    private(set) var fileCount = 0

    /// How long the first picture is waited for: a heavy timeline's can
    /// take longer, and the rest of the editor works meanwhile.
    @ObservationIgnored private let longestDrawing: Duration
    @ObservationIgnored private var givingUp: Task<Void, Never>?

    init(longestDrawing: Duration = .seconds(5)) {
        self.longestDrawing = longestDrawing
    }

    func began(_ url: URL) {
        givingUp?.cancel()
        name = RecentProjects.name(of: url)
        filesRead = 0
        fileCount = 0
        step = .reading
    }

    /// Told from the reading's own tasks, so perhaps out of order.
    func read(_ count: Int, of total: Int) {
        guard step == .reading else { return }
        fileCount = total
        filesRead = max(filesRead, count)
    }

    /// The project is in the editor, which says when its picture is there
    /// (`ended`).
    func loaded() {
        guard step == .reading else { return }
        step = .drawing
        givingUp = Task { [weak self, longestDrawing] in
            try? await Task.sleep(for: longestDrawing)
            guard !Task.isCancelled else { return }
            self?.ended()
        }
    }

    /// The picture is there, or the project didn't open.
    func ended() {
        givingUp?.cancel()
        givingUp = nil
        step = nil
    }
}
