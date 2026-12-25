import CoreMedia
import Foundation

/// The Color kernel's math for one color, in double precision, for what is
/// worked out from a few of a picture's colors rather than drawn: a white
/// balance from the eyedropper, a match to another shot. The pictures are
/// the kernel's alone (`ColorKernels`); `ColorTests` holds the two
/// together.
enum ColorMath {
    typealias RGB = SIMD3<Double>

    /// Where black, mid gray and white sit on ACEScct's curve.
    static let logBlack = 0.0729055341958355, logMid = 0.4135884, logWhite = 0.5547945
    static let luma = RGB(0.2126, 0.7152, 0.0722)

    // MARK: A timeline's values and light

    /// The light of a timeline's value, 1 for reference white.
    static func linear(_ e: Double, in space: ProjectColorSpace) -> Double {
        let a = abs(e), sign = e < 0 ? -1.0 : 1.0
        switch space {
        case .rec709: return sign * (a < 0.081 ? a / 4.5 : pow((a + 0.099) / 1.099, 1 / 0.45))
        case .rec2020PQ:
            let p = pow(min(a, 1), 1 / PQ.m2)
            return sign * pow(max(p - PQ.c1, 0) / (PQ.c2 - PQ.c3 * p), 1 / PQ.m1) * 10_000 / 203
        case .rec2020HLG:
            let s = a <= 0.5 ? a * a / 3 : (exp((a - HLG.c) / HLG.a) + HLG.b) / 12
            return sign * s / HLG.white
        }
    }

    static func encoded(linear l: Double, in space: ProjectColorSpace) -> Double {
        let a = abs(l), sign = l < 0 ? -1.0 : 1.0
        switch space {
        case .rec709: return sign * (a < 0.018 ? 4.5 * a : 1.099 * pow(a, 0.45) - 0.099)
        case .rec2020PQ:
            let p = pow(a * 203 / 10_000, PQ.m1)
            return sign * pow((PQ.c1 + PQ.c2 * p) / (1 + PQ.c3 * p), PQ.m2)
        case .rec2020HLG:
            let s = a * HLG.white
            return sign * (s <= 1.0 / 12 ? (3 * s).squareRoot() : HLG.a * Foundation.log(12 * s - HLG.b) + HLG.c)
        }
    }

    private enum PQ {
        static let m1 = 0.1593017578125, m2 = 78.84375, c1 = 0.8359375, c2 = 18.8515625, c3 = 18.6875
    }

    private enum HLG {
        static let a = 0.17883277, b = 0.28466892, c = 0.55991073, white = 0.26500502
    }

    // MARK: The log curve

    static func log(_ l: Double) -> Double {
        l <= 0.0078125 ? 10.5402377416545 * l + logBlack : (log2(l) + 9.72) / 17.52
    }

    static func light(log t: Double) -> Double {
        t <= 0.155251141552511 ? (t - logBlack) / 10.5402377416545 : exp2(t * 17.52 - 9.72)
    }

    /// A tone: 0 for black, 1 for reference white, on the log curve.
    static func tone(_ e: Double, in space: ProjectColorSpace) -> Double {
        (log(linear(e, in: space)) - logBlack) / (logWhite - logBlack)
    }

    static func encoded(tone t: Double, in space: ProjectColorSpace) -> Double {
        encoded(linear: light(log: logBlack + t * (logWhite - logBlack)), in: space)
    }

    /// The hue of a timeline's color in its tones, 0 to 360 degrees from
    /// red, as Hue Range's kernel has it; nil for a gray.
    static func hue(of color: RGB, in space: ProjectColorSpace) -> Double? {
        let c = each(color) { tone($0, in: space) }, high = c.max(), spread = high - c.min()
        guard spread > 0.005 else { return nil }
        let hue = high == c.x ? (c.y - c.z) / spread : high == c.y ? 2 + (c.z - c.x) / spread : 4 + (c.x - c.y) / spread
        return (hue < 0 ? hue + 6 : hue) * 60
    }

    static func each(_ c: RGB, _ change: (Double) -> Double) -> RGB { RGB(change(c.x), change(c.y), change(c.z)) }

    // MARK: The steps

    /// `color`, a timeline's values, after `ops`, as light.
    static func light(of color: RGB, after ops: [ColorOp], in space: ProjectColorSpace) -> RGB {
        var c = each(color) { linear($0, in: space) }
        for op in ops {
            let v = SIMD4<Double>(op.value)
            let all = RGB(v.y, v.z, v.w)
            if !op.kind.worksInLinearLight { c = each(c, log) }
            switch op.kind {
            case .exposure: c *= exp2(v.x)
            case .temperature: c *= RGB(exp2(0.5 * v.x), 1, exp2(-0.5 * v.x))
            case .tint: c *= RGB(exp2(0.25 * v.x), exp2(-0.5 * v.x), exp2(0.25 * v.x))
            case .gain: c *= v.x * all
            case .contrast: c = RGB(repeating: logMid) + (c - RGB(repeating: logMid)) * v.x
            case .saturation:
                let y = (c * luma).sum()
                c = RGB(repeating: y) + (c - RGB(repeating: y)) * v.x
            case .lift: c = RGB(lift(c.x, v.x + v.y), lift(c.y, v.x + v.z), lift(c.z, v.x + v.w))
            case .gamma: c = RGB(gamma(c.x, v.x * v.y), gamma(c.y, v.x * v.z), gamma(c.z, v.x * v.w))
            }
            if !op.kind.worksInLinearLight { c = each(c) { light(log: $0) } }
        }
        return c
    }

    /// Lift on one channel of the log curve.
    static func lift(_ t: Double, _ amount: Double) -> Double {
        t + amount * (1 - (t - logBlack) / (logWhite - logBlack)).clamped(between: 0, and: 1)
    }

    /// Gamma on one channel of the log curve.
    static func gamma(_ t: Double, _ amount: Double) -> Double {
        let x = (t - logBlack) / (logWhite - logBlack)
        return logBlack + (x > 0 ? pow(x, 1 / max(amount, 0.0001)) : x) * (logWhite - logBlack)
    }
}

extension Effect {
    /// The steps a Color effect takes at source time `time`, in order, as
    /// the folding makes them (`StackFolding`).
    func colorOps(at time: CMTime) -> [ColorOp] {
        guard kind == .color else { return [] }
        return controls.compactMap { $0.enabled && !$0.isNoOp ? ColorOp($0, at: time) : nil }
    }

    /// The steps ahead of the first of `kinds`: what a color has been
    /// through when it reaches them.
    func colorOps(before kinds: Set<ControlKind>, at time: CMTime) -> [ColorOp] {
        var head = self
        head.controls = Array(controls.prefix { !kinds.contains($0.kind) })
        return head.colorOps(at: time)
    }
}
