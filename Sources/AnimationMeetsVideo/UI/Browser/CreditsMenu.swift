import SwiftUI

/// Mark as Opening and Mark as Ending in a clip's menu in the Clips tab.
/// Once the series has some, each is a submenu offering them, for an
/// episode that repeats one, beside a new one. See docs/credits.md.
struct CreditsMenu: View {
    let sequences: (CreditsKind) -> [CreditsSequence]
    /// Off without a stretch of one video to mark.
    let canMark: Bool
    let onMark: (CreditsKind, UUID?) -> Void

    var body: some View {
        ForEach(CreditsKind.allCases, id: \.self) { kind in
            let existing = sequences(kind)
            if existing.isEmpty {
                Button("Mark as \(kind.name)") { onMark(kind, nil) }
                    .disabled(!canMark)
            } else {
                Menu("Mark as \(kind.name)") {
                    ForEach(existing) { sequence in
                        Button("Same as \(sequence.label)") { onMark(kind, sequence.id) }
                    }
                    Divider()
                    Button("New \(kind.name)") { onMark(kind, nil) }
                }
                .disabled(!canMark)
            }
        }
    }
}

/// Mark as Opening and Mark as Ending as a video's VoiceOver actions.
struct CreditsActions: ViewModifier {
    let isVideo: Bool
    let onMark: (CreditsKind) -> Void

    func body(content: Content) -> some View {
        content.accessibilityActions {
            if isVideo {
                ForEach(CreditsKind.allCases, id: \.self) { kind in
                    Button("Mark as \(kind.name)") { onMark(kind) }
                }
            }
        }
    }
}
