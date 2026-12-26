import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The Subject Mask effect cutting with mattes kept by file frame
/// (docs/subject-mask.md). The mattes are written straight to the store
/// here; making them is `SubjectMaskMaker`'s.
@Suite struct SubjectMaskEffectTests {
    private let second = CMTime(seconds: 1, preferredTimescale: 600)

    /// A 128×72 matte, the subject where `isSubject` says.
    private func matte(_ isSubject: (Int, Int) -> Bool) -> SubjectMatte {
        var values = [UInt8](repeating: 0, count: 128 * 72)
        for y in 0..<72 {
            for x in 0..<128 where isSubject(x, y) { values[y * 128 + x] = 255 }
        }
        return SubjectMatte(width: 128, height: 72, values: values)
    }

    private func url(of clipID: UUID, in fixture: DrawingFixture) throws -> URL {
        let clip = try #require(fixture.project.clipAndLayer(clipID, in: fixture.timelineID)?.clip)
        guard case .media(let assetID) = clip.source else { throw CocoaError(.fileReadUnknown) }
        return try #require(fixture.project.mediaClip(id: assetID)?.url)
    }

    private func level(_ x: Double, _ y: Double, of composed: ComposedTimeline) async throws -> Int {
        try await grayLevel(of: composed, at: second, x: (x + 0.5) / 128, y: (y + 0.5) / 72)
    }

    /// A white clip with a Subject Mask set by `change`, its matte at
    /// one second (frame 24 at 24 fps) the left half, or none.
    private func masked(
        _ fixture: inout DrawingFixture, luma: UInt8 = 255, writesMatte: Bool = true, _ change: (inout Effect) -> Void = { _ in }
    ) async throws -> URL {
        let clip = try await fixture.addClip(luma: luma)
        var mask = Effect(kind: .subjectMask)
        change(&mask)
        fixture.project.editClip(clip.clipID, in: fixture.timelineID) { $0.effects = [mask] }
        let url = try url(of: clip.clipID, in: fixture)
        if writesMatte { try SubjectMaskStore.shared.write(matte { x, _ in x < 64 }, of: url, frame: 24) }
        return url
    }

    @Test func cutsToTheSubjectOfTheFrameShown() async throws {
        var fixture = try DrawingFixture()
        let url = try await masked(&fixture)
        defer {
            SubjectMaskStore.shared.remove(url)
            fixture.cleanUp()
        }
        let composed = try await fixture.build()
        #expect(try await level(20, 36, of: composed) > 240)
        #expect(try await level(60, 10, of: composed) > 240)
        #expect(try await level(68, 36, of: composed) < 10)
        #expect(try await level(120, 60, of: composed) < 10)
    }

    /// A freeze frame of a masked clip is cut to the subject of the frame it
    /// is, as is one an adjustment clip reaches; its fixes are to that frame
    /// of the video, and its matte is the video's.
    @Test(arguments: [false, true]) func cutsAFreezeFrameToTheSubjectOfItsFrame(byAdjustment: Bool) async throws {
        var fixture = try DrawingFixture()
        let timelineID = fixture.timelineID
        let clip = try await fixture.addClip(luma: 255)
        let url = try url(of: clip.clipID, in: fixture)
        defer {
            SubjectMaskStore.shared.remove(url)
            fixture.cleanUp()
        }
        if !byAdjustment { fixture.project.editClip(clip.clipID, in: timelineID) { $0.effects = [Effect(kind: .subjectMask)] } }
        // Frozen at frame 12 for 2 s: frames 12 to 59 of the timeline.
        let target = try #require(fixture.project.freezeFrameTarget(in: timelineID, at: CMTime(value: 12, timescale: 24), selected: []))
        let video = try #require(fixture.project.mediaClip(id: target.assetID))
        let still = try await FreezeFrameCapture.capture(video, at: target.shownTime, packageURL: nil, unsaved: fixture.directory)
        let made = fixture.project.insertFreezeFrame(still, for: target, in: timelineID)
        let freezeID = try #require(made)
        var maskedID = freezeID
        if byAdjustment {
            let added = fixture.project.addAdjustmentLayer(to: timelineID)
            maskedID = try #require(added).clipID
            fixture.project.editClip(maskedID, in: timelineID) { $0.effects = [Effect(kind: .subjectMask)] }
        }
        try SubjectMaskStore.shared.write(matte { x, _ in x < 64 }, of: url, frame: 12)
        let composed = try await fixture.build()
        #expect(try await level(20, 36, of: composed) > 240)
        #expect(try await level(100, 36, of: composed) < 10)

        let timeline = try #require(fixture.project.timeline(id: timelineID))
        let masked = try #require(fixture.project.clipAndLayer(maskedID, in: timelineID)?.clip)
        let followed = try #require(SubjectFixAiming.followed(by: masked, in: timeline, at: second, project: fixture.project))
        #expect(followed.assetID == video.id && followed.frame == 12)
        #expect(SubjectFixAiming.time(of: 12, in: followed, timeline: timeline, project: fixture.project) == target.time)
        #expect(SubjectFixAiming.time(of: 13, in: followed, timeline: timeline, project: fixture.project) == nil)
        let fix = SubjectFixAiming.target(
            at: CGPoint(x: 32, y: 36), of: masked, in: timelineID, at: second, project: fixture.project, kind: .remove
        )
        #expect(fix?.assetID == video.id && fix?.frame == 12)
        #expect(abs((fix?.x ?? 0) - 0.25) < 0.01)
    }

