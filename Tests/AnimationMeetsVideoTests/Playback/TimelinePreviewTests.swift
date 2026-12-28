import AppKit
import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The browser's previews of timelines: made again only when what a
/// timeline draws changes, with frames from its own composition, and
/// skimmed as clips are.
@MainActor
@Suite struct TimelinePreviewTests {
    @Test func aPreviewIsKeptUntilWhatItDrawsChanges() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let size = fixture.project.timelines[0].frameSize
        let inner = fixture.project.addTimeline(name: "Inner", frameSize: size, frameRate: 24, colorSpace: .rec709)
        let other = fixture.project.addTimeline(name: "Other", frameSize: size, frameRate: 24, colorSpace: .rec709)
        let clip = try await fixture.addClip(luma: 60, to: inner)
        _ = try await fixture.addClip(luma: 60, to: other)
        _ = fixture.project.embedTimeline(inner, intoTimeline: fixture.timelineID)
        let ids = [fixture.timelineID, inner, other]

        let previews = TimelinePreviews(settleDelay: .milliseconds(40))
        defer { previews.releaseAll() }
        // Waits for the rebuilds themselves: a fixed sleep lost the race
        // whenever the main actor was busy, as it is with the whole suite
        // running.
        func settle() async { await previews.settle() }
        let first = previews.previews(of: ids, in: fixture.project)
        #expect(first.count == 3)

        // A value edit to Other (which the browser isn't redrawn for) comes
        // from the editor; once it settles, Other is built again and Main
        // and Inner are left as they were.
        let otherClip = try #require(fixture.project.timeline(id: other)?.layers.first?.clips.first?.id)
        fixture.setTransform([(.opacity, [50])], ofClip: otherClip, in: other)
        // The browser's older project doesn't replace anything by itself.
        #expect(previews.previews(of: ids, in: fixture.project)[other] === first[other])
        previews.projectChanged(fixture.project)
        #expect(previews.previews(of: ids, in: fixture.project)[other] === first[other])
        await settle()
        let second = previews.previews(of: ids, in: fixture.project)
        #expect(second[other] !== first[other])
        #expect(second[fixture.timelineID] === first[fixture.timelineID])
        #expect(second[inner] === first[inner])

        // A run of edits inside Inner builds Inner, and Main which draws
        // it, once each.
        let before = previews.revision
        fixture.setTransform([(.opacity, [40])], ofClip: clip.clipID, in: inner)
        previews.projectChanged(fixture.project)
        fixture.setTransform([(.opacity, [30])], ofClip: clip.clipID, in: inner)
        previews.projectChanged(fixture.project)
        await settle()
        #expect(previews.revision == before + 2)
        let third = previews.previews(of: ids, in: fixture.project)
        #expect(third[fixture.timelineID] !== second[fixture.timelineID])
        #expect(third[inner] !== second[inner])
        #expect(third[inner]?.key == TimelinePreview.key(of: inner, in: fixture.project))

