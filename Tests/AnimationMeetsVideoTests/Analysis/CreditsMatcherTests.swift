import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

@Suite struct CreditsMatcherTests {
    /// Numbers that come out the same every run.
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state ^ (state >> 29)
        }
    }

    private static let rate = 24

    /// A change for every frame of some footage: now and then a cut, and
    /// something moving.
    private static func footage(_ seconds: Int, seed: UInt64) -> [UInt8] {
        var dice = Dice(state: seed)
        var moving: UInt8 = 0
        return (0..<(seconds * rate)).map { _ in
            if Int.random(in: 0..<12, using: &dice) == 0 { moving = UInt8.random(in: 0...14, using: &dice) }
            return Int.random(in: 0..<40, using: &dice) == 0 ? UInt8.random(in: 60...200, using: &dice) : moving
        }
    }

    private static func sound(_ seconds: Int, seed: UInt64) -> [UInt8] {
        var dice = Dice(state: seed)
        var level: UInt8 = 150
        return (0..<(seconds * AudioEnvelope.windowsPerSecond)).map { index in
            if index % 9 == 0 { level = UInt8.random(in: 90...230, using: &dice) }
            return level
        }
    }

    private static func trace(_ scores: [UInt8], _ levels: [UInt8]?) -> CreditsTrace {
        CreditsTrace(
            scores: ChangeScoreTrack(timescale: Int32(rate), times: scores.indices.map(Int64.init), scores: scores),
            audio: levels.map { AudioEnvelope(startWindow: 0, levels: $0) }
        )
    }

    private static func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: CMTimeScale(rate)) }
    private static func range(_ from: Double, _ to: Double) -> CMTimeRange { CMTimeRange(start: time(from), end: time(to)) }

    private static let openingPictures = footage(30, seed: 1)
    private static let openingSound = sound(30, seed: 2)
    /// The opening 10 s in.
    private static let source = trace(
        footage(10, seed: 3) + openingPictures + footage(60, seed: 4), sound(10, seed: 5) + openingSound + sound(60, seed: 6)
    )

    private func find(in candidate: CreditsTrace) throws -> CreditsMatch? {
        try CreditsMatcher.find(Self.range(10, 40), in: Self.source, among: [candidate])[0]
    }

    @Test func theSameFootageIsFoundToTheFrame() throws {
        let candidate = Self.trace(
            Self.footage(47, seed: 7) + Self.openingPictures + Self.footage(40, seed: 8),
            Self.sound(47, seed: 9) + Self.openingSound + Self.sound(40, seed: 10)
        )
        #expect(try find(in: candidate) == CreditsMatch(range: Self.range(47, 77), agreement: .same))
    }

    /// Another mix, or a dub.
    @Test func otherSoundOverTheSameFootageIsStillTheSame() throws {
        let candidate = Self.trace(Self.footage(5, seed: 11) + Self.openingPictures + Self.footage(40, seed: 12), Self.sound(75, seed: 13))
        #expect(try find(in: candidate) == CreditsMatch(range: Self.range(5, 35), agreement: .same))
    }

    /// An ending's song over the last scene must not hide that scene.
    @Test func theSameSongOverOtherPicturesIsToldApart() throws {
        let candidate = Self.trace(Self.footage(90, seed: 14), Self.sound(20, seed: 15) + Self.openingSound + Self.sound(40, seed: 16))
        let found = try #require(try find(in: candidate))
        #expect(found.agreement == .otherPictures)
        #expect(!found.isSameFootage)
        #expect(abs(found.range.start.seconds - 20) < 0.05)
    }

    @Test func aCutThatDiffersInPartSaysWhere() throws {
        var pictures = Self.openingPictures
        pictures.replaceSubrange((20 * Self.rate)..<(26 * Self.rate), with: Self.footage(6, seed: 17))
        let candidate = Self.trace(Self.footage(15, seed: 18) + pictures + Self.footage(40, seed: 19), nil)
        let found = try #require(try find(in: candidate))
        guard case .partly(let seconds) = found.agreement else {
            Issue.record("\(found.agreement)")
            return
        }
        #expect((16...22).contains(seconds))
    }

    @Test func stillPicturesAreFoundBySound() throws {
        let still = [UInt8](repeating: 1, count: 30 * Self.rate)
        let source = Self.trace(Self.footage(10, seed: 20) + still + Self.footage(20, seed: 21), Self.sound(10, seed: 22) + Self.openingSound + Self.sound(20, seed: 23))
        let candidate = Self.trace(Self.footage(25, seed: 24) + still + Self.footage(9, seed: 25), Self.sound(25, seed: 26) + Self.openingSound + Self.sound(9, seed: 27))
        let found = try CreditsMatcher.find(Self.range(10, 40), in: source, among: [candidate])[0]
        #expect(found == CreditsMatch(range: Self.range(25, 55), agreement: .soundOnly))
    }

    @Test func anEpisodeWithoutItGivesNothing() throws {
        #expect(try find(in: Self.trace(Self.footage(120, seed: 28), Self.sound(120, seed: 29))) == nil)
        #expect(try find(in: CreditsTrace()) == nil)
        #expect(try find(in: Self.trace([], [])) == nil)
        // Shorter than what is looked for.
        #expect(try find(in: Self.trace(Self.footage(9, seed: 30), Self.sound(9, seed: 31))) == nil)
        #expect(try find(in: Self.trace([UInt8](repeating: 0, count: 2400), [UInt8](repeating: 0, count: 10_000))) == nil)
    }

    /// Frames that come at the same rate aren't footage that is the same:
    /// two videos that change on every frame once matched at 24 a second.
    @Test func videosThatAlwaysMoveDontMatchByTheirFrames() throws {
        func moving(_ seed: UInt64, holding frames: Int) -> CreditsTrace {
            var dice = Dice(state: seed)
            let values = (0..<(60 * Self.rate / frames)).map { _ in UInt8.random(in: 20...255, using: &dice) }
            return Self.trace(values.flatMap { [UInt8](repeating: $0, count: frames) }, nil)
        }
        for frames in [1, 5] {
            #expect(try CreditsMatcher.find(Self.range(20, 40), in: moving(40, holding: frames), among: [moving(41, holding: frames)]) == [nil])
        }
    }

    /// Marked from the second of two quick cuts, what is between them in
    /// every episode is taken in, and no more.
    @Test func framesSharedJustOutsideAreTakenIn() throws {
        let lead: [UInt8] = [90, 0, 51, 41, 0, 23, 0, 12, 0, 12], rest: [UInt8] = [61] + Self.openingPictures.dropFirst()
        func episode(_ seconds: Int, _ seed: UInt64, _ cut: UInt8) -> CreditsTrace {
            Self.trace(Self.footage(seconds, seed: seed) + [cut] + lead.dropFirst() + rest + Self.footage(20, seed: seed + 1), nil)
        }
        let source = episode(10, 50, 90), others = [episode(20, 52, 70), episode(30, 54, 160)]
        func frames(_ from: Int, _ to: Int) -> CMTimeRange {
            CMTimeRange(start: CMTime(value: Int64(from), timescale: 24), end: CMTime(value: Int64(to), timescale: 24))
        }
        let marked = frames(250, 970)
        let found = try CreditsMatcher.find(marked, in: source, among: others)
        #expect(found.map { $0?.range } == [frames(490, 1210), frames(730, 1450)])
        let wider = CreditsMatcher.widen(marked, in: source, matches: found, among: others)
        #expect(wider.0 == frames(240, 970))
        #expect(wider.1.map { $0?.range } == [frames(480, 1210), frames(720, 1450)])
        // Unrelated outside it: left as marked.
        let alone = CreditsMatcher.widen(Self.range(10, 40), in: Self.source, matches: [nil], among: [others[0]])
        #expect(alone.0 == Self.range(10, 40))
    }

    /// Nothing is guessed from a stretch too short to be told by.
    @Test func aShortStretchIsNotLookedFor() throws {
        #expect(try CreditsMatcher.find(Self.range(10, 20), in: Self.source, among: [Self.source]) == [nil])
    }

    /// Cut a few frames short by the end of the file.
    @Test func creditsMayRunToTheEndOfTheFile() throws {
        let candidate = Self.trace(Self.footage(50, seed: 32) + Self.openingPictures.dropLast(6), nil)
        let found = try #require(try find(in: candidate))
        #expect(found.agreement == .same)
        #expect(found.range == CMTimeRange(start: Self.time(50), end: Self.time(79.75)))
    }

    /// A replaced file's scores are in its own time; marks are in the
    /// original's.
    @Test func aReplacedFilesMatchIsInOriginalTime() throws {
        var candidate = Self.trace(Self.footage(47, seed: 33) + Self.openingPictures + Self.footage(40, seed: 34), nil)
        candidate.mapping = OriginalTimeMapping(offset: Self.time(5))
        #expect(try find(in: candidate)?.range == Self.range(42, 72))
    }
}
