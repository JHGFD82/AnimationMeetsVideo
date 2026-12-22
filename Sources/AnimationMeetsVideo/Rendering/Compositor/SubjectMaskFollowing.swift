import CoreMedia
import Foundation

/// Which footage a Subject Mask cuts to at a moment, and which of its
/// file's frames: a clip's own footage, or on an adjustment clip, the top
/// clip of footage it reaches then. Mattes are kept by file frame
/// (`SubjectMaskStore`), so the clip's speed, reversal and trim are
/// whatever its stack says.
enum SubjectMaskFollowing {
    struct Followed {
        /// The clip whose footage it is.
        let clip: DrawClip
        let media: MediaDraw
        /// The file's frame shown then.
        let frame: Int
    }

    /// Nil when `clip` follows no footage then: a graphic, a still, a
    /// nested timeline, or an adjustment over none (or over too few for
    /// `follows`).
    static func followed(by clip: DrawClip, at time: CMTime, follows: SubjectFollows = .top) -> Followed? {
        switch clip.content {
        case .media(let media):
            return frame(of: clip, media, at: time)
        case .adjustment(let adjustment):
            // Top first: the clip of footage nearest under it.
            let footage = adjustment.reached.lazy.flatMap(\.layerClips).filter { $0.range.containsTime(time) }.compactMap { reached -> Followed? in
                guard case .media(let media) = reached.content else { return nil }
                return frame(of: reached, media, at: time)
            }
            return follows == .top ? footage.first : follows.pick(Array(footage))
        case .group, .graphic, .masked:
            return nil
        }
    }

    private static func frame(of clip: DrawClip, _ media: MediaDraw, at time: CMTime) -> Followed? {
        guard media.still == nil, media.frameDuration.seconds > 0 else { return nil }
        let local = clip.stack.localTime(atRoot: time)
        let seconds = clip.stack.sourceTime(atLocal: local).seconds + media.alignmentOffset.seconds
        return Followed(clip: clip, media: media, frame: SubjectMaskStore.frame(at: seconds, frameDuration: media.frameDuration.seconds))
    }

    /// Whether `clip`'s stack has a Subject Mask that is on.
    static func usesSubjectMask(_ clip: DrawClip) -> Bool {
        clip.stack.effects.contains { $0.kind == .subjectMask && $0.enabled }
    }

    /// For a render's key: the matte `clip` cuts with at `time`, and when
    /// it was written (0 while it isn't made), so a render drawn without
    /// it, or before a fix made it again, is drawn again. Empty for a clip
    /// without a Subject Mask.
    static func keyText(of clip: DrawClip, at time: CMTime) -> String {
        guard usesSubjectMask(clip) else { return "" }
        // Each Subject Mask's, as they may follow different footage.
        let follows = Set(clip.stack.effects.filter { $0.kind == .subjectMask && $0.enabled }.map(\.subjectFollows))
        return SubjectFollows.allCases.filter(follows.contains).map { follows in
            guard let followed = followed(by: clip, at: time, follows: follows) else { return "s -\n" }
            let written = SubjectMaskStore.shared.stamp(of: followed.media.url, frame: followed.frame) ?? 0
            return "s \(followed.media.url.path) \(followed.frame) \(String(format: "%.6f", written))\n"
        }.joined()
    }
}
