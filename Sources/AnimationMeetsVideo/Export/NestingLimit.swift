/// How much nesting one build of a timeline takes on. Each level of nested
/// timelines is a level of recursion in every walk of what is drawn, on
/// threads with half a megabyte of stack: 48 levels ran out of it and ended
/// the app. And a timeline used twice by one used twice, and so on, doubles
/// its clips at each level: 15 levels, a file of 68 KB, took 13 s and
/// 1.3 GB. So a build past either stops, and says why, before it makes them
/// (code-review-notes.md, F125).
final class NestingLimit {
    /// The most timelines one clip can be inside, besides the one built.
    static let deepest = 16
    /// The most clips in nested timelines, each counted every time a
    /// timeline it is in is used where it shows. A timeline's own clips
    /// aren't limited: they cost a file its size.
    static let mostClips = 20_000

    /// The most adjustment clips and nested timelines inside one another,
    /// as they are drawn. An adjustment clip holds those it reaches, so
    /// they add a level each as nesting does: a frame under 64 of them ran
    /// out of stack in a release build, one under 48 didn't. (A debug
    /// build's calls take more of it: about 21 is the most there.)
    static let deepestDrawing = 32

    /// The most clips drawn for one frame, each counted every time it is.
    static let mostDrawings = 20_000

    private var clips = 0

    /// Counts a clip about to be resolved in a nested timeline.
    func countClip() throws {
        clips += 1
        guard clips <= Self.mostClips else { throw CompositionError.tooManyNestedClips }
    }
}
