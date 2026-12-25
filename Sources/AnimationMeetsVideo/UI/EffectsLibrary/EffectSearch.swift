import Foundation

/// What is typed over the Effects Library's effects, and what it finds.
struct EffectSearch: Equatable {
    /// The words typed, each of which has to be found, in any order.
    private let words: [String]

    init(_ typed: String) {
        words = typed.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    var isEmpty: Bool { words.isEmpty }

    /// Whether every word is in one of `names`, whatever their case and
    /// accents; so is everything with nothing typed.
    func matches(_ names: String...) -> Bool {
        words.allSatisfy { word in names.contains { $0.localizedStandardContains(word) } }
    }

    /// An effect is found by its name, its category's, or a word of each.
    func matches(_ kind: EffectKind) -> Bool { matches(kind.name, kind.category.name) }

    /// Where something of that name is instead, for a search that found no
    /// effect: the other things looked for among them. Nil for nothing.
    var elsewhere: String? {
        guard !isEmpty else { return nil }
        if let generator = EffectKind.generators.first(where: { matches($0.name) }) {
            return "\(generator.name) is in the browser's Generators tab."
        }
        if let transition = TransitionKind.allCases.first(where: { matches($0.name) }) {
            return "\(transition.name) is in the Transitions tab."
        }
        if let method = EffectKind.all.first(where: { $0.isKeyframing && matches($0.name) }) {
            return "\(method.name) is in the Keyframe Designer, in the Design menu."
        }
        return nil
    }
}
