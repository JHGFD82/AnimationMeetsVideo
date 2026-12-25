import Testing
@testable import AnimationMeetsVideo

/// The field over the Effects Library's effects.
@MainActor
struct EffectSearchTests {
    private func found(_ typed: String) -> [String] {
        EffectsListPanel.kinds.filter(EffectSearch(typed).matches).map(\.name)
    }

    @Test func nothingTypedListsEverything() {
        #expect(found("").count == EffectsListPanel.kinds.count)
        #expect(found("  ").count == EffectsListPanel.kinds.count)
    }

    @Test func aNameIsFoundWhateverItsCaseAndByPartOfIt() {
        #expect(found("gaussian") == ["Gaussian Blur"])
        #expect(found("GAUSS") == ["Gaussian Blur"])
        // Every word, in any order.
        #expect(found("blur gauss") == ["Gaussian Blur"])
        #expect(found("gaussian nothing").isEmpty)
    }

    /// A category's name finds all of it.
    @Test func aCategoryFindsItsEffects() {
        let blurs = EffectsListPanel.kinds.filter { $0.category == .blur }.map(\.name)
        #expect(Set(found("sharpen")).isSuperset(of: blurs))
        #expect(blurs.count > 1)
    }

    /// What isn't an effect is found by name where it is.
    @Test func whatIsElsewhereIsPointedTo() {
        #expect(EffectSearch("cross dissolve").elsewhere == "Cross Dissolve is in the Transitions tab.")
        #expect(EffectSearch("ellipse").elsewhere == "Ellipse is in the browser's Generators tab.")
        #expect(EffectSearch("wiggler").elsewhere == "Wiggler is in the Keyframe Designer, in the Design menu.")
        #expect(EffectSearch("no such thing").elsewhere == nil)
        #expect(EffectSearch("").elsewhere == nil)
    }
}
