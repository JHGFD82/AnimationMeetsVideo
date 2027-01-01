import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

private func seconds(_ value: Double) -> CMTime {
    CMTime(seconds: value, preferredTimescale: 600)
}

/// The ID of the scene starting where the splitter cut at `value`. IDs spell
/// out the time's scale, and the splitter's cuts have one of their own.
private func splitSceneID(_ value: Double) -> String {
    CMTime(seconds: value, preferredTimescale: 6000).sceneID
}

/// A splitter open (without a panel) on a ten-second video with hand cuts
/// at `cuts`, editing `project` in place as the editor does.
@MainActor
private final class Harness {
    var project = EditingProject.empty
    let footage: MediaClip
    let splitter = SceneSplitter()

    init(cuts: [Double] = [], clip: ((MediaClip) -> TimelineClip)? = nil) {
        var footage = MediaClip(
            name: "Skate", kind: .video, url: URL(fileURLWithPath: "/nonexistent/skate.mov"), duration: seconds(10),
            frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        footage.sceneEdits.manualCuts = cuts.map(seconds)
        self.footage = footage
        project.addMedia(footage)
        if let clip {
            project.timelines[0].layers = [TimelineLayer(customName: nil, kind: .video, clips: [clip(footage)])]
        }
        splitter.onEdit = { [unowned self] change in
            change(&project)
            splitter.update(project: project)
        }
        splitter.update(project: project)
    }

    func open(from start: Double, to end: Double) {
        splitter.openForPreview(SceneSplitter.Focus(assetID: footage.id, start: seconds(start), end: seconds(end)))
    }

    var starts: [Double] { splitter.scenes.map(\.start.seconds) }
}

@MainActor
@Suite struct SceneSplitterTests {
    @Test func picksCountButDroppingWhatIsGoneDoesNot() {
        var selection = BrowserSelection<Int>()
        selection.click(1)
        selection.shiftClick(3, in: [1, 2, 3])
        #expect(selection.revision == 2)
        selection.keep(only: [1, 2])
        #expect(selection.revision == 2)
        selection.clear()
        #expect(selection.revision == 3)
    }

    @Test func splittingAtTheMarkerKeepsTheStretchShownAndUndoBringsItBack() {
        let harness = Harness(cuts: [2, 5])
        defer { harness.splitter.skim.end() }
        harness.open(from: 2, to: 5)
        #expect(harness.starts == [2])
        let before = harness.project

        harness.splitter.click(atSeconds: 1.5)
        harness.splitter.split()

        #expect(harness.starts == [2, 3.5])
        #expect(harness.splitter.number(of: harness.splitter.scenes[1]) == 3)
        harness.splitter.update(project: before)
        #expect(harness.starts == [2])
    }

    @Test func skimmingShowsFramesButOnlyAClickOrAStepMovesTheMarker() throws {
        let harness = Harness(cuts: [2, 5])
        defer { harness.splitter.skim.end() }
        harness.open(from: 0, to: 10)
        let splitter = harness.splitter
        #expect(splitter.markerSeconds == 0)

        splitter.hover(atSeconds: 4)
        #expect(splitter.markerSeconds == 0 && splitter.shownSeconds == 4)
        splitter.hover(atSeconds: nil)
        #expect(splitter.shownSeconds == 0)

        splitter.click(atSeconds: 3)
        #expect(splitter.markerSeconds == 3)
        #expect(splitter.selection.items == [seconds(2).sceneID])
        splitter.step(frames: 1)
        let marker = try #require(splitter.markerSeconds)
        #expect(abs(marker - (3 + 1.0 / 24)) < 1e-3)
        splitter.jumpToCut(.next)
        #expect(splitter.markerSeconds == 5)
    }

