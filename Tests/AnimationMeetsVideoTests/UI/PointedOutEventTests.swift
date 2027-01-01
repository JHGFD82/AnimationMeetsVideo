import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// Show in Assets: the list goes to the clip at once, and its thumbnail
/// wiggles (run with `UI_EVENTS=1`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct PointedOutEventTests {
    private static let size = CGSize(width: 320, height: 420)

    @Observable
    final class Reveal {
        var piece: MediaPiece?
    }

    struct Host: View {
        @Bindable var reveal: Reveal
        let project: EditingProject
        let access: ProjectAccess
        let place: ClipsTabPlace

        var body: some View {
            ClipsTab(
                access: access, activeTimelineID: project.rootTimelineID, selection: .constant(nil), analysis: AssetAnalysis(),
                replacement: MediaReplacementController(), packageURL: nil, revealing: $reveal.piece, onImport: {}, listPlace: place
            )
        }
    }

    /// Pictures of plain colors, enough to scroll through.
    private func project(count: Int) throws -> EditingProject {
        var project = EditingProject.empty
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-pointed-out")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for index in 0..<count {
            let url = folder.appending(path: "\(index).png")
            if !FileManager.default.fileExists(atPath: url.path) {
                let image = NSImage(size: CGSize(width: 160, height: 90), flipped: false) { rect in
                    NSColor(hue: CGFloat(index) / CGFloat(count), saturation: 0.7, brightness: 0.8, alpha: 1).setFill()
                    rect.fill()
                    NSColor.white.setFill()
                    NSBezierPath(ovalIn: rect.insetBy(dx: 60, dy: 25)).fill()
                    return true
                }
                let tiff = try #require(image.tiffRepresentation)
                try #require(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])).write(to: url)
            }
            project.addMedia(MediaClip(
                name: "Picture \(index)", kind: .image, url: url, duration: CMTime(value: 4, timescale: 1), frameRate: 24,
                colorSpace: .rec709, codecName: "PNG"
            ))
        }
        return project
    }

    private func wiggles(in harness: EventHarness) -> [Wiggle.WiggleView] {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        return harness.window.contentView.map(all)?.compactMap { $0 as? Wiggle.WiggleView } ?? []
    }

    private func harness(_ project: EditingProject, _ reveal: Reveal, _ place: ClipsTabPlace, size: ThumbnailSize, access: ProjectAccess = ProjectAccess()
    ) async throws -> EventHarness {
        access.value = project
        let defaults = try #require(UserDefaults(suiteName: "amv-pointed-out-events"))
        defaults.set(ThumbnailInterval.all.rawValue, forKey: Preferences.thumbnailInterval)
        defaults.set(size.rawValue, forKey: Preferences.thumbnailSize)
        let harness = EventHarness(Host(reveal: reveal, project: project, access: access, place: place).defaultAppStorage(defaults), size: Self.size)
        try await harness.settle(300)
        return harness
    }

    @Test(arguments: [ThumbnailSize.small, .large])
    func aClipShownInAssetsIsGoneToAtOnceAndWiggles(size: ThumbnailSize) async throws {
        let project = try project(count: 60), reveal = Reveal(), place = ClipsTabPlace()
        let harness = try await harness(project, reveal, place, size: size)
        let clip = project.clips[40], piece = MediaPiece(assetID: clip.id, start: .zero, end: clip.sourceEnd)
        #expect(wiggles(in: harness).isEmpty)
        let start = place.scroller.offset ?? 0
        var offsets: Set<CGFloat> = []
        reveal.piece = piece
        try await waitUntil("the clip to wiggle") {
            offsets.insert((place.scroller.offset ?? 0).rounded())
            return wiggles(in: harness).contains { $0.isWiggling }
        }
        // In one step, not through the clips between.
        #expect(offsets.count <= 2, "\(offsets)")
        #expect(offsets.contains { $0 > start + Self.size.height })
        let wiggle = try #require(wiggles(in: harness).first)
        #expect(wiggles(in: harness).count == 1)
        let shown = wiggle.convert(wiggle.bounds, to: nil)
        #expect(CGRect(origin: .zero, size: Self.size).contains(shown), "\(shown)")
        // Over the whole window, not clipped to the list.
        #expect(wiggle.lifted?.superlayer === harness.window.contentView?.layer)
        try await waitUntil("it to end") { wiggles(in: harness).isEmpty }

        // In view already, it wiggles where it is.
        let there = place.scroller.offset
        reveal.piece = piece
        try await waitUntil("the clip to wiggle again") { wiggles(in: harness).contains { $0.isWiggling } }
        #expect(place.scroller.offset == there)
        try await waitUntil("it to end again") { wiggles(in: harness).isEmpty }
        #expect(harness.window.contentView?.layer?.sublayers?.contains { $0.zPosition == 1000 } != true)
    }

    /// A freeze frame is shown as soon as it is in the project: the list goes
    /// to it in one step, and it wiggles with its picture.
    @Test(arguments: [ThumbnailSize.small, .large])
    func aNewStillIsGoneToAtOnceAndWiggles(size: ThumbnailSize) async throws {
        var project = try project(count: 61)
        let still = try #require(project.clips.last), reveal = Reveal(), place = ClipsTabPlace(), access = ProjectAccess()
        _ = project.removeMedia([still.id])
        #expect(project.clips.count == 60)
        let harness = try await harness(project, reveal, place, size: size, access: access)
        let start = place.scroller.offset ?? 0
        var offsets: Set<CGFloat> = []
        access.value.addMedia(still)
        DispatchQueue.main.async { reveal.piece = MediaPiece(assetID: still.id, start: .zero, end: still.duration) }
        try await waitUntil("the still to wiggle") {
            offsets.insert((place.scroller.offset ?? 0).rounded())
            return wiggles(in: harness).contains { $0.isWiggling }
        }
        #expect(offsets.count <= 2, "\(offsets)")
        #expect(offsets.contains { $0 > start + Self.size.height })
        let wiggle = try #require(wiggles(in: harness).first)
        try await waitUntil("its picture to be drawn") { colors(of: wiggle.lifted) > 1 }
        #expect(wiggle.isWiggling)
    }

    /// How many colors a few places of a layer's picture have.
    private func colors(of layer: CALayer?) -> Int {
        guard let contents = layer?.contents else { return 0 }
        let rep = NSBitmapImageRep(cgImage: contents as! CGImage)
        var seen: Set<String> = []
        for x in 1..<8 {
            for y in 1..<8 {
                guard let color = rep.colorAt(x: rep.pixelsWide * x / 8, y: rep.pixelsHigh * y / 8) else { continue }
                seen.insert("\(Int(color.redComponent * 8)) \(Int(color.greenComponent * 8)) \(Int(color.blueComponent * 8))")
            }
        }
        return seen.count
    }
}
}