    /// Mattes are as the file's frames are, a freeze's still upright: of a
    /// video shot on its side, the freeze is cut where the clip is.
    @Test func aFreezeFramesMatteIsTurnedAsItsVideoIs() async throws {
        var fixture = try DrawingFixture()
        let url = fixture.directory.appending(path: "turned.mov")
        try await writeMovie(
            to: url, segments: [(luma: 255, frames: 48)], transform: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 72, ty: 0)
        )
        defer {
            SubjectMaskStore.shared.remove(url)
            fixture.cleanUp()
        }
        let video = MediaClip(
            name: "turned", kind: .video, url: url, duration: CMTime(value: 48, timescale: 24), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        let placed = fixture.project.importClip(video, intoTimeline: fixture.timelineID)
        let clipID = try #require(placed).clipID
        fixture.project.editClip(clipID, in: fixture.timelineID) { $0.effects = [Effect(kind: .subjectMask)] }
        let target = try #require(fixture.project.freezeFrameTarget(in: fixture.timelineID, at: CMTime(value: 12, timescale: 24), selected: []))
        let still = try await FreezeFrameCapture.capture(video, at: target.shownTime, packageURL: nil, unsaved: fixture.directory)
        fixture.project.insertFreezeFrame(still, for: target, in: fixture.timelineID)
        // The first quarter of the file's width: the top quarter, upright.
        for frame in [6, 12] { try SubjectMaskStore.shared.write(matte { x, _ in x < 32 }, of: url, frame: frame) }
        let composed = try await fixture.build()
        for (y, isKept) in [(8.0, true), (30, false), (64, false)] {
            for frame: Int64 in [6, 24] {
                let level = try await grayLevel(of: composed, at: CMTime(value: frame, timescale: 24), x: 0.5, y: y / 72)
                #expect(isKept ? level > 240 : level < 10, "row \(y) of frame \(frame) is \(level)")
            }
        }
    }

    @Test func cutsNothingUntilTheMatteIsMade() async throws {
        var fixture = try DrawingFixture()
        let url = try await masked(&fixture, writesMatte: false)
        defer {
            SubjectMaskStore.shared.remove(url)
            fixture.cleanUp()
        }
        let composed = try await fixture.build()
        #expect(try await level(20, 36, of: composed) > 240)
        #expect(try await level(100, 36, of: composed) > 240)
    }

    @Test func keepsTheBackgroundWhenAskedTo() async throws {
        var fixture = try DrawingFixture()
        let url = try await masked(&fixture) { $0.changeControl(.maskKeep) { $0.choice = MaskKeep.outside.rawValue } }
        defer {
            SubjectMaskStore.shared.remove(url)
            fixture.cleanUp()
        }
        let composed = try await fixture.build()
        #expect(try await level(20, 36, of: composed) < 10)
        #expect(try await level(100, 36, of: composed) > 240)
    }

    @Test func expandGrowsTheSubject() async throws {
        var fixture = try DrawingFixture()
        let url = try await masked(&fixture) { effect in
            effect.changeControl(.maskExpand) { $0.number = AnimatedValue(ComponentValue(values: [8])) }
        }
        defer {
            SubjectMaskStore.shared.remove(url)
            fixture.cleanUp()
        }
        let composed = try await fixture.build()
        #expect(try await level(69, 36, of: composed) > 240)
        #expect(try await level(76, 36, of: composed) < 10)
    }