    /// The picture and its line go from frame to frame, not between two.
    @Test func skimmingStaysOnFrames() throws {
        let harness = Harness(cuts: [2, 5])
        defer { harness.splitter.skim.end() }
        harness.open(from: 0, to: 10)
        for seconds in [1.01, 3.337, 4.999, 9.999] {
            harness.splitter.hover(atSeconds: seconds)
            let shown = try #require(harness.splitter.skimming), frames = shown * 24
            #expect(abs(frames - frames.rounded()) < 0.01, "\(shown)")
            #expect(abs(shown - seconds) <= 0.5 / 24 + 1e-3)
        }
        harness.splitter.placeMarker(atSeconds: 3.337)
        let marker = try #require(harness.splitter.markerSeconds) * 24
        #expect(abs(marker - marker.rounded()) < 0.01)
    }

    /// The browser points out a scene newly picked, not one lit already.
    @Test func onlyAScenePickedAnewIsPointedOut() {
        let harness = Harness(cuts: [2, 5]), splitter = harness.splitter
        defer { splitter.skim.end() }
        harness.open(from: 0, to: 10)
        splitter.click(atSeconds: 3)
        #expect(splitter.lead?.isNew == true)
        splitter.click(atSeconds: 4)
        #expect(splitter.lead?.isPick == true && splitter.lead?.isNew == false)
        splitter.click(atSeconds: 7, modifiers: .shift)
        #expect(splitter.lead?.isNew == true)
        // One of the two lit already.
        splitter.click(atSeconds: 7)
        #expect(splitter.selection.items.count == 1 && splitter.lead?.isNew == false)
        splitter.click(atSeconds: 1)
        #expect(splitter.lead?.isNew == true)
    }

    /// Space plays from the pointer over the strip, and from the marker with
    /// the pointer elsewhere; the marker ends where play did.
    @Test func playStartsWhereThePointerIs() throws {
        let harness = Harness(cuts: [2, 5])
        let splitter = harness.splitter
        defer { splitter.skim.end() }
        harness.open(from: 0, to: 10)
        splitter.hover(atSeconds: 4)
        splitter.togglePlay()
        #expect(splitter.skim.isPlaying)
        #expect(splitter.markerSeconds == 4 && splitter.skimming == nil)
        splitter.togglePlay()
        #expect(!splitter.skim.isPlaying)
        // Paused with the pointer still there, it goes on from there.
        #expect(splitter.markerSeconds == 4)
        splitter.hover(atSeconds: nil)
        splitter.placeMarker(atSeconds: 7)
        splitter.togglePlay()
        #expect(splitter.markerSeconds == 7)
    }

    @Test func removingTheVideoEndsItsSkim() {
        let harness = Harness(cuts: [2, 5])
        defer { harness.splitter.skim.end() }
        harness.open(from: 0, to: 10)
        harness.splitter.hover(atSeconds: 4)
        #expect(harness.splitter.skim.isActive)

        harness.project.clips.removeAll()
        harness.splitter.update(project: harness.project)

        #expect(!harness.splitter.skim.isActive)
        #expect(harness.splitter.shownSeconds == nil)
    }

    @Test func mergeJoinsOnlyScenesSideBySide() {
        let harness = Harness(cuts: [2, 5, 7])
        defer { harness.splitter.skim.end() }
        harness.open(from: 0, to: 10)
        let splitter = harness.splitter

        splitter.click(atSeconds: 1)
        splitter.click(atSeconds: 6, modifiers: .command)
        #expect(splitter.selection.items.count == 2 && splitter.mergeable == nil)
        splitter.merge()
        #expect(harness.starts == [0, 2, 5, 7])

        splitter.click(atSeconds: 3, modifiers: .shift)
        #expect(splitter.mergeable?.map(\.start.seconds) == [2, 5])
        splitter.merge()
        #expect(harness.starts == [0, 2, 7])
        #expect(splitter.selection.items == [seconds(2).sceneID])
    }

    @Test func picksFromTheBrowserSeedTheSelection() {
        let harness = Harness(cuts: [2, 5])
        defer { harness.splitter.skim.end() }
        harness.splitter.openForPreview(
            SceneSplitter.Focus(assetID: harness.footage.id, start: .zero, end: seconds(5)),
            selecting: [CMTime.zero.sceneID, seconds(2).sceneID]
        )
        #expect(harness.splitter.mergeable?.count == 2)
    }

