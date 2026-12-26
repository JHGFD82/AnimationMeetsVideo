import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

@Suite struct FrameRateChangeTests {
    private func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }

    @Test func fractionalRatesKeepTheirFrameLength() {
        #expect(Timeline.frameDuration(for: 12.5) == CMTime(value: 1000, timescale: 12_500))
        #expect(Timeline.frameDuration(for: 25) == CMTime(value: 1, timescale: 25))
        #expect(Timeline.frameDuration(for: 29.97) == CMTime(value: 1001, timescale: 30_000))
    }

    // Whole rates of 10 fps and under were within the NTSC test's 0.01 of
    // n·1000/1001, so 8 fps came out 7.992 (code-review-notes.md).
    @Test func wholeRatesAtTenAndUnderStayWhole() {
        for rate in 1...12 {
            #expect(Timeline.frameDuration(for: Double(rate)) == CMTime(value: 1, timescale: Int32(rate)), "\(rate) fps")
        }
        // As AVFoundation reports them, a Float's worth of each NTSC rate.
        #expect(Timeline.frameDuration(for: Double(Float(24_000.0 / 1001))) == CMTime(value: 1001, timescale: 24_000))
        #expect(Timeline.frameDuration(for: Double(Float(60_000.0 / 1001))) == CMTime(value: 1001, timescale: 60_000))
    }

    @Test func changingTheRateMovesClipsLayerKeyframesAndSectionsOntoTheNewFrames() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let media = MediaClip(
            name: "Clip", kind: .video, url: nil, duration: seconds(10),
            frameRate: 24, colorSpace: .rec709, codecName: "Stub"
        )
        // Called first: #require can't wrap a mutating call.
        let imported = project.importClip(media, intoTimeline: t)
        let placed = project.placeAsset(media.id, intoTimeline: t)
        let first = try #require(imported)
        let second = try #require(placed)
        // Two clips meeting at a frame of 24 fps that isn't one of 25 fps.
        project.trimClipEnd(first.clipID, in: t, layer: first.layerID, to: CMTime(value: 25, timescale: 24))
        project.moveClip(second.clipID, in: t, layer: second.layerID, onto: first.layerID, to: CMTime(value: 25, timescale: 24))
        let tIndex = try #require(project.timelines.firstIndex { $0.id == t })
        let lIndex = try #require(project.timelines[tIndex].layers.firstIndex { $0.id == first.layerID })
        project.timelines[tIndex].layers[lIndex].volume.setAnimated(true, at: CMTime(value: 1, timescale: 24))
        project.addSection(in: t, from: CMTime(value: 1, timescale: 24), to: CMTime(value: 25, timescale: 24))

        let timeline = try #require(project.timeline(id: t))
        project.updateTimelineSettings(t, name: timeline.name, frameSize: timeline.frameSize, frameRate: 25, colorSpace: timeline.colorSpace)

        let updated = try #require(project.timeline(id: t))
        let frame = updated.frameDuration
        func onFrame(_ time: CMTime) -> Bool { updated.frameAligned(time, .nearest) == time }
        let clips = try #require(updated.layer(id: first.layerID)).clips
        #expect(clips.count == 2)
        #expect(clips.allSatisfy { onFrame($0.startOffset) && onFrame($0.endOffset) })
        #expect(clips[0].endOffset == clips[1].startOffset)
        #expect(try #require(updated.layer(id: first.layerID)).volume.keyframes.allSatisfy { onFrame($0.time) })
        #expect(updated.sections.allSatisfy { onFrame($0.start) && onFrame($0.end) && $0.duration >= frame })
    }

    // Seven frames of 24 fps are 6.993 of 23.976. Rounded back up to seven,
    // a backwards clip reached a hair before its in-point, so it was cut to
    // six instead and left a blank frame before the clip it had met.
    @Test func aBackwardsClipStillMeetsTheNextAtTheNewRate() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        func frames(_ count: Int64) -> CMTime { CMTime(value: count, timescale: 24) }
        project.updateTimelineSettings(
            t, name: "Main", frameSize: CGSize(width: 1920, height: 1080), frameRate: 24, colorSpace: .rec709
        )
        let media = video(rate: 24_000.0 / 1001)
        let imported = project.importClip(media, intoTimeline: t)
        let layerID = try #require(imported).layerID
        // There and back, twice: 14 frames in 6, then back over them in 7.
        var clips: [TimelineClip] = []
        for start: Int64 in [0, 13] {
            var there = TimelineClip(source: .media(media.id), startOffset: frames(start), trimStart: frames(48), trimEnd: frames(62))
            there.time.speed = AnimatedValue(700.0 / 3)
            var back = there
            back.id = UUID()
            back.startOffset = frames(start + 6)
            back.time.speed = AnimatedValue(-200)
            clips += [there, back]
        }
        let tIndex = try #require(project.timelines.firstIndex { $0.id == t })
        let lIndex = try #require(project.timelines[tIndex].layers.firstIndex { $0.id == layerID })
        project.timelines[tIndex].layers[lIndex].clips = clips

        project.matchFrameRate(t, to: media)

        let updated = try #require(project.timeline(id: t))
        let frame = updated.frameDuration
        let after = try #require(updated.layer(id: layerID)).clips
        #expect(after.map(\.startOffset) == [0, 6, 13, 19].map { CMTimeMultiply(frame, multiplier: $0) })
        #expect(after.map(\.endOffset) == [6, 13, 19, 26].map { CMTimeMultiply(frame, multiplier: $0) })
        // And no frame it shows is from outside what it was cut to.
        for (old, new) in zip(clips, after) where new.isReversed {
            #expect(new.trimStart == old.trimStart)
            for index: Int32 in 0..<7 {
                let time = CMTimeAdd(new.startOffset, CMTimeMultiply(frame, multiplier: index))
                let shown = new.shownSourceTime(atTimelineTime: time, frame: frame)
                #expect(shown >= old.trimStart && shown < old.trimEnd)
            }
        }
    }

    @Test func conformingTakesTheClipsSizeRateAndColourSpace() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let media = MediaClip(
            name: "HDR", kind: .video, url: nil, duration: seconds(10),
            frameRate: 59.94, colorSpace: .rec2020PQ, codecName: "Stub"
        )
        let name = try #require(project.timeline(id: t)).name
        project.conformTimeline(t, to: media, frameSize: CGSize(width: 3840, height: 2160))
        let timeline = try #require(project.timeline(id: t))
        #expect(timeline.frameSize == CGSize(width: 3840, height: 2160))
        #expect(timeline.frameRate == 59.94)
        #expect(timeline.colorSpace == .rec2020PQ)
        #expect(timeline.name == name)
    }

    @Test func conformingToAStillKeepsTheRateAndAnUnknownSize() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let before = try #require(project.timeline(id: t))
        let still = MediaClip(
            name: "Still", kind: .image, url: nil, duration: MediaClip.stillLength,
            frameRate: 0, colorSpace: .rec709, codecName: "PNG"
        )
        project.conformTimeline(t, to: still, frameSize: nil)
        let timeline = try #require(project.timeline(id: t))
        #expect(timeline.frameRate == before.frameRate)
        #expect(timeline.frameSize == before.frameSize)

        let song = MediaClip(name: "Song", kind: .audio, url: nil, duration: seconds(5), frameRate: 0, colorSpace: .rec2020PQ, codecName: "AAC")
        project.conformTimeline(t, to: song, frameSize: nil)
        #expect(try #require(project.timeline(id: t)).colorSpace == .rec709)
    }

    private func video(rate: Double, kind: MediaKind = .video) -> MediaClip {
        MediaClip(
            name: "Clip", kind: kind, url: nil, duration: seconds(10),
            frameRate: rate, colorSpace: .rec2020PQ, codecName: "Stub"
        )
    }

    @Test func matchingTheFrameRateChangesOnlyThatOfTheTimelineChosen() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let other = project.addTimeline(name: "Other", frameSize: CGSize(width: 640, height: 480), frameRate: 30, colorSpace: .rec709)
        let before = try #require(project.timeline(id: other))
        let mainBefore = try #require(project.timeline(id: main))

        project.matchFrameRate(other, to: video(rate: 25))

        let after = try #require(project.timeline(id: other))
        #expect(after.frameRate == 25)
        #expect(after.frameSize == before.frameSize)
        #expect(after.colorSpace == before.colorSpace)
        #expect(after.name == "Other")
        #expect(project.timeline(id: main) == mainBefore)
    }

    @Test func aTimelineAtTheRateOrAFileWithoutOneHasNothingToMatch() {
        var project = EditingProject.empty
        let t = project.addTimeline(name: "Film", frameSize: CGSize(width: 640, height: 480), frameRate: 23.976, colorSpace: .rec709)
        // As AVFoundation reports it, with more decimals.
        #expect(!project.canMatchFrameRate(t, to: video(rate: Double(Float(24_000.0 / 1001)))))
        #expect(project.canMatchFrameRate(t, to: video(rate: 24)))
        #expect(!project.canMatchFrameRate(t, to: video(rate: 0)))
        #expect(!project.canMatchFrameRate(t, to: video(rate: 0, kind: .image)))
        #expect(!project.canMatchFrameRate(UUID(), to: video(rate: 24)))
    }

    @MainActor @Test func theMenuListsTheOpenTimelineFirstWithEachOnesRate() {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        project.renameTimeline(main, to: "Main")
        project.matchFrameRate(main, to: video(rate: 30))
        let size = CGSize(width: 640, height: 480)
        project.addTimeline(name: "Film", frameSize: size, frameRate: 23.976, colorSpace: .rec709)
        let open = project.addTimeline(name: "Cut", frameSize: size, frameRate: 25, colorSpace: .rec709)

        let items = FrameRateMenu.items(for: video(rate: 25), in: project, activeTimelineID: open)
        #expect(items.map(\.title) == ["Cut (open, 25 fps)", "Main (30 fps)", "Film (23.98 fps)"])
        #expect(items.map(\.canChange) == [false, true, true])
    }
}
