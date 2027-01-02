import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// What `SubjectMaskMaker` makes mattes for, and how it makes them.
@MainActor
@Suite struct SubjectMaskMakerTests {
    private func store() -> SubjectMaskStore {
        SubjectMaskStore(root: FileManager.default.temporaryDirectory.appending(path: "amv-subject-store-\(UUID().uuidString)"))
    }

    /// What the card over the viewer goes by.
    @Test func itsProgressIsInTwoHalves() {
        #expect([0, 0.25, 0.49].allSatisfy { SubjectMaskMaker.Phase(at: $0) == .finding })
        #expect([0.5, 0.75, 1].allSatisfy { SubjectMaskMaker.Phase(at: $0) == .cutting })
    }

    @Test func wantsTheFootageOfClipsWithTheEffectOnly() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let plain = try await fixture.addClip(luma: 100, compressed: true)
        let masked = try await fixture.addClip(luma: 200, compressed: true)
        #expect(SubjectMaskMaker.stretches(in: fixture.project).isEmpty)

        fixture.project.editClip(masked.clipID, in: fixture.timelineID) { $0.effects = [Effect(kind: .subjectMask)] }
        let wanted = SubjectMaskMaker.stretches(in: fixture.project)
        #expect(wanted.count == 1)
        #expect(wanted.first?.url == url(of: masked.clipID, in: fixture))
        // The whole file, with no scenes found, at the file's own rate.
        #expect(abs((wanted.first?.range.duration.seconds ?? 0) - 2) < 0.01)
        #expect(abs((wanted.first?.frameSeconds ?? 0) - 1.0 / 24) < 1e-9)

