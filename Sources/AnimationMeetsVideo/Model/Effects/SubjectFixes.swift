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

    var edit: SubjectEdit { SubjectEdit(x: x, y: y, kind: kind) }

    /// For a render's key and the store's: the fixes, in a stable order.
    static func text(_ fixes: [SubjectFix]) -> String {
        fixes.map { "\($0.frame):\($0.kind.rawValue):\(String(format: "%.5f", $0.x)),\(String(format: "%.5f", $0.y))" }
            .joined(separator: ";")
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
