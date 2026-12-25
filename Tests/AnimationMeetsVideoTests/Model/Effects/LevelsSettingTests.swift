import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Levels' sliders and channels (docs/effects-correction.md, "Levels").
@Suite struct LevelsSettingTests {
    private var levels: EffectKind { get throws { try #require(EffectKind(rawValue: "levels")) } }

    @Test func eachThumbIsWhereItsNumberIs() {
        var setting = LevelsSetting.neutral
        #expect(LevelsSetting.Part.allCases.map(setting.place) == [0, 0.5, 1, 0, 1])
        setting.inputBlack = 20
        setting.inputWhite = 80
        // Halfway between is gamma 1, and a quarter of the way gamma 2.
        #expect(abs(setting.place(of: .gamma) - 0.5) < 1e-9)
        #expect(abs(setting.value(of: .gamma, at: 0.35) - 2) < 1e-9)
        for part in LevelsSetting.Part.allCases {
            let value = setting.value(of: part, at: 0.42)
            var moved = setting
            moved[part] = value
            #expect(abs(moved.place(of: part) - 0.42) < 1e-6, "\(part)")
        }
        // The gray thumb goes along as the black and white ones move.
        setting.gamma = 2
        #expect(abs(setting.place(of: .gamma) - 0.35) < 1e-9)
        setting.inputBlack = 40
        #expect(abs(setting.place(of: .gamma) - 0.5) < 1e-9)
    }

    @Test func thePointsStayInOrder() {
        var setting = LevelsSetting.neutral
        setting.inputBlack = 30
        setting.inputWhite = 60
        #expect(setting.value(of: .inputBlack, at: 0.9) == 59 && setting.value(of: .inputWhite, at: 0.1) == 31)
        #expect(LevelsSetting.gammaRange.contains(setting.value(of: .gamma, at: 0)) && LevelsSetting.gammaRange.contains(setting.value(of: .gamma, at: 1)))
        #expect(setting.apply(0.3) == 0 && abs(setting.apply(0.6) - 1) < 1e-9)
        // White past reference white, for highlights, waits at the end.
        setting.inputWhite = 200
        #expect(setting.place(of: .inputWhite) == 1)
    }

    /// The rows are those of the channel shown, and any with keyframes.
    @Test func otherChannelsRowsAreLeftOut() throws {
        var effect = Effect(kind: try levels)
        func shown(_ channel: Int) -> [String] { effect.controls.filter { !effect.isOfAnotherChannel($0, than: channel) }.map(\.kind.savedName) }
        #expect(shown(0).prefix(5) == ["inputBlack", "levelsGamma", "inputWhite", "outputBlack", "outputWhite"])
        #expect(shown(1).prefix(5) == ["redInputBlack", "redGamma", "redInputWhite", "redOutputBlack", "redOutputWhite"])
        // Amount goes with them all.
        #expect(shown(0).count == 6 && shown(2).last == shown(0).last)
        let gamma = try #require(effect.kind.toneGraph?.levels[1].gamma)
        effect.changeControl(gamma) {
            $0.number = AnimatedValue(ComponentValue(values: [1]), keyframes: [Keyframe(time: .zero, value: ComponentValue(values: [1]))])
        }
        #expect(shown(0).contains("redGamma"))
    }

    @Test func aDeletedNumberComesBackInItsPlace() throws {
        var effect = Effect(kind: try levels)
        let before = effect.controls.map(\.kind), gamma = before[1]
        effect.controls.remove(at: 1)
        effect.changeListedControl(gamma) { $0.number = AnimatedValue(ComponentValue(values: [2])) }
        #expect(effect.controls.map(\.kind) == before && effect.control(gamma)?.values(at: .zero) == [2])
    }

    // MARK: Opening an older project

    /// Levels as it was saved with one set of numbers and a channel, black
    /// at 15% and white at 85%, and then opened.
    private func opened(channel: String, isOn: Bool) throws -> (effect: Effect, blackID: UUID) {
        var made = Effect(kind: try levels)
        made.controls[0].number = AnimatedValue(ComponentValue(values: [15]))
        made.controls[2].number = AnimatedValue(ComponentValue(values: [85]))
        let data = try JSONEncoder().encode(ProjectFile.EffectEntry(made))
        var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let old: Set<String> = ["inputBlack", "levelsGamma", "inputWhite", "outputBlack", "outputWhite", "amount"]
        var controls = try #require(json["controls"] as? [[String: Any]]).filter { old.contains($0["kind"] as? String ?? "") }
        var picker: [String: Any] = ["id": UUID().uuidString, "kind": "levelsChannel", "value": channel]
        if !isOn { picker["enabled"] = false }
        controls.insert(picker, at: 0)
        json["controls"] = controls
        let entry = try JSONDecoder().decode(ProjectFile.EffectEntry.self, from: JSONSerialization.data(withJSONObject: json))
        return (try #require(entry.effect), made.controls[0].id)
    }

    @Test(arguments: [("rgb", true, 0), ("red", true, 1), ("blue", true, 3), ("red", false, 0)])
    func anOlderOneKeepsItsLookOnItsChannel(channel: String, isOn: Bool, index: Int) throws {
        let (effect, blackID) = try opened(channel: channel, isOn: isOn)
        let all = try #require(try levels.toneGraph?.levels)
        let listed = Effect(kind: try levels).controls.map(\.kind)
        #expect(effect.controls.map(\.kind) == listed)
        for (place, levels) in all.enumerated() {
            let setting = levels.setting(of: effect, at: .zero)
            if place == index {
                #expect(setting.inputBlack == 15 && setting.inputWhite == 85 && setting.gamma == 1)
                // Keyframes and expressions on it still find it.
                #expect(effect.control(levels.inputBlack)?.id == blackID)
            } else {
                #expect(setting == .neutral, "\(levels.name)")
            }
        }
    }
}