/// How far a thumbnail turns, and what is pointed out for how long.
@MainActor
struct PointedOutTests {
    @Test func aWideStripTurnsLess() {
        #expect(Wiggle.angle(width: 60) == 0.14)
        for width in [200.0, 400, 1200] {
            #expect(sin(Wiggle.angle(width: width)) * width / 2 < 11.1)
        }
    }

    @Test func itTurnsFromSideToSideAndComesToRest() throws {
        let turns = Wiggle.turns(angle: 0.1)
        #expect(turns.count > 15 && turns.first == 0 && abs(turns.last ?? 1) < 1e-9)
        for (turn, next) in zip(turns.dropFirst().dropLast(), turns.dropFirst(2).dropLast()) { #expect(turn * next < 0) }
    }

    /// Four times its size, kept within the window, and smaller only where
    /// that has no room for it.
    @Test func itIsHeldInTheWindow() {
        let window = CGSize(width: 1440, height: 900)
        let inside = CGRect(origin: .zero, size: window)
        for rect in [CGRect(x: 10, y: 860, width: 90, height: 50), CGRect(x: 1300, y: 4, width: 120, height: 60), CGRect(x: 10, y: 400, width: 600, height: 60)] {
            let held = Wiggle.lifted(rect, in: window), size = CGSize(width: rect.width * held.scale, height: rect.height * held.scale)
            #expect(held.scale == (rect.width == 600 ? 1416.0 / 600 : 4))
            #expect(inside.contains(CGRect(x: held.middle.x - size.width / 2, y: held.middle.y - size.height / 2, width: size.width, height: size.height)))
        }
    }

    @Test func onlyTheLastPointedOutIs() throws {
        let pointed = PointedOut()
        pointed.point(at: "a")
        let first = try #require(pointed.pointing(at: "a"))
        #expect(pointed.pointing(at: "b") == nil)
        pointed.point(at: "a")
        // The first ending leaves the second.
        pointed.ended(first)
        let second = try #require(pointed.pointing(at: "a"))
        #expect(second.count == first.count + 1)
        pointed.ended(second)
        #expect(pointed.pointing(at: "a") == nil)
    }
}
