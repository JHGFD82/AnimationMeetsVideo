import AppKit
import AVFoundation
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The small pictures drawn beside the viewer are read from the ProRes
/// copies too (D14). Here the "copy" is a bright movie and the file a dark
/// one, so that which was read shows.
@MainActor
@Suite struct PicturesFromCopiesTests {
    private struct Rig {
        var fixture: DrawingFixture
        let clipID: UUID
        let copies: ViewerCopyIndex
    }

    private func rig() async throws -> Rig {
        var fixture = try DrawingFixture()
        let placed = try await fixture.addClip(luma: 30, compressed: true)
        let file = try #require(fixture.project.clips.first?.url), copy = fixture.directory.appending(path: "copy.mov")
        try await writeMovie(to: copy, segments: [(luma: 220, frames: 48)])
        let range = CMTimeRange(start: .zero, duration: CMTime(value: 2, timescale: 1))
        return Rig(
            fixture: fixture, clipID: placed.clipID,
            copies: ViewerCopyIndex(copies: [file.standardizedFileURL: [.init(range: range, url: copy, offset: .zero)]])
        )
    }

    private func brightness(_ image: CGImage?) throws -> Double {
        let bitmap = NSBitmapImageRep(cgImage: try #require(image))
        return Double(try #require(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)).brightnessComponent)
    }

    private func brightness(_ image: NSImage?) throws -> Double {
        try brightness(image?.cgImage(forProposedRect: nil, context: nil, hints: nil))
    }

    @Test func whatAMaskIsTracedOn() async throws {
        var rig = try await rig()
        defer { rig.fixture.cleanUp() }
        let made = rig.fixture.project.addEffect(.pathMask, toClip: rig.clipID, in: rig.fixture.timelineID)
        let mask = try #require(made)
        func picture(_ copies: ViewerCopyIndex?) throws -> MaskPicture {
            try #require(MaskPicture(before: mask, ofClip: rig.clipID, in: rig.fixture.timelineID, of: rig.fixture.project, copies: copies))
        }
        let file = try picture(nil), copy = try picture(rig.copies)
        #expect(try #require(await file.image(at: .zero)).pixels[1] < 90)
        #expect(try #require(await copy.image(at: .zero)).pixels[1] > 180)
        // One kept from before the copy was made is read again.
        #expect(!file.matches(copy))
        var others = rig.copies
        others.copies[URL(fileURLWithPath: "/elsewhere.mov")] = [try #require(rig.copies.copies.values.first?.first)]
        #expect(copy.matches(try picture(others)))
    }

    @Test func theEffectsPanelsPictures() async throws {
        var rig = try await rig()
        defer { rig.fixture.cleanUp() }
        let t = rig.fixture.timelineID
        let made = rig.fixture.project.addEffect(.transform, toClip: rig.clipID, in: t)
        let effect = try #require(made)
        func picture(_ project: EditingProject, _ clip: UUID, _ effect: UUID, in timeline: UUID, _ copies: ViewerCopyIndex?) async throws -> Double {
            try brightness(await EffectThumbnails.render(project: project, timelineID: timeline, clipID: clip, at: .zero, copies: copies)[effect])
        }
        #expect(try await picture(rig.fixture.project, rig.clipID, effect, in: t, nil) < 0.4)
        #expect(try await picture(rig.fixture.project, rig.clipID, effect, in: t, rig.copies) > 0.7)
        // Through a nested timeline.
        var project = rig.fixture.project
        let outer = project.addTimeline(name: "Outer", frameSize: CGSize(width: 128, height: 72), frameRate: 24, colorSpace: .rec709)
        let clip = TimelineClip(source: .timeline(t), startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 1, timescale: 1))
        project.updateTimeline(outer) { $0.layers = [TimelineLayer(clips: [clip])] }
        let added = project.addEffect(.transform, toClip: clip.id, in: outer)
        #expect(try await picture(project, clip.id, try #require(added), in: outer, rig.copies) > 0.7)
    }

    /// A preview made before the copy was is made again from it.
    @Test func aTimelinesPreviews() async throws {
        let rig = try await rig()
        defer { rig.fixture.cleanUp() }
        let previews = TimelinePreviews(settleDelay: .milliseconds(1)), id = rig.fixture.timelineID
        previews.projectChanged(rig.fixture.project, copies: nil)
        let file = try #require(previews.preview(of: id, in: rig.fixture.project))
        #expect(try brightness(await file.image(at: .zero, height: 36)) < 0.4)
        previews.projectChanged(rig.fixture.project, copies: rig.copies)
        await previews.settle()
        let copy = try #require(previews.preview(of: id, in: rig.fixture.project))
        #expect(try brightness(await copy.image(at: .zero, height: 36)) > 0.7)
        previews.projectChanged(rig.fixture.project, copies: rig.copies)
        await previews.settle()
        #expect(previews.preview(of: id, in: rig.fixture.project) === copy)
    }

    /// A Luma Key leaves art where the footage is bright.
    @Test func aPatternsArt() async throws {
        var rig = try await rig()
        defer { rig.fixture.cleanUp() }
        let pattern = rig.fixture.project.addPattern(name: "Keyed", like: rig.fixture.project.timelines[0])
        let layers = rig.fixture.project.timelines[0].layers
        rig.fixture.project.updateTimeline(pattern) { $0.layers = layers }
        rig.fixture.project.editClip(rig.clipID, in: pattern) { $0.effects = [PatternEffectTests.look("lumaKey", ["lumaThreshold": [50]])] }
        func hasArt(_ copies: ViewerCopyIndex?) async throws -> Bool {
            let measuring = try #require(try await PatternMeasuring(pattern, in: rig.fixture.project, copies: copies))
            let found = try #require(try await measuring.measure(at: .zero))
            #expect(found.readsFootage)
            return found.art.contains { !$0.path.isEmpty }
        }
        #expect(try await !hasArt(nil))
        #expect(try await hasArt(rig.copies))
    }
}
