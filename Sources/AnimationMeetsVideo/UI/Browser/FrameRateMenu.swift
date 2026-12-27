import SwiftUI

extension MediaClip {
    /// Whether the file has a frame rate a timeline can be set to: stills
    /// and sound have none, and Timeline Settings takes 1 to 240 fps.
    var hasTimelineFrameRate: Bool { kind == .video && (1...240).contains(frameRate) }
}

/// Change Timeline to 23.98 fps in a video's menu in the Assets tab: gives
/// the project's timeline the video's frame rate, or with several
/// timelines is a submenu of them, the open one first. See docs/browser.md.
struct FrameRateMenu: View {
    struct Item: Identifiable, Equatable {
        var id: UUID
        var title: String
        /// Off for a timeline already at the rate.
        var canChange: Bool
    }

    let clip: MediaClip
    let items: [Item]
    let onChange: (UUID) -> Void

    init(clip: MediaClip, project: EditingProject, activeTimelineID: UUID, onChange: @escaping (UUID) -> Void) {
        self.clip = clip
        self.items = Self.items(for: clip, in: project, activeTimelineID: activeTimelineID)
        self.onChange = onChange
    }

    var body: some View {
        if clip.hasTimelineFrameRate {
            let title = "Change Timeline to \(Self.rateText(clip.frameRate))"
            if items.count > 1 {
                Menu(title) {
                    ForEach(items) { item in
                        Button(item.title) { onChange(item.id) }
                            .disabled(!item.canChange)
                    }
                }
            } else if let only = items.first {
                Button(title) { onChange(only.id) }
                    .disabled(!only.canChange)
            }
        }
    }

    /// Every timeline with the rate it has now, the open one first and the
    /// rest in the project's order.
    static func items(for clip: MediaClip, in project: EditingProject, activeTimelineID: UUID) -> [Item] {
        let open = project.timelines.filter { $0.id == activeTimelineID }
        let others = project.timelines.filter { $0.id != activeTimelineID }
        return (open + others).map { timeline in
            let state = timeline.id == activeTimelineID ? "open, " : ""
            return Item(
                id: timeline.id, title: "\(timeline.name) (\(state)\(rateText(timeline.frameRate)))",
                canChange: project.canMatchFrameRate(timeline.id, to: clip)
            )
        }
    }

    /// "24 fps", "23.98 fps".
    static func rateText(_ rate: Double) -> String {
        "\(String(format: "%g", (rate * 100).rounded() / 100)) fps"
    }
}

/// The same as a video's VoiceOver action, for the open timeline.
struct FrameRateAction: ViewModifier {
    let clip: MediaClip
    let onChange: () -> Void

    func body(content: Content) -> some View {
        content.accessibilityActions {
            if clip.hasTimelineFrameRate {
                Button("Change Open Timeline to \(FrameRateMenu.rateText(clip.frameRate))", action: onChange)
            }
        }
    }
}
