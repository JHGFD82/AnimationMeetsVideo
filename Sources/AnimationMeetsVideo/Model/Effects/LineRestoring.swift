import Foundation

// Restore Lines (see docs/effects-keying.md, "Restore Lines"): finds the
// outlines of a clip's picture before a key, matte or mask and draws them
// again over what the stack has made of it. The drawing is the package's;
// this is where in the stack one goes, and what it reads.

extension EffectKind {
    /// Whether it cuts the picture by what is in it or by a shape, and so
    /// may cut into the outlines: Matte, the keys and the masks, a
    /// person's own packages among them. Not those that only tidy what a
    /// key left.
    var cutsPicture: Bool {
        if self == .matte { return true }
        let tidying: Set<String> = ["spillSuppressor", "matteChoker", "alphaTools", "restoreLines"]
        return category == .keying && !tidying.contains(rawValue)
    }

    /// Whether it moves the picture, so that the outlines of the picture
    /// before it no longer lie where they belong after it.
    fileprivate var movesPicture: Bool { self == .transform || category == .distortion }
}

extension TimelineClip {
    /// The Restore Lines that reads the picture before effect `effectID`.
    func lineRestorer(of effectID: UUID) -> Effect? {
        effects.first { $0.kind == .restoreLines && $0.against == effectID }
    }
}

extension EditingProject {
    /// Adds a Restore Lines that reads the clip's picture before
    /// `effectID`, a key, matte or mask: at the end of the stack, so no
    /// effect after the key draws over the lines, but above the first
    /// effect that moves the picture, which then moves the lines with it.
    /// Returns its ID, or nil for an effect that cuts nothing or has one.
    @discardableResult
    mutating func restoreLines(cutBy effectID: UUID, onClip clipID: UUID, in timelineID: UUID) -> UUID? {
        guard let clip = clipAndLayer(clipID, in: timelineID)?.clip,
              let cut = clip.effects.index(of: effectID), clip.effects[cut].kind.cutsPicture,
              clip.lineRestorer(of: effectID) == nil
        else { return nil }
        let end = clip.effects[(cut + 1)...].firstIndex { $0.enabled && $0.kind.movesPicture } ?? clip.effects.count
        guard let added = addEffect(.restoreLines, toClip: clipID, in: timelineID, at: end) else { return nil }
        editEffect(added, ofClip: clipID, in: timelineID) { $0.against = effectID }
        return added
    }
}
