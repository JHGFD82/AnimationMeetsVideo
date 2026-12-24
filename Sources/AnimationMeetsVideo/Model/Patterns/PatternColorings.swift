import CoreGraphics
import Foundation
import simd

/// How many colorings a pattern's instances take turns between
/// (docs/pattern-designer.md, "Alternating colors").
enum ColoringCount: String, CaseIterable, Sendable {
    case one, two, three

    var name: String {
        switch self {
        case .one: "Off"
        case .two: "Two"
        case .three: "Three"
        }
    }

    var number: Int {
        switch self {
        case .one: 1
        case .two: 2
        case .three: 3
        }
    }
}

/// What a coloring makes of a color: three sums of its red, green and blue
/// and nothing added, so it works on a color already multiplied by its
/// alpha, and on a gradient's stops as on what lies between them.
struct ColorChange: Equatable, Sendable {
    var matrix = matrix_identity_double3x3

    static let none = ColorChange()

    init() {}

    /// The hue turned by so many degrees, then the saturation, then so much
    /// of `tint` (red, green and blue), which white becomes and black
    /// doesn't, then the brightness: percentages, all but the hue.
    init(hue: Double, saturation: Double, tint: [Double], amount: Double, brightness: Double) {
        let light = SIMD3(0.2126, 0.7152, 0.0722)
        /// Each row sums the color in the shares `light`, times `color`'s.
        func gray(_ color: SIMD3<Double>) -> simd_double3x3 {
            simd_double3x3(columns: (color * light.x, color * light.y, color * light.z))
        }
        let white = gray(SIMD3(repeating: 1)), id = matrix_identity_double3x3
        let angle = hue * .pi / 180
        // As CSS turns a hue: grays stay, and so does how light a color is.
        let across = simd_double3x3(rows: [SIMD3(-0.2126, -0.7152, 0.9278), SIMD3(0.143, 0.14, -0.283), SIMD3(-0.7874, 0.7152, 0.0722)])
        let turned = white + cos(angle) * (id - white) + sin(angle) * across
        let saturated = white + saturation / 100 * (id - white)
        let share = amount / 100
        let tinted = (1 - share) * id + share * gray(SIMD3(tint[0], tint[1], tint[2]))
        matrix = brightness / 100 * (tinted * (saturated * turned))
    }

    /// As the GPU reads it.
    var sampled: simd_float3x3 {
        simd_float3x3(columns: (SIMD3<Float>(matrix.columns.0), SIMD3<Float>(matrix.columns.1), SIMD3<Float>(matrix.columns.2)))
    }

    /// `color` (red, green, blue and maybe alpha) changed, within what the
    /// picture's space holds.
    func applied(to color: [Double]) -> [Double] {
        guard color.count >= 3 else { return color }
        let made = matrix * SIMD3(color[0], color[1], color[2])
        return [made.x, made.y, made.z].map { min(max($0, 0), 1) } + color.dropFirst(3)
    }
}

extension ControlKind {
    /// The controls of each coloring after the first, the art as it is drawn.
    static let coloringControls: [[ControlKind]] = [
        [.secondTint, .secondTintAmount, .secondHue, .secondSaturation, .secondBrightness],
        [.thirdTint, .thirdTintAmount, .thirdHue, .thirdSaturation, .thirdBrightness],
    ]
}

extension Effect {
    /// The controls of a cell's colors.
    static let colorControls = [ControlKind.colorings] + ControlKind.coloringControls.flatMap { $0 }

    /// The control of a new cell's colors that is at `index` of them. Its ID
    /// comes from the cell's, so that it is the same each time it is put
    /// back.
    private func freshColor(_ index: Int) -> EffectControl {
        let kind = Self.colorControls[index]
        var bytes = id.uuid
        withUnsafeMutableBytes(of: &bytes) { $0[15] ^= UInt8(index + 1) }
        var control = EffectControl(kind: kind, enabled: kind.startsEnabled)
        control.id = UUID(uuid: bytes)
        // As one picked and put back has it.
        control.choice = kind.defaultChoice
        return control
    }

    /// A cell without the controls of its colors while they are all as a new
    /// one's, which a file leaves out.
    var leavingOutColors: Effect {
        guard Self.colorControls.indices.allSatisfy({ control(Self.colorControls[$0]) == freshColor($0) }) else { return self }
        var bare = self
        bare.controls.removeAll { Self.colorControls.contains($0.kind) }
        return bare
    }

    /// Puts in the controls of a cell's colors that it hasn't got.
    mutating func addMissingColors() {
        for (index, kind) in Self.colorControls.enumerated() where control(kind) == nil { controls.append(freshColor(index)) }
    }

    /// A new cell, its colors as a file that leaves them out gives them.
    static var newCell: Effect {
        var cell = Effect(kind: .patternCell)
        cell.controls.removeAll { colorControls.contains($0.kind) }
        cell.addMissingColors()
        return cell
    }
}

extension ResolvedPattern {
    /// Which instance has which coloring.
    var coloring: ColoringMap { ColoringMap(colorings.count, on: geometry) }

    /// The layout's strides, each as many times over as brings the colorings
    /// round.
    var coloredStrides: [CGVector] {
        let geometry = geometry
        return zip([geometry.strides.0, geometry.strides.1], ColoringMap(colorings.count, on: geometry).rounds).map { stride, times in
            CGVector(dx: stride.dx * Double(times), dy: stride.dy * Double(times))
        }
    }
}
