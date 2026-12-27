import SwiftUI

/// The credits items in a clip's menu in the Assets tab. A stretch that runs
/// up to or on from a sequence in its own video is offered **Add to OP 2**
/// first, by itself, as what was most likely meant. Then Mark as Opening
/// and Mark as Ending: once the series has some, each a submenu offering
/// them, those of the file's own season before the others, beside a new
/// one. See docs/credits.md.
struct CreditsMenu: View {
    let choices: (CreditsKind) -> [CreditsChoice]
    /// Off without a stretch of one video to mark.
    let canMark: Bool
    /// What to call the sequence it is part of; nil when it isn't of any.
    let partOf: String?
    let onMark: (CreditsKind, UUID?) -> Void
    let onExclude: () -> Void

    var body: some View {
        let all = CreditsKind.allCases.map { ($0, choices($0)) }
        if let partOf {
            Button("Not Part of \(partOf)", action: onExclude)
                .disabled(!canMark)
        }
        ForEach(all.flatMap { kind, choices in choices.filter { $0.effect == .adds }.map { (kind, $0) } }, id: \.1.id) { kind, choice in
            Button("Add to \(choice.sequence.label)") { onMark(kind, choice.id) }
                .disabled(!canMark)
        }
        ForEach(all, id: \.0) { kind, choices in
            let others = choices.filter { $0.effect != .adds }
            if others.isEmpty {
                Button(choices.isEmpty ? "Mark as \(kind.name)" : "Mark as New \(kind.name)") { onMark(kind, nil) }
                    .disabled(!canMark)
            } else {
                Menu("Mark as \(kind.name)") {
                    let nearby = others.filter(\.isNearby), far = others.filter { !$0.isNearby }
                    ForEach(nearby) { item($0, kind) }
                    if !nearby.isEmpty, !far.isEmpty { Divider() }
                    ForEach(far) { item($0, kind) }
                    Divider()
                    Button("New \(kind.name)") { onMark(kind, nil) }
                }
                .disabled(!canMark)
            }
        }
    }

    private func item(_ choice: CreditsChoice, _ kind: CreditsKind) -> some View {
        Button(Self.title(of: choice)) { onMark(kind, choice.id) }
            .help(choice.effect == .moves ? "This file has \(choice.sequence.label) elsewhere: its mark moves here" : "")
    }

    /// What an item for `choice` says.
    static func title(of choice: CreditsChoice) -> String {
        switch choice.effect {
        case .adds: "Add to \(choice.sequence.label)"
        case .moves: "Move \(choice.sequence.label) Here"
        case .joins: "Same as \(choice.sequence.label)"
        }
    }
}

/// The credits items as a video's VoiceOver actions: the menu's Add to
/// items, and Mark as Opening and Mark as Ending, which take the sequence
/// of its season the menu offers first, or begin one.
struct CreditsActions: ViewModifier {
    let isVideo: Bool
    let isCredits: Bool
    let adds: [CreditsSequence]
    let onMark: (CreditsKind) -> Void
    let onAdd: (CreditsSequence) -> Void
    let onExclude: () -> Void

    func body(content: Content) -> some View {
        content.accessibilityActions {
            if isCredits { Button("Not Part of Opening or Ending", action: onExclude) }
            if isVideo {
                ForEach(adds) { sequence in
                    Button("Add to \(sequence.label)") { onAdd(sequence) }
                }
                ForEach(CreditsKind.allCases, id: \.self) { kind in
                    Button("Mark as \(kind.name)") { onMark(kind) }
                }
            }
        }
    }
}