    /// Both halves of a scene split stay picked, and undoing it, or
    /// merging them, picks the one scene again.
    @Test func whatIsPickedOutlastsEdits() {
        let harness = Harness(cuts: [2, 5]), splitter = harness.splitter
        defer { splitter.skim.end() }
        harness.open(from: 0, to: 10)
        #expect(splitter.selection.items.isEmpty)
        splitter.click(atSeconds: 3.5)
        #expect(splitter.lead?.isPick == true)
        let before = harness.project, both: Set = [seconds(2).sceneID, splitSceneID(3.5)]
        splitter.split()
        #expect(harness.starts == [0, 2, 3.5, 5])
        #expect(splitter.selection.items == both)
        #expect(splitter.lead?.isPick == false)
        #expect(splitter.pickedStretches.map(\.duration.seconds) == [1.5, 1.5])
        splitter.update(project: before)
        #expect(splitter.selection.items == [seconds(2).sceneID])

        splitter.split()
        #expect(splitter.selection.items == both)
        splitter.merge()
        #expect(harness.starts == [0, 2, 5])
        #expect(splitter.selection.items == [seconds(2).sceneID])
    }

    /// A video in one piece is picked in the browser as itself, so there
    /// is no scene given; its halves are picked all the same.
    @Test func aWholeVideoSplitStaysPicked() {
        let harness = Harness(), splitter = harness.splitter
        defer { splitter.skim.end() }
        harness.open(from: 0, to: 10)
        #expect(splitter.selection.items.count == 1 && splitter.lead == nil)
        splitter.placeMarker(atSeconds: 4)
        splitter.split()
        #expect(harness.starts == [0, 4])
        #expect(splitter.selection.items.count == 2 && splitter.lead != nil)
        // What the browser picks next is its own.
        splitter.follow(SceneSplitter.Focus(assetID: harness.footage.id, start: seconds(4), end: seconds(10)), selecting: [splitSceneID(4)])
        #expect(splitter.selection.items == [splitSceneID(4)] && splitter.lead == nil)
    }

    @Test func aMirroredPickIsNotThePersons() {
        var selection = BrowserSelection<Int>()
        selection.setRange(of: 1, from: 0, to: 1, duration: 4)
        let revision = selection.revision
        selection.mirror([2, 3])
        #expect(selection.items == [2, 3] && selection.range == nil && selection.anchor == 2)
        #expect(selection.revision == revision)
    }

    @Test func splittingAnAnimatedClipWaitsToBeAgreedTo() throws {
        let harness = Harness { footage in
            var clip = TimelineClip(source: .media(footage.id), startOffset: .zero, trimStart: seconds(1), trimEnd: seconds(6))
            clip.volume.setAnimated(true, at: seconds(2))
            clip.volume.set(-12, at: seconds(5))
            return clip
        }
        defer { harness.splitter.skim.end() }
        harness.open(from: 0, to: 10)
        let before = harness.project

        harness.splitter.placeMarker(atSeconds: 3)
        harness.splitter.split()
        let pending = try #require(harness.splitter.pendingEdit)
        #expect(pending.clipCount == 1)
        #expect(harness.project == before)

        harness.splitter.cancelPendingEdit()
        #expect(harness.splitter.pendingEdit == nil && harness.project == before)

        harness.splitter.split()
        harness.splitter.confirmPendingEdit()
        #expect(harness.starts == [0, 3])
        #expect(harness.project.timelines.count == 2)
        guard case .timeline = harness.project.timelines[0].layers[0].clips[0].source else {
            Issue.record("The animated clip wasn't embedded")
            return
        }
    }
}

private extension CMTime {
    /// The ID of the scene starting here.
    var sceneID: String { SceneRange(start: self, end: self, origin: .auto).id }
}