        var off = Effect(kind: .subjectMask)
        off.enabled = false
        fixture.project.editClip(masked.clipID, in: fixture.timelineID) { $0.effects = [off] }
        #expect(SubjectMaskMaker.stretches(in: fixture.project).isEmpty)
        _ = plain
    }

    @Test func onAnAdjustmentClipWantsTheFootageItReaches() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let lower = try await fixture.addClip(luma: 100, compressed: true)
        let upper = try await fixture.addClip(luma: 200, compressed: true)
        let added = fixture.project.addAdjustmentLayer(to: fixture.timelineID)
        let adjustment = try #require(added)
        fixture.project.editClip(adjustment.clipID, in: fixture.timelineID) { $0.effects = [Effect(kind: .subjectMask)] }
        #expect(Set(SubjectMaskMaker.stretches(in: fixture.project).map(\.url))
            == [url(of: lower.clipID, in: fixture), url(of: upper.clipID, in: fixture)])

        // Reaching only the layer just below it.
        fixture.project.setReach(ofClip: adjustment.clipID, in: fixture.timelineID, toLayer: upper.layerID)
        #expect(SubjectMaskMaker.stretches(in: fixture.project).map(\.url) == [url(of: upper.clipID, in: fixture)])
    }

    /// A freeze frame alone wants the frames round its own of the video it
    /// was read from, not the scene; beside a clip that plays it with a
    /// mask, nothing more than the clip does.
    @Test func aFreezeFrameWantsOnlyTheFramesRoundItsOwn() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let placed = try await fixture.addClip(luma: 128, frames: 96, compressed: true)
        fixture.project.editClip(placed.clipID, in: fixture.timelineID) { $0.effects = [Effect(kind: .subjectMask)] }
        let playing = SubjectMaskMaker.stretches(in: fixture.project)
        let target = try #require(fixture.project.freezeFrameTarget(in: fixture.timelineID, at: CMTime(value: 40, timescale: 24), selected: []))
        let still = MediaClip(
            name: "f", kind: .image, url: fixture.directory.appending(path: "f.png"), duration: MediaClip.stillLength,
            frameRate: 0, colorSpace: .rec709, codecName: "PNG"
        )
        let made = fixture.project.placeFreezeFrame(still, for: target, in: fixture.timelineID)
        let freezeID = try #require(made)
        #expect(SubjectMaskMaker.stretches(in: fixture.project) == playing)

        let timeline = try #require(fixture.project.timeline(id: fixture.timelineID))
        for clip in timeline.layers.flatMap(\.clips) where clip.id != freezeID {
            fixture.project.editClip(clip.id, in: fixture.timelineID) { $0.effects = [] }
        }
        func alone() throws -> SubjectMaskMaker.Stretch {
            let stretches = SubjectMaskMaker.stretches(in: fixture.project)
            #expect(stretches.count == 1)
            return try #require(stretches.first)
        }
        #expect(try alone().assetID == target.assetID)
        #expect(try alone().frames == 28..<53)
        // What is copied to read it from is no longer.
        #expect(SubjectMaskMaker.copiesWanted(in: fixture.project, sceneTracks: [:]).map(\.range) == [try alone().range])

        // It keeps within its scene, whose colors those frames share.
        let index = try #require(fixture.project.clips.firstIndex { $0.id == target.assetID })
        fixture.project.clips[index].sceneEdits.manualCuts = [CMTime(value: 36, timescale: 24)]
        #expect(try alone().frames == 36..<53)
    }

    /// Vision finds no subject in a flat gray movie, so each frame's matte
    /// is empty; but each frame has one, numbered as the compositor counts.
    @Test func makesAMatteForEveryFrameOfTheStretch() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let clip = try await fixture.addClip(luma: 128, frames: 12, compressed: true)
        fixture.project.editClip(clip.clipID, in: fixture.timelineID) { $0.effects = [Effect(kind: .subjectMask)] }
        let stretch = try #require(SubjectMaskMaker.stretches(in: fixture.project).first)
        let store = store()
        defer { try? FileManager.default.removeItem(at: store.root) }

        try await SubjectMaskMaker.make(stretch, from: SubjectMaskMaker.Part.own(stretch), into: store) { _ in }
        #expect(store.frames(of: stretch.url) == Set(0..<12))
        let matte = try #require(store.matte(of: stretch.url, frame: 5))
        #expect(matte.width == 128 && matte.height == 72)
        // How each came by its matte, for the hard frames: Vision found
        // nothing in any, so all are unsure.
        let outcomes = store.outcomes(of: stretch.url)
        #expect(Set(outcomes.keys) == Set(0..<12))
        #expect(outcomes.values.allSatisfy { $0 == SubjectMasker.Outcome.unsure.rawValue })
    }

    /// Snap to Ink off makes its footage again without ink, under another
    /// name; one mask without it is enough, so two can't take turns.
    @Test func snapToInkOffIsMadeWithoutInk() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let clip = try await fixture.addClip(luma: 128, frames: 6, compressed: true)
        var off = Effect(kind: .subjectMask)
        off.changeControl(.subjectSnap) { $0.choice = SubjectSnap.off.rawValue }
        fixture.project.editClip(clip.clipID, in: fixture.timelineID) { $0.effects = [Effect(kind: .subjectMask)] }
        let inked = try #require(SubjectMaskMaker.stretches(in: fixture.project).first)
        #expect(inked.usesInk)
        fixture.project.editClip(clip.clipID, in: fixture.timelineID) { $0.effects = [Effect(kind: .subjectMask), off] }
        let stretches = SubjectMaskMaker.stretches(in: fixture.project)
        #expect(stretches.count == 1)
        let inkless = try #require(stretches.first)
        #expect(!inkless.usesInk)
        #expect(inkless.place == inked.place && inkless.name != inked.name)
    }

    /// Without ink, only steps in brightness are lines.
    @Test func linesWithoutInkAreOnlySteps() {
        // A dark line across a flat field.
        var pixels = [UInt8](repeating: 200, count: 64 * 36 * 4)
        for x in 0..<64 {
            for c in 0..<3 { pixels[(18 * 64 + x) * 4 + c] = 20 }
        }
        let picture = SubjectPicture(width: 64, height: 36, pixels: pixels)
        let inked = InkSnap.lines(of: picture), plain = InkSnap.lines(of: picture, usesInk: false)
        #expect(inked.ink.contains { $0 > 0 })
        #expect(plain.ink.allSatisfy { $0 == 0 })
        // The line's edge still bars; the flat field doesn't.
        #expect(plain.barrier[17 * 64 + 30] > 100)
        #expect(plain.barrier[5 * 64 + 30] == 0)
    }

    @Test func makesWhatIsMissingAndThenIsSettled() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let clip = try await fixture.addClip(luma: 128, frames: 6, compressed: true)
        fixture.project.editClip(clip.clipID, in: fixture.timelineID) { $0.effects = [Effect(kind: .subjectMask)] }
        let store = store()
        defer { try? FileManager.default.removeItem(at: store.root) }
        let maker = SubjectMaskMaker(store: store)
        let project = fixture.project
        maker.copies = { copiesOfThemselves(project) }
        let made = MadeCount()
        maker.make = { stretch, _, store, _ in
            made.add()
            try store.write(SubjectMatte(width: 4, height: 4, values: .init(repeating: 255, count: 16)), of: stretch.url, frame: 0)
        }

        maker.update(project: fixture.project)
        #expect(!maker.isSettled)
        // The viewer's chip counts it as left while it is made.
        #expect(maker.stretchesLeft == 1)
        try await waitUntil("the stretch is made") { maker.version == 1 }
        #expect(maker.isSettled)
        #expect(maker.stretchesLeft == 0)
        // Made once: the store says so, to this maker and the next.
        maker.update(project: fixture.project)
        let next = SubjectMaskMaker(store: store)
        next.copies = { copiesOfThemselves(project) }
        next.update(project: fixture.project)
        #expect(next.isSettled)
        #expect(made.value == 1)
    }

    /// What is made is kept in mind, not asked of the disk each time
    /// (F241), yet mattes cleared from the Caches folder are noticed after
    /// the next edit, and those another window's maker made aren't made
    /// again.
    @Test func whatIsMadeIsKeptInMindAndCheckedAfterAnEdit() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let clip = try await fixture.addClip(luma: 128, frames: 6, compressed: true)
        fixture.project.editClip(clip.clipID, in: fixture.timelineID) { $0.effects = [Effect(kind: .subjectMask)] }
        let store = store()
        defer { try? FileManager.default.removeItem(at: store.root) }
        let project = fixture.project
        let made = MadeCount()
        func maker() -> SubjectMaskMaker {
            let maker = SubjectMaskMaker(store: store)
            maker.copies = { copiesOfThemselves(project) }
            maker.make = { stretch, _, store, _ in
                made.add()
                try store.write(SubjectMatte(width: 4, height: 4, values: .init(repeating: 255, count: 16)), of: stretch.url, frame: 0)
            }
            return maker
        }
        let first = maker(), second = maker()
        second.setPlaying(true)
        second.update(project: project)
        #expect(!second.isSettled)
        first.update(project: project)
        try await waitUntil("the stretch is made") { first.version == 1 }

        // The other window's, asked of before it was made.
        second.setPlaying(false)
        #expect(second.isSettled)
        #expect(second.stretchesLeft == 0)
        #expect(made.value == 1)

        first.setPlaying(true)
        let stretch = try #require(SubjectMaskMaker.stretches(in: project).first)
        store.remove(stretch.url)
        first.update(project: project)
        try await waitUntil("the cleared mattes to be noticed") { !first.isSettled }
        #expect(first.stretchesLeft == 1)
        first.setPlaying(false)
        try await waitUntil("the stretch is made again") { first.version == 2 }
        #expect(first.isSettled)
        #expect(made.value == 2)
    }

    @Test func anExportWaitsForTheMattes() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let clip = try await fixture.addClip(luma: 128, frames: 6, compressed: true)
        fixture.project.editClip(clip.clipID, in: fixture.timelineID) { $0.effects = [Effect(kind: .subjectMask)] }
        let store = store()
        defer { try? FileManager.default.removeItem(at: store.root) }
        let maker = SubjectMaskMaker(store: store)
        let project = fixture.project
        maker.copies = { copiesOfThemselves(project) }
        maker.make = { stretch, _, store, _ in
            try store.write(SubjectMatte(width: 4, height: 4, values: .init(repeating: 255, count: 16)), of: stretch.url, frame: 0)
        }
        // Playing holds back the background, not an export.
        maker.setPlaying(true)
        try await maker.makeAll(for: fixture.project)
        #expect(maker.isSettled)
    }

    /// A long scene is made only round the part played, but its margin
    /// stops at the scene's own cuts: the colors learned are the scene's
    /// alone. A clip across a cut has each scene's part made on its own,
    /// and a short scene is made whole.
    @Test func theMarginStaysInsideTheScene() throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }
        var media = MediaClip(
            name: "Long", kind: .video, url: fixture.directory.appending(path: "long.mp4"),
            duration: seconds(600), frameRate: 24, colorSpace: .rec709, codecName: "H.264"
        )
        media.skipsSceneDetection = true
        // Scenes: 0–100, 100–300 (long), 300–330 (short), 330–600.
        for cut in [100.0, 300, 330] { media.sceneEdits.addCut(at: seconds(cut)) }
        let imported = fixture.project.importClip(media, intoTimeline: fixture.timelineID)
        let placed = try #require(imported)
        func stretches(playing start: Double, to end: Double) -> [(Double, Double)] {
            let (from, to) = (seconds(start), seconds(end))
            fixture.project.editClip(placed.clipID, in: fixture.timelineID) { clip in
                clip.trimStart = from
                clip.trimEnd = to
                clip.effects = [Effect(kind: .subjectMask)]
            }
            return SubjectMaskMaker.stretches(in: fixture.project).map { ($0.range.start.seconds, $0.range.end.seconds) }
        }
        func matches(_ found: [(Double, Double)], _ expected: [(Double, Double)]) -> Bool {
            found.count == expected.count && zip(found, expected).allSatisfy { abs($0.0 - $1.0) < 1e-6 && abs($0.1 - $1.1) < 1e-6 }
        }

        // Two seconds after a cut: the margin before it stops at the cut.
        var found = stretches(playing: 102, to: 110)
        #expect(matches(found, [(100, 115)]), "\(found)")
        // Two seconds before one: the margin after it stops there.
        found = stretches(playing: 290, to: 298)
        #expect(matches(found, [(285, 300)]), "\(found)")
        // Across the cut into the short scene: the long one's part up to
        // the cut, and the short one whole.
        found = stretches(playing: 296, to: 305)
        #expect(matches(found, [(291, 300), (300, 330)]), "\(found)")
        // Within the short scene alone: all of it, nothing past its cuts.
        found = stretches(playing: 310, to: 320)
        #expect(matches(found, [(300, 330)]), "\(found)")
    }

    /// Footage that isn't ProRes is read from its ProRes copy, as it is
    /// drawn: its stretch waits for the copy, holding back nothing until
    /// the copy is made.
    @Test func waitsForTheProResCopyAndReadsFromIt() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let clip = try await fixture.addClip(luma: 128, frames: 6, compressed: true)
        fixture.project.editClip(clip.clipID, in: fixture.timelineID) { $0.effects = [Effect(kind: .subjectMask)] }
        let store = store()
        defer { try? FileManager.default.removeItem(at: store.root) }
        let maker = SubjectMaskMaker(store: store)
        let read = ReadFrom()
        maker.make = { stretch, parts, store, _ in
            read.set(parts.map(\.url))
            try store.write(SubjectMatte(width: 4, height: 4, values: .init(repeating: 255, count: 16)), of: stretch.url, frame: 0)
        }
        maker.update(project: fixture.project)
        let stretch = try #require(SubjectMaskMaker.stretches(in: fixture.project).first)
        #expect(!stretch.isProRes)
        #expect(maker.isSettled)
        #expect(maker.waitsForCopy(of: stretch.url))
        #expect(maker.version == 0)

        let copy = fixture.directory.appending(path: "copy.mov")
        var index = ViewerCopyIndex()
        index.copies[stretch.url] = [.init(range: stretch.range, url: copy, offset: .zero)]
        maker.copies = { index }
        #expect(!maker.isSettled)
        maker.copiesChanged()
        try await waitUntil("made from the copy") { maker.version == 1 }
        #expect(read.urls == [copy])
        #expect(maker.isSettled)
        #expect(!maker.waitsForCopy(of: stretch.url))
    }

    /// ProRes footage isn't copied, so it is read as it is.
    @Test func readsProResFootageAsItIs() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let clip = try await fixture.addClip(luma: 128, frames: 6, compressed: true)
        guard case .media(let assetID) = fixture.project.clipAndLayer(clip.clipID, in: fixture.timelineID)?.clip.source,
              let index = fixture.project.clips.firstIndex(id: assetID)
        else { throw CocoaError(.fileReadUnknown) }
        fixture.project.clips[index].codecName = "ProRes 422 HQ"
        fixture.project.editClip(clip.clipID, in: fixture.timelineID) { $0.effects = [Effect(kind: .subjectMask)] }
        let stretch = try #require(SubjectMaskMaker.stretches(in: fixture.project).first)
        #expect(stretch.isProRes)
        let maker = SubjectMaskMaker(store: store())
        #expect(maker.parts(of: stretch) == SubjectMaskMaker.Part.own(stretch))
        #expect(!maker.waitsForCopy(of: stretch.url))
    }

    /// A copy starts at its first frame: its frames are numbered as the
    /// original's, by the time it records.
    @Test func numbersACopysFramesAsTheOriginals() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let clip = try await fixture.addClip(luma: 128, frames: 24, compressed: true)
        fixture.project.editClip(clip.clipID, in: fixture.timelineID) { $0.effects = [Effect(kind: .subjectMask)] }
        var stretch = try #require(SubjectMaskMaker.stretches(in: fixture.project).first)
        // Frames 6 to 17 of the original, the copy's 0 to 11.
        let copy = fixture.directory.appending(path: "copy.mov")
        try await writeMovie(to: copy, segments: [(luma: 128, frames: 12)])
        let offset = CMTime(value: 6, timescale: 24)
        stretch.range = CMTimeRange(start: offset, duration: CMTime(value: 12, timescale: 24))
        let store = store()
        defer { try? FileManager.default.removeItem(at: store.root) }

        try await SubjectMaskMaker.make(
            stretch, from: [.init(range: stretch.range, url: copy, offset: offset)], into: store
        ) { _ in }
        #expect(store.frames(of: stretch.url) == Set(6..<18))
    }

    private func url(of clipID: UUID, in fixture: DrawingFixture) -> URL? {
        guard let clip = fixture.project.clipAndLayer(clipID, in: fixture.timelineID)?.clip,
              case .media(let assetID) = clip.source
        else { return nil }
        return fixture.project.mediaClip(id: assetID)?.url?.standardizedFileURL
    }
}

private final class MadeCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}

private final class ReadFrom: @unchecked Sendable {
    private let lock = NSLock()
    private var read: [URL] = []
    func set(_ urls: [URL]) { lock.withLock { read = urls } }
    var urls: [URL] { lock.withLock { read } }
}

/// Copies that are the files themselves, for tests whose footage isn't
/// ProRes and whose making is stood in for.
func copiesOfThemselves(_ project: EditingProject) -> ViewerCopyIndex {
    var index = ViewerCopyIndex()
    for stretch in SubjectMaskMaker.stretches(in: project) {
        index.copies[stretch.url, default: []].append(.init(range: stretch.range, url: stretch.url, offset: .zero))
    }
    return index
}