    /// An adjustment clip cuts what it reaches to the subject of the top
    /// footage there, as a Path Mask on one would.
    @Test func onAnAdjustmentClipFollowsTheFootageBelow() async throws {
        var fixture = try DrawingFixture()
        let clip = try await fixture.addClip(luma: 255)
        let url = try url(of: clip.clipID, in: fixture)
        defer {
            SubjectMaskStore.shared.remove(url)
            fixture.cleanUp()
        }
        let added = fixture.project.addAdjustmentLayer(to: fixture.timelineID)
        let adjustment = try #require(added)
        fixture.project.editClip(adjustment.clipID, in: fixture.timelineID) { $0.effects = [Effect(kind: .subjectMask)] }
        try SubjectMaskStore.shared.write(matte { _, y in y < 36 }, of: url, frame: 24)
        let composed = try await fixture.build()
        #expect(try await level(64, 10, of: composed) > 240)
        #expect(try await level(64, 60, of: composed) < 10)
    }

    /// Over two shots, Follows picks whose subject it cuts to: the top's
    /// by default, the second's when asked.
    @Test func followsTheFootageItIsAskedTo() async throws {
        var fixture = try DrawingFixture()
        let first = try await fixture.addClip(luma: 200)
        let second = try await fixture.addClip(luma: 200)
        let firstURL = try url(of: first.clipID, in: fixture), secondURL = try url(of: second.clipID, in: fixture)
        defer {
            SubjectMaskStore.shared.remove(firstURL)
            SubjectMaskStore.shared.remove(secondURL)
            fixture.cleanUp()
        }
        #expect(first.layerID != second.layerID)
        let layers = try #require(fixture.project.timeline(id: fixture.timelineID)?.layers.map(\.id))
        let firstIsTop = (layers.firstIndex(of: first.layerID) ?? 0) < (layers.firstIndex(of: second.layerID) ?? 0)
        let (topURL, lowerURL) = firstIsTop ? (firstURL, secondURL) : (secondURL, firstURL)
        // The top's subject is the upper half, the lower's the left half.
        try SubjectMaskStore.shared.write(matte { _, y in y < 36 }, of: topURL, frame: 24)
        try SubjectMaskStore.shared.write(matte { x, _ in x < 64 }, of: lowerURL, frame: 24)
        let added = fixture.project.addAdjustmentLayer(to: fixture.timelineID)
        let adjustment = try #require(added)
        for follows in [SubjectFollows.top, .second, .bottom] {
            var mask = Effect(kind: .subjectMask)
            mask.changeControl(.subjectFollows) { $0.choice = follows.rawValue }
            fixture.project.editClip(adjustment.clipID, in: fixture.timelineID) { $0.effects = [mask] }
            let composed = try await fixture.build()
            let upperRight = try await level(100, 10, of: composed), lowerLeft = try await level(20, 60, of: composed)
            if follows == .top {
                #expect(upperRight > 150 && lowerLeft < 10, "\(follows)")
            } else {
                #expect(upperRight < 10 && lowerLeft > 150, "\(follows)")
            }
        }
    }

    /// View shows the matte itself: white kept, black cut, whatever the
    /// footage; or the footage uncut, tinted where it would be cut.
    @Test func viewShowsTheMatte() async throws {
        var fixture = try DrawingFixture()
        let url = try await masked(&fixture, luma: 128) { $0.changeControl(.subjectView) { $0.choice = SubjectMaskView.matte.rawValue } }
        defer {
            SubjectMaskStore.shared.remove(url)
            fixture.cleanUp()
        }
        var composed = try await fixture.build()
        #expect(try await level(20, 36, of: composed) > 240)
        #expect(try await level(100, 36, of: composed) < 10)

        let clipID = try #require(fixture.project.timeline(id: fixture.timelineID)?.layers.first?.clips.first?.id)
        func view(_ view: SubjectMaskView) {
            fixture.project.editClip(clipID, in: fixture.timelineID) { clip in
                clip.effects[0].changeControl(.subjectView) { $0.choice = view.rawValue }
            }
        }
        // The footage's own gray, as the cut shows it.
        view(.result)
        composed = try await fixture.build()
        let footage = try await level(20, 36, of: composed)
        view(.overlay)
        composed = try await fixture.build()
        let kept = try await level(20, 36, of: composed), tinted = try await level(100, 36, of: composed)
        #expect(abs(kept - footage) < 4, "kept \(kept), footage \(footage)")
        #expect(tinted > 10 && abs(tinted - kept) > 12, "tinted \(tinted)")
    }

