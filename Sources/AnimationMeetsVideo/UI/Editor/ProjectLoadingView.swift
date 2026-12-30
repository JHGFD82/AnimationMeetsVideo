import SwiftUI

/// Over the whole editor while its project opens (`ProjectOpening`), then
/// fading from it. `isStarting` covers a window that hasn't looked yet for
/// a project to open, so an empty editor doesn't flash up first.
struct ProjectLoadingCover: View {
    let opening: ProjectOpening
    let isStarting: Bool

    var body: some View {
        let isShown = isStarting || opening.step != nil
        ZStack {
            if isShown {
                ZStack {
                    Design.Surface.base.color.ignoresSafeArea()
                    if let step = opening.step {
                        ProjectLoadingView(name: opening.name, step: step, filesRead: opening.filesRead, fileCount: opening.fileCount)
                    }
                }
                .transition(.opacity)
            }
        }
        .editorAnimation(Design.Motion.fade, value: isShown)
        .onChange(of: opening.step, initial: true) { _, step in
            guard step == .reading else { return }
            AccessibilityNotification.Announcement("Opening \(opening.name)").post()
        }
    }
}

/// The loading screen, from plain values so a snapshot can draw it: the
/// app's mark, its playhead travelling along it as the project's media
/// files are read.
struct ProjectLoadingView: View {
    let name: String
    let step: ProjectOpening.Step
    let filesRead: Int
    let fileCount: Int
    /// A small project opens in a moment, whose words would only flash.
    @State private var isShown = false

    private static let quietFor: Duration = .milliseconds(250)
    private static let markScale: CGFloat = 1.75

    private var progress: Double {
        switch step {
        case .reading: fileCount > 0 ? Double(filesRead) / Double(fileCount) : 0
        case .drawing: 1
        }
    }

    private var detail: String {
        switch step {
        case .reading where fileCount > 0: "Reading media: \(filesRead) of \(fileCount) \(fileCount == 1 ? "file" : "files")"
        case .reading: "Reading the project"
        case .drawing: "Drawing the first picture"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.sheet) {
            TimelineMark(scale: Self.markScale, progress: progress)
                .editorAnimation(Design.Motion.value, value: progress)
            VStack(alignment: .leading, spacing: Design.Space.close) {
                Text(name)
                    .font(Design.Typeface.display)
                    .foregroundStyle(Design.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: Design.Space.step) {
                    ProgressView()
                        .controlSize(.small)
                    Text(detail)
                        .font(Design.Typeface.body.monospacedDigit())
                        .foregroundStyle(Design.textSecondary)
                }
            }
        }
        .frame(width: TimelineMark.width * Self.markScale, alignment: .leading)
        .opacity(isShown ? 1 : 0)
        .task {
            try? await Task.sleep(for: Self.quietFor)
            withAnimation(Design.Motion.respecting(Design.Motion.fade)) { isShown = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Opening \(name)")
        .accessibilityValue(detail)
        .accessibilityAddTraits(.updatesFrequently)
    }
}
