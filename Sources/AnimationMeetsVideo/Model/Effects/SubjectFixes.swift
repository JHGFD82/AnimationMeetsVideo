import CoreMedia
import Foundation

/// A person's fix to what a Subject Mask cuts to (docs/subject-mask.md,
/// "Click to fix"): a click on a frame of its footage. Kept on the effect,
/// as the person's work, and saved with the project. It holds for every
/// frame showing the same drawing, and its frame teaches the frames round
/// it, as one whose matte the shot's colors agree with does.
struct SubjectFix: Hashable, Sendable {
    /// The footage clicked: the clip's own, or on an adjustment clip the
    /// footage it reached there.
    var assetID: UUID
    /// The frame of the file, as mattes are numbered (`SubjectMaskStore`).
    var frame: Int
    /// Where, from the footage's top left, as fractions of its size.
    var x: Double
    var y: Double
    var kind: SubjectEdit.Kind
    /// The brush's stroke, for `brushOut` and `brushIn`, in the same terms
    /// as `x` and `y`.
    var stroke: SubjectStroke?

    var edit: SubjectEdit { SubjectEdit(x: x, y: y, kind: kind, stroke: stroke) }

    /// For a render's key and the store's: the fixes, in a stable order. A
    /// stroke is named by a digest of its points, so a long one keeps the
    /// key short, and by the rules strokes are settled by
    /// (`SubjectFixing.brushRules`), so a change to them makes again, and
    /// renders again, only what holds strokes.
    static func text(_ fixes: [SubjectFix]) -> String {
        fixes.map { fix in
            var text = "\(fix.frame):\(fix.kind.rawValue):\(String(format: "%.5f", fix.x)),\(String(format: "%.5f", fix.y))"
            if let stroke = fix.stroke { text += "~" + Self.digest(of: stroke) + "/r\(SubjectFixing.brushRules)" }
            return text
        }
        .joined(separator: ";")
    }

    /// FNV-1a over the stroke's points and radius, as written to 5 places.
    private static func digest(of stroke: SubjectStroke) -> String {
        let written = stroke.points.map { String(format: "%.5f,%.5f", $0.x, $0.y) }.joined(separator: " ") + String(format: "/%.5f", stroke.radius)
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in written.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}

extension Effect {
    /// Which footage a Subject Mask on an adjustment clip follows.
    var subjectFollows: SubjectFollows {
        guard control(.subjectFollows)?.enabled != false else { return .top }
        return choice(.subjectFollows, as: SubjectFollows.self) ?? .top
    }

    /// Whether a Subject Mask's mattes snap to ink outlines.
    var snapsToInk: Bool {
        control(.subjectSnap)?.enabled == false || choice(.subjectSnap, as: SubjectSnap.self) != .off
    }

    /// What a Subject Mask shows.
    var subjectView: SubjectMaskView {
        guard control(.subjectView)?.enabled != false else { return .result }
        return choice(.subjectView, as: SubjectMaskView.self) ?? .result
    }
}

extension EditingProject {
    /// Every Subject Mask fix of the project's timelines, by the footage
    /// clicked, in the order they were made.
    var subjectFixes: [UUID: [SubjectFix]] {
        var fixes: [UUID: [SubjectFix]] = [:]
        for timeline in timelines {
            for layer in timeline.layers {
                for clip in layer.clips {
                    for effect in clip.effects where effect.kind == .subjectMask && effect.enabled {
                        for fix in effect.subjectFixes { fixes[fix.assetID, default: []].append(fix) }
                    }
                }
            }
        }
        return fixes
    }
}
