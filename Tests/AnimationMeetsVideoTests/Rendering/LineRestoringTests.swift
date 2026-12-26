import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Restore Lines (docs/effects-keying.md): where it goes in a stack, and
/// the lines it draws through the compositor, on a drawing whose lines are
/// known.
@Suite struct LineRestoringTests {
    private typealias Color = SIMD4<Float>

    private static let teal = Color(0.32, 0.6, 0.64, 1)
    private static let cream = Color(0.95, 0.9, 0.78, 1)
    private static let black = Color(0.05, 0.05, 0.05, 1)

    // MARK: Drawing

    /// A drawing 96 by 64: teal to column 59, cream from there, a black
    /// line two pixels wide down the teal at 30 and another down the cream
    /// at 80, and a black area in the bottom left corner.
    private func drawing() throws -> CompositorHarness {
        var h = CompositorHarness(size: CGSize(width: 96, height: 64))
        try h.addPicture(track: 1) { x, y in
            let column = Int(x * 96), row = Int(y * 64)
            if column < 16, row >= 40 { return Self.black }
            if [30, 31, 80, 81].contains(column) { return Self.black }
            return column < 60 ? Self.teal : Self.cream
        }
        return h
    }

    /// A key keeping the teal, its color inverted, and a Restore Lines
    /// reading the picture before the key.
    private func stack(_ settings: [String: [Double]] = [:], choices: [String: String] = [:]) throws -> [Effect] {
        let chromaKey = try #require(EffectKind(rawValue: "chromaKey"))
        let invert = try #require(EffectKind(rawValue: "invert"))
        let key = look(
            chromaKey, ["keyColor": [0.32, 0.6, 0.64, 1], "keyTolerance": [23], "keySoftness": [0], "spillSuppression": [0]],
            choices: ["keyInvert": "on"]
        )
        var restore = look(.restoreLines, settings, choices: choices)
        restore.against = key.id
        return [key, look(invert), restore]
    }

    private func drawn(_ h: CompositorHarness, _ effects: [Effect]) throws -> [Color] {
        try h.draw([CompositorHarness.clip(track: 1, effects: effects, frame: h.size)])
    }

    private func darkness(_ color: Color) -> Float { 1 - max(color.x, color.y, color.z) }

    /// How many pixels of the line down the teal are dark, across row 20.
    private func width(_ h: CompositorHarness, _ colors: [Color]) -> Float {
        (20..<42).reduce(0) { $0 + (darkness(h.pixel(colors, x: $1, y: 20)) > 0.75 ? 1 : 0) }
    }

    @Test func aLineTheKeyCutsIsDrawnAgainOverTheEffectsAfterIt() throws {
        let h = try drawing()
        let effects = try stack()
        // Without it the line is cut; the frame under it is black, so it
        // is looked for over a white layer.
        var white = h
        try white.addSolid(track: 2, Color(1, 1, 1, 1))
        func over(_ effects: [Effect]) throws -> [Color] {
            try white.draw([
                CompositorHarness.clip(track: 1, effects: effects, frame: h.size),
                CompositorHarness.clip(track: 2, frame: h.size),
            ])
        }
        let cut = try over(Array(effects.dropLast()))
        #expect(darkness(white.pixel(cut, x: 30, y: 20)) < 0.1)
        let restored = try over(effects)
        #expect(darkness(white.pixel(restored, x: 30, y: 20)) > 0.85)
        #expect(darkness(white.pixel(restored, x: 31, y: 20)) > 0.85)
        // What the stack made of the teal is as it was.
        #expect(close(white.pixel(restored, x: 48, y: 20), white.pixel(cut, x: 48, y: 20)))
        // The line down the cream isn't near what the key kept, and the
        // dark corner isn't a line.
        #expect(darkness(white.pixel(restored, x: 80, y: 20)) < 0.1)
        #expect(darkness(white.pixel(restored, x: 6, y: 54)) < 0.1)

        let every = try over(stack(choices: ["affectedOnly": "off"]))
        #expect(darkness(white.pixel(every, x: 80, y: 20)) > 0.85)
        #expect(darkness(white.pixel(every, x: 6, y: 54)) < 0.1)

        let none = try over(stack(["amount": [0]]))
        #expect(close(white.pixel(none, x: 30, y: 20), white.pixel(cut, x: 30, y: 20)))
    }

    @Test func thickenWidensALine() throws {
        var h = try drawing()
        try h.addSolid(track: 2, Color(1, 1, 1, 1))
        func lineWidth(_ thicken: Double) throws -> Float {
            let colors = try h.draw([
                CompositorHarness.clip(track: 1, effects: stack(["lineThicken": [thicken]], choices: ["lineView": "lines"]), frame: h.size),
                CompositorHarness.clip(track: 2, frame: h.size),
            ])
            return width(h, colors)
        }
        let same = try lineWidth(0), wider = try lineWidth(4)
        #expect((1...4).contains(same), "\(same)")
        #expect((3...5).contains(wider - same), "\(same) to \(wider)")
    }

    @Test func linesOnlyClearsTheRest() throws {
        var h = try drawing()
        try h.addSolid(track: 2, Color(1, 1, 1, 1))
        let colors = try h.draw([
            CompositorHarness.clip(track: 1, effects: stack(choices: ["lineView": "lines"]), frame: h.size),
            CompositorHarness.clip(track: 2, frame: h.size),
        ])
        #expect(close(h.pixel(colors, x: 48, y: 20), Color(1, 1, 1, 1)))
        #expect(darkness(h.pixel(colors, x: 30, y: 20)) > 0.85)
    }

