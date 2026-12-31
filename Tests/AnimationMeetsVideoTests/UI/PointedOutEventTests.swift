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

    private func harness(_ project: EditingProject, _ reveal: Reveal, _ place: ClipsTabPlace, size: ThumbnailSize) async throws -> EventHarness {
        let access = ProjectAccess()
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
        try await waitUntil("it to end") { wiggles(in: harness).isEmpty }

        // In view already, it wiggles where it is.
        let there = place.scroller.offset
        reveal.piece = piece
        try await waitUntil("the clip to wiggle again") { wiggles(in: harness).contains { $0.isWiggling } }
        #expect(place.scroller.offset == there)
        try await waitUntil("it to end again") { wiggles(in: harness).isEmpty }
    }
}
}

/// How far a thumbnail turns, and what is pointed out for how long.
@MainActor
struct PointedOutTests {
    /// The ends of a wide filmstrip move no further than a thumbnail's.
    @Test func aWideStripTurnsLess() {
        #expect(Wiggle.angle(width: 60) == 0.08)
        for width in [120.0, 400, 1200] {
            #expect(sin(Wiggle.angle(width: width)) * width / 2 < 3.6)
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
