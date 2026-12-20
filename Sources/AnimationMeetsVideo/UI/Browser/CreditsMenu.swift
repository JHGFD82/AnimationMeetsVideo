import SwiftUI

/// Mark as Opening and Mark as Ending in a clip's menu in the Clips tab.
/// Once the series has some, each is a submenu offering them, for an
/// episode that repeats one, beside a new one. See docs/credits.md.
struct CreditsMenu: View {
    let sequences: (CreditsKind) -> [CreditsSequence]
    /// Off without a stretch of one video to mark.
    let canMark: Bool
    /// Whether that stretch runs on from a sequence in its own video, so it
    /// is added to it.
    let adds: (UUID) -> Bool
    /// What to call the sequence it is part of; nil when it isn't of any.
    let partOf: String?
    let onMark: (CreditsKind, UUID?) -> Void
    let onExclude: () -> Void

    var body: some View {
        if let partOf {
            Button("Not Part of \(partOf)", action: onExclude)
                .disabled(!canMark)
        }
        ForEach(CreditsKind.allCases, id: \.self) { kind in
            let existing = sequences(kind)
            if existing.isEmpty {
                Button("Mark as \(kind.name)") { onMark(kind, nil) }
                    .disabled(!canMark)
            } else {
                Menu("Mark as \(kind.name)") {
                    ForEach(existing) { sequence in
                        Button("\(adds(sequence.id) ? "Add to" : "Same as") \(sequence.label)") { onMark(kind, sequence.id) }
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
    let isCredits: Bool
    let onMark: (CreditsKind) -> Void
    let onExclude: () -> Void

    func body(content: Content) -> some View {
        content.accessibilityActions {
            if isCredits { Button("Not Part of Opening or Ending", action: onExclude) }
            if isVideo {
                ForEach(CreditsKind.allCases, id: \.self) { kind in
                    Button("Mark as \(kind.name)") { onMark(kind) }
                }
            }
        }
    }
}