    /// A pixel that color bled into beside a line, which the key misses,
    /// takes what the pixels it kept became; a color of its own doesn't.
    @Test func cleanEdgesTakesInWhatTheKeyMissedBesideALine() throws {
        var h = CompositorHarness(size: CGSize(width: 96, height: 64))
        let bled = Color(0.46, 0.6, 0.62, 1)
        try h.addPicture(track: 1) { x, _ in
            switch Int(x * 96) {
            case 46, 47: Self.black
            case 43..<46: bled
            case ..<43: Self.teal
            default: Self.cream
            }
        }
        try h.addSolid(track: 2, Color(1, 1, 1, 1))
        func over(_ effects: [Effect]) throws -> [Color] {
            try h.draw([
                CompositorHarness.clip(track: 1, effects: effects, frame: h.size),
                CompositorHarness.clip(track: 2, frame: h.size),
            ])
        }
        let white = Color(1, 1, 1, 1)
        let left = try over(stack(["lineThicken": [0]], choices: ["cleanEdges": "off"]))
        #expect(close(h.pixel(left, x: 43, y: 30), white, tolerance: 0.1))
        let cleaned = try over(stack(["lineThicken": [0]]))
        #expect(close(h.pixel(cleaned, x: 44, y: 30), h.pixel(cleaned, x: 30, y: 30)))
        // Furthest from the line, with less of the cream in reach, it is
        // mostly taken in.
        #expect(close(h.pixel(cleaned, x: 43, y: 30), h.pixel(cleaned, x: 30, y: 30), tolerance: 0.25))
        #expect(close(h.pixel(cleaned, x: 51, y: 30), white, tolerance: 0.02))
    }

    @Test func itReadsNoOtherFrame() {
        #expect(Effect(kind: .restoreLines).momentDelays(frame: CMTime(value: 1, timescale: 24)).isEmpty)
    }

    // MARK: In the stack

    private func project(_ effects: [Effect]) throws -> (project: EditingProject, clip: UUID) {
        var project = EditingProject.empty
        let shot = MediaClip(
            name: "A.mov", kind: .video, url: URL(fileURLWithPath: "/dev/null"), duration: CMTime(value: 10, timescale: 1),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        let imported = project.importClip(shot, intoTimeline: project.rootTimelineID)
        let clip = try #require(imported).clipID
        project.editClip(clip, in: project.rootTimelineID) { $0.effects = effects }
        return (project, clip)
    }

    @Test func theButtonPutsOneAtTheEndReadingThePictureBeforeTheKey() throws {
        let key = look(try #require(EffectKind(rawValue: "chromaKey"))), tone = look(try #require(EffectKind(rawValue: "halftone")))
        var (project, clip) = try project([Effect(kind: .color), key, tone])
        let timeline = project.rootTimelineID
        let added = project.restoreLines(cutBy: key.id, onClip: clip, in: timeline)
        let effects = try #require(project.clipAndLayer(clip, in: timeline)).clip.effects
        #expect(effects.map(\.kind) == [.color, key.kind, tone.kind, .restoreLines])
        #expect(effects.last?.id == added && effects.last?.against == key.id)
        // One is enough, and only what cuts the picture has one.
        let again = project.restoreLines(cutBy: key.id, onClip: clip, in: timeline)
        let forTone = project.restoreLines(cutBy: tone.id, onClip: clip, in: timeline)
        #expect(again == nil && forTone == nil)
    }

    @Test func itGoesAboveWhatMovesThePicture() throws {
        let matte = Effect(kind: .matte), move = Effect(kind: .transform)
        var (project, clip) = try project([Effect(kind: .transform), matte, look(.neonEdges), move])
        let timeline = project.rootTimelineID
        project.restoreLines(cutBy: matte.id, onClip: clip, in: timeline)
        let kinds = try #require(project.clipAndLayer(clip, in: timeline)).clip.effects.map(\.kind)
        #expect(kinds == [.transform, .matte, .neonEdges, .restoreLines, .transform])
    }

    @Test func oneFromTheLibraryReadsThePictureBeforeTheFirstCut() throws {
        let mask = Effect(kind: .pathMask), key = look(try #require(EffectKind(rawValue: "lumaKey")))
        var (project, clip) = try project([Effect(kind: .color), mask, key])
        let timeline = project.rootTimelineID
        let end = project.addEffect(.restoreLines, toClip: clip, in: timeline)
        let top = project.addEffect(.restoreLines, toClip: clip, in: timeline, at: 0)
        let found = try #require(project.clipAndLayer(clip, in: timeline)).clip
        #expect(found.effects.first { $0.id == end }?.against == mask.id)
        // Nothing above it cuts: it reads the picture reaching it.
        #expect(found.effects.first { $0.id == top }?.against == nil)
    }

    @Test func whatCutsThePicture() {
        let cuts = EffectKind.all.filter(\.cutsPicture).map(\.rawValue)
        #expect(cuts == [
            "matte", "chromaKey", "lumaKey", "differenceKey", "rectangleMask", "ellipseMask", "fourPointMask", "pathMask",
            "subjectMask", "combinedMask", "gradientMask",
        ])
    }
}