        // An edit undone before it settles builds nothing; renaming changes
        // nothing drawn.
        let undone = fixture.project
        fixture.setTransform([(.opacity, [20])], ofClip: clip.clipID, in: inner)
        previews.projectChanged(fixture.project)
        fixture.project = undone
        fixture.project.renameTimeline(inner, to: "Renamed")
        previews.projectChanged(fixture.project)
        await settle()
        #expect(previews.revision == before + 2)
        #expect(previews.previews(of: ids, in: fixture.project)[inner] === third[inner])
    }

    /// The editor's previews, for nested clips, are asked for one at a
    /// time: asking for one keeps the others, and an edit inside one builds
    /// only that one again.
    @Test func nestedClipPreviewsAreMadeOneAtATime() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let size = fixture.project.timelines[0].frameSize
        let inner = fixture.project.addTimeline(name: "Inner", frameSize: size, frameRate: 24, colorSpace: .rec709)
        let other = fixture.project.addTimeline(name: "Other", frameSize: size, frameRate: 24, colorSpace: .rec709)
        let clip = try await fixture.addClip(luma: 60, to: inner)
        _ = try await fixture.addClip(luma: 60, to: other)

        let nested = NestedTimelinePreviews(settleDelay: .milliseconds(40))
        // Nothing to build from before the editor hands it a project.
        #expect(nested.preview(of: inner) == nil)
        nested.projectChanged(fixture.project)
        let first = try #require(nested.preview(of: inner))
        let second = try #require(nested.preview(of: other))
        #expect(nested.preview(of: inner) === first)
        #expect(nested.preview(of: UUID()) == nil)

        fixture.setTransform([(.opacity, [50])], ofClip: clip.clipID, in: inner)
        nested.projectChanged(fixture.project)
        await nested.settle()
        #expect(nested.preview(of: inner) !== first)
        #expect(nested.preview(of: other) === second)
    }

    @Test func framesComeFromTheTimeline() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let url = fixture.directory.appending(path: "two.mov")
        try await writeMovie(to: url, segments: [(luma: 40, frames: 24), (luma: 220, frames: 24)])
        let media = MediaClip(
            name: "two", kind: .video, url: url, duration: CMTime(value: 48, timescale: 24),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        _ = fixture.project.importClip(media, intoTimeline: fixture.timelineID)
        let preview = TimelinePreview(timelineID: fixture.timelineID, project: fixture.project)

        func luma(at seconds: Double) async throws -> Double {
            let image = try #require(await preview.image(at: CMTime(seconds: seconds, preferredTimescale: 600), height: 36))
            let bitmap = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil).map(NSBitmapImageRep.init))
            let color = try #require(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2))
            return Double(color.brightnessComponent) * 255
        }
        let dark = try await luma(at: 0.5)
        let bright = try await luma(at: 1.5)
        #expect(bright > dark + 100)
        #expect(preview.cachedImage(at: CMTime(seconds: 0.5, preferredTimescale: 600), height: 36) != nil)
    }

    /// The compositor draws a picture at the size it is handed over at,
    /// whatever the height asked for and the timeline's shape: where the
    /// generator had to shrink it by a pixel, much of it came back as stale
    /// memory.
    @Test func picturesAreWholeAtEveryHeight() async throws {
        for frame in [CGSize(width: 128, height: 72), CGSize(width: 90, height: 160), CGSize(width: 100, height: 100)] {
            var fixture = try DrawingFixture(frame: frame)
            defer { fixture.cleanUp() }
            try await fixture.addClip(luma: 180, frames: 4)
            let preview = TimelinePreview(timelineID: fixture.timelineID, project: fixture.project)
            for height: CGFloat in [11, 17.5, 23, 28.5, 33] {
                let made = await preview.image(at: .zero, height: height)
                let image = try #require(made)
                let bitmap = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil).map(NSBitmapImageRep.init))
                let size = ComposedTimeline.reducedSize(frame, scale: (height * 2).rounded(.up) / frame.height)
                #expect(CGSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh) == size, "\(frame) at \(height)")
                // The movie is the first frame's shape, so it fills it.
                guard frame.width == 128 else { continue }
                for x in [2, bitmap.pixelsWide / 2, bitmap.pixelsWide - 3] {
                    for y in [2, bitmap.pixelsHigh / 2, bitmap.pixelsHigh - 3] {
                        let color = try #require(bitmap.colorAt(x: x, y: y))
                        #expect(abs(Double(color.brightnessComponent) * 255 - 180) < 25, "\(x), \(y) at \(height)")
                    }
                }
            }
        }
    }

    // F39: a timeline skimmed was drawn whole, at full quality, as export
    // draws it.
    @Test func aTimelineIsSkimmedNoLargerThanTheViewerShows() async throws {
        var fixture = try DrawingFixture(frame: CGSize(width: 3840, height: 2160))
        defer { fixture.cleanUp() }
        try await fixture.addClip(luma: 120, frames: 4)
        let timeline = fixture.project.timelines[0]
        let preview = TimelinePreview(timelineID: timeline.id, project: fixture.project)
        let skim = BrowserSkim()
        defer { skim.end() }
        skim.skim(
            BrowserSkim.Target(
                item: "timeline", source: .timeline(preview, name: timeline.name, frameRate: timeline.frameRate),
                start: .zero, duration: timeline.duration
            ),
            at: 0, audible: false
        )
        try await waitUntil("the timeline to be skimmed", every: .milliseconds(10)) { skim.player.currentItem != nil }
        let drawn = try #require(skim.player.currentItem?.videoComposition)
        #expect(drawn.renderSize == CGSize(width: 1920, height: 1080))
        #expect(drawn.instructions.allSatisfy { ($0 as? LayeredInstruction)?.options != nil })
        // The filmstrip's pictures are drawn as they were.
        let whole = try #require(await preview.composed()?.videoComposition)
        #expect(whole.renderSize == CGSize(width: 3840, height: 2160))
        #expect(whole.instructions.allSatisfy { ($0 as? LayeredInstruction)?.options == nil })
    }

    @Test func aTimelineIsSkimmedFromItsPreview() throws {
        var project = EditingProject.empty
        _ = project.importClip(
            MediaClip(name: "Clip", kind: .video, url: nil, duration: CMTime(value: 5, timescale: 1), frameRate: 24, colorSpace: .rec709, codecName: "Stub"),
            intoTimeline: project.rootTimelineID
        )
        let timeline = try #require(project.timeline(id: project.rootTimelineID))
        let preview = TimelinePreview(timelineID: timeline.id, project: project)
        let target = BrowserSkim.Target(
            item: TimelineStripID(timelineID: timeline.id),
            source: .timeline(preview, name: timeline.name, frameRate: timeline.frameRate),
            start: .zero, duration: timeline.duration
        )
        #expect(BrowserSkim.canSkim(target))
        #expect(target.clip == nil && target.hasPictures && target.name == "Main" && target.frameRate == 24)

        let skim = BrowserSkim()
        defer { skim.end() }
        skim.skim(target, at: 9, audible: false)
        #expect(skim.target == target)
        #expect(skim.seconds == 5)
        #expect(skim.sourceTime == CMTime(value: 5, timescale: 1))
        skim.end()
        #expect(skim.target == nil)

        let empty = BrowserSkim.Target(
            item: "empty", source: .timeline(preview, name: "Empty", frameRate: 24), start: .zero, duration: .zero
        )
        #expect(!BrowserSkim.canSkim(empty))
    }
}