    /// What its Path encloses is the subject too, beside the matte's half.
    @Test func itsPathAddsToTheSubject() async throws {
        var fixture = try DrawingFixture()
        let box = FreePath(vertices: [
            .init(CGPoint(x: 16, y: -16)), .init(CGPoint(x: 46, y: -16)), .init(CGPoint(x: 46, y: 14)), .init(CGPoint(x: 16, y: 14)),
        ], closed: true)
        let url = try await masked(&fixture) { $0.changeControl(.path) { $0.setPath(box, at: .zero) } }
        defer {
            SubjectMaskStore.shared.remove(url)
            fixture.cleanUp()
        }
        let composed = try await fixture.build()
        #expect(try await level(20, 36, of: composed) > 240)
        // Inside the path, right of the matte: x 80...110, y 20...50.
        #expect(try await level(95, 36, of: composed) > 240)
        #expect(try await level(120, 36, of: composed) < 10)
        #expect(try await level(95, 60, of: composed) < 10)
    }

    /// A Matroska file is read through its reference movie, but its
    /// mattes are kept by the file's own path, as the maker keeps them.
    @Test func cutsMatroskaFootageByItsOwnFile() async throws {
        var fixture = try DrawingFixture()
        let mkv = fixture.directory.appending(path: "footage.mkv")
        let source = try await MatroskaFixture.write(to: mkv, options: .init())
        try? FileManager.default.removeItem(at: source.movie)
        let media = try await MediaImporter.importClip(at: mkv, packageURL: nil)
        let imported = fixture.project.importClip(media, intoTimeline: fixture.timelineID)
        let placed = try #require(imported)
        fixture.project.editClip(placed.clipID, in: fixture.timelineID) { $0.effects = [Effect(kind: .subjectMask)] }
        let url = try url(of: placed.clipID, in: fixture)
        #expect(MediaFile.readableURL(for: url) != url)
        defer {
            SubjectMaskStore.shared.remove(url)
            if let movie = MatroskaMedia.referenceMovie(for: url) { try? FileManager.default.removeItem(at: movie) }
            fixture.cleanUp()
        }
        // Its white frame, frame 25 at 25 fps, at one second.
        try SubjectMaskStore.shared.write(matte { x, _ in x < 64 }, of: url, frame: MatroskaFixture.flashFrame)
        let composed = try await fixture.build()
        #expect(try await level(20, 36, of: composed) > 240)
        #expect(try await level(100, 36, of: composed) < 10)
    }

    @Test func theRenderKeyChangesOnceTheMatteIsMade() async throws {
        var fixture = try DrawingFixture()
        let url = try await masked(&fixture, writesMatte: false)
        defer {
            SubjectMaskStore.shared.remove(url)
            fixture.cleanUp()
        }
        let before = try await fixture.build().segments.map(\.key)
        try SubjectMaskStore.shared.write(matte { x, _ in x < 64 }, of: url, frame: 24)
        let after = try await fixture.build().segments.map(\.key)
        #expect(before != after)
    }
}

@Suite struct SubjectMaskStoreTests {
    @Test func keepsMattesByFrameAndForgetsThemWhenTheFileChanges() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "amv-subject-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let footage = folder.appending(path: "footage.mov")
        try Data("one".utf8).write(to: footage)
        let store = SubjectMaskStore(root: folder.appending(path: "store"))

        #expect(store.matte(of: footage, frame: 3) == nil)
        let version = store.version
        var values = [UInt8](repeating: 0, count: 8 * 4)
        values[5] = 255
        try store.write(SubjectMatte(width: 8, height: 4, values: values), of: footage, frame: 3)
        #expect(store.version > version)
        #expect(store.frames(of: footage) == [3])
        let read = try #require(store.matte(of: footage, frame: 3))
        #expect(read.width == 8 && read.height == 4)

        // Another file at the same path is another folder.
        try Data("another".utf8).write(to: footage)
        #expect(store.frames(of: footage).isEmpty)
        #expect(store.matte(of: footage, frame: 3) == nil)
    }

    @Test func countsFramesAsTheCompositorDoes() {
        #expect(SubjectMaskStore.frame(at: 1, frameDuration: 1.0 / 24) == 24)
        #expect(SubjectMaskStore.frame(at: 1.0 / 24 * 5 - 1e-9, frameDuration: 1.0 / 24) == 5)
        #expect(SubjectMaskStore.frame(at: 0.0415, frameDuration: 1.0 / 24) == 0)
    }
}
