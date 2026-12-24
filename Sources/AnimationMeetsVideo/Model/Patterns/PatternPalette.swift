import Foundation

/// Ready-made colors for a pattern's second and third colorings
/// (docs/pattern-designer.md, "Alternating colors"). They work on whatever
/// colors the art has, so the first coloring is always its own.
enum PatternPalette: String, CaseIterable, Hashable, Sendable {
    case shades, faded, inkwash, neighbors, opposites, triad, warmAndCool, sunset, ocean, forest, candy, gilded

    /// What a coloring is set to; all of it as drawn unless said.
    struct Look: Equatable, Sendable {
        var tint = [1.0, 1, 1, 1]
        var amount = 0.0
        var hue = 0.0
        var saturation = 100.0
        var brightness = 100.0

        /// In the order of `ControlKind.coloringControls`.
        fileprivate var values: [[Double]] { [tint, [amount], [hue], [saturation], [brightness]] }

        var change: ColorChange { ColorChange(hue: hue, saturation: saturation, tint: tint, amount: amount * tint[3], brightness: brightness) }
    }

    var name: String {
        switch self {
        case .shades: "Shades"
        case .faded: "Faded"
        case .inkwash: "Ink Wash"
        case .neighbors: "Near Hues"
        case .opposites: "Opposites"
        case .triad: "Triad"
        case .warmAndCool: "Warm and Cool"
        case .sunset: "Sunset"
        case .ocean: "Ocean"
        case .forest: "Forest"
        case .candy: "Candy"
        case .gilded: "Gilded"
        }
    }

    /// The second coloring and the third.
    var looks: [Look] {
        func tinted(_ red: Double, _ green: Double, _ blue: Double, _ amount: Double, brightness: Double = 100) -> Look {
            Look(tint: [red, green, blue, 1], amount: amount, brightness: brightness)
        }
        return switch self {
        case .shades: [Look(brightness: 65), Look(brightness: 35)]
        case .faded: [Look(saturation: 45, brightness: 90), Look(saturation: 0, brightness: 75)]
        case .inkwash: [Look(saturation: 0), Look(saturation: 0, brightness: 40)]
        case .neighbors: [Look(hue: 35), Look(hue: -35)]
        case .opposites: [Look(hue: 180), Look(hue: 180, brightness: 50)]
        case .triad: [Look(hue: 120), Look(hue: 240)]
        case .warmAndCool: [tinted(1, 0.55, 0.25, 80), tinted(0.3, 0.6, 1, 80)]
        case .sunset: [tinted(1, 0.42, 0.35, 90), tinted(0.56, 0.3, 0.72, 90)]
        case .ocean: [tinted(0.2, 0.78, 0.76, 90), tinted(0.16, 0.36, 0.74, 90)]
        case .forest: [tinted(0.55, 0.78, 0.32, 90), tinted(0.16, 0.48, 0.32, 90)]
        case .candy: [tinted(1, 0.55, 0.76, 90, brightness: 110), tinted(0.5, 0.9, 0.78, 90, brightness: 110)]
        case .gilded: [tinted(1, 0.8, 0.36, 100), tinted(0.2, 0.22, 0.34, 100)]
        }
    }
}

extension PatternSetup {
    /// How many colorings its instances take turns between.
    var coloringCount: ColoringCount { cell.choice(.colorings) ?? .one }

    /// The palette its colorings are set to, those in use: nil for one's own,
    /// or none.
    var palette: PatternPalette? {
        let used = ControlKind.coloringControls.prefix(coloringCount.number - 1)
        guard !used.isEmpty else { return nil }
        return PatternPalette.allCases.first { palette in
            zip(used, palette.looks).allSatisfy { kinds, look in
                zip(kinds, look.values).allSatisfy { kind, values in
                    guard let control = cell.control(kind), control.enabled, !control.isAnimated else { return false }
                    // A tint of nothing has no color to differ in.
                    return control.values(at: .zero) == values || (kind == kinds[0] && look.amount == 0)
                }
            }
        }
    }

    /// Sets both other colorings to `palette`, in place of what they were
    /// and of their keyframes. Without any yet, there are then as many as
    /// keep neighbors apart in the layout.
    mutating func paint(_ palette: PatternPalette) {
        if coloringCount == .one {
            let geometry = resolved(at: .zero).geometry
            let count = geometry.hasAlikeNeighbors(ColoringMap(2, on: geometry)) ? ColoringCount.three : .two
            cell.changeControl(.colorings) { $0.choice = count.rawValue }
        }
        for (kinds, look) in zip(ControlKind.coloringControls, palette.looks) {
            for (kind, values) in zip(kinds, look.values) {
                cell.changeControl(kind) { control in
                    control.enabled = true
                    control.number = AnimatedValue(ComponentValue(values: values))
                }
            }
        }
    }
}
