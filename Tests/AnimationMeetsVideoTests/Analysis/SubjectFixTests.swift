import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Fixes by clicking and with the brush (docs/subject-mask.md, "Click to
/// fix" and "The brush"): where they land on the footage, and what the
/// maker does with them.
@MainActor
@Suite struct SubjectFixTests {
    /// A click adds, as the brush does; Option removes; Shift adds the
    /// object, whatever else is held.
    @Test func aClickAddsUnlessOptionIsHeld() {
        #expect(SubjectFixHandles.clickKind(shift: false, option: false) == .add)
        #expect(SubjectFixHandles.clickKind(shift: false, option: true) == .remove)
        #expect(SubjectFixHandles.clickKind(shift: true, option: false) == .object)
        #expect(SubjectFixHandles.clickKind(shift: true, option: true) == .object)
    }

    private func store() -> SubjectMaskStore {
        SubjectMaskStore(root: FileManager.default.temporaryDirectory.appending(path: "amv-subject-fix-\(UUID().uuidString)"))
    }

    private func white(_ width: Int = 128, _ height: Int = 72) -> SubjectMatte {
        SubjectMatte(width: width, height: height, values: .init(repeating: 255, count: width * height))
    }

    private func footage(of clipID: UUID, in fixture: DrawingFixture) throws -> (asset: UUID, url: URL) {
        let clip = try #require(fixture.project.clipAndLayer(clipID, in: fixture.timelineID)?.clip)
        guard case .media(let asset) = clip.source else { throw CocoaError(.fileReadUnknown) }
        return (asset, try #require(fixture.project.mediaClip(id: asset)?.url?.standardizedFileURL))
    }

    @Test func aClickIsAPlaceOnTheFootageAndItsFrame() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let placed = try await fixture.addClip(luma: 128)
        let (asset, url) = try footage(of: placed.clipID, in: fixture)
        let store = store()
        defer { try? FileManager.default.removeItem(at: store.root) }
        try store.write(white(), of: url, frame: 24)
        let second = CMTime(value: 1, timescale: 1)
        func target(_ point: CGPoint, at time: CMTime = second) throws -> SubjectFix? {
            let clip = try #require(fixture.project.clipAndLayer(placed.clipID, in: fixture.timelineID)?.clip)
            return SubjectFixAiming.target(
                at: point, of: clip, in: fixture.timelineID, at: time, project: fixture.project, kind: .remove, store: store
            )
        }

        let plain = try #require(try target(CGPoint(x: 32, y: 54)))
        #expect(plain.assetID == asset && plain.frame == 24)
        #expect(abs(plain.x - 0.25) < 1e-9 && abs(plain.y - 0.75) < 1e-9)
        // A frame whose matte isn't made: no fix.
        #expect(try target(CGPoint(x: 32, y: 54), at: .zero) == nil)

        // Halved about the middle and moved right by 32: the same place on
        // the footage is elsewhere in the frame.
        fixture.setTransform([(.position, [32, 0]), (.scale, [50, 50])], ofClip: placed.clipID)
        let moved = try #require(try target(CGPoint(x: 80, y: 45)))
        #expect(abs(moved.x - 0.25) < 1e-6 && abs(moved.y - 0.75) < 1e-6)
        // Off the footage, nothing.
        #expect(try target(CGPoint(x: 2, y: 2)) == nil)
    }

    /// A stroke of the brush is placed on the footage as a click is, point
    /// by point, its radius in the footage's terms: a clip shown at half
    /// size has twice the radius on its footage.
    @Test func aStrokeIsPlacedOnTheFootage() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let placed = try await fixture.addClip(luma: 128)
        let (asset, url) = try footage(of: placed.clipID, in: fixture)
        let store = store()
        defer { try? FileManager.default.removeItem(at: store.root) }
        try store.write(white(), of: url, frame: 24)
        let second = CMTime(value: 1, timescale: 1)
        func stroke(_ points: [CGPoint], radius: Double) throws -> SubjectFix? {
            let clip = try #require(fixture.project.clipAndLayer(placed.clipID, in: fixture.timelineID)?.clip)
            return SubjectFixAiming.stroke(
                through: points, radius: radius, of: clip, in: fixture.timelineID, at: second, project: fixture.project,
                kind: .brushOut, store: store
            )
        }

        let plain = try #require(try stroke([CGPoint(x: 32, y: 36), CGPoint(x: 64, y: 36)], radius: 9))
        #expect(plain.assetID == asset && plain.frame == 24 && plain.kind == .brushOut)
        let points = try #require(plain.stroke?.points)
        #expect(points.count == 2 && abs(points[0].x - 0.25) < 1e-9 && abs(points[1].x - 0.5) < 1e-9 && abs(points[1].y - 0.5) < 1e-9)
        #expect(abs((plain.stroke?.radius ?? 0) - 9.0 / 72) < 1e-9)
        #expect(plain.x == points[0].x && plain.y == points[0].y)

        fixture.setTransform([(.position, [32, 0]), (.scale, [50, 50])], ofClip: placed.clipID)
        let halved = try #require(try stroke([CGPoint(x: 80, y: 45)], radius: 9))
        #expect(abs((halved.stroke?.points.first?.x ?? 0) - 0.25) < 1e-6 && abs((halved.stroke?.points.first?.y ?? 0) - 0.75) < 1e-6)
        #expect(abs((halved.stroke?.radius ?? 0) - 0.25) < 1e-6)
        // Wholly off the footage, nothing.
        #expect(try stroke([CGPoint(x: 2, y: 2), CGPoint(x: 10, y: 2)], radius: 1) == nil)
        // A click's kind isn't a stroke.
        let clip = try #require(fixture.project.clipAndLayer(placed.clipID, in: fixture.timelineID)?.clip)
        #expect(SubjectFixAiming.stroke(
            through: [CGPoint(x: 80, y: 45)], radius: 9, of: clip, in: fixture.timelineID, at: second, project: fixture.project,
            kind: .remove, store: store
        ) == nil)
    }

    @Test func onAnAdjustmentClipAClickIsOnTheFootageItReaches() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let placed = try await fixture.addClip(luma: 128)
        let (asset, url) = try footage(of: placed.clipID, in: fixture)
        let added = fixture.project.addAdjustmentLayer(to: fixture.timelineID)
        let adjustment = try #require(added)
        let store = store()
        defer { try? FileManager.default.removeItem(at: store.root) }
        try store.write(white(), of: url, frame: 24)
        let clip = try #require(fixture.project.clipAndLayer(adjustment.clipID, in: fixture.timelineID)?.clip)
        let fix = try #require(SubjectFixAiming.target(
            at: CGPoint(x: 96, y: 18), of: clip, in: fixture.timelineID, at: CMTime(value: 1, timescale: 1),
            project: fixture.project, kind: .add, store: store
        ))
        #expect(fix.assetID == asset && fix.frame == 24 && fix.kind == .add)
        #expect(abs(fix.x - 0.75) < 1e-9 && abs(fix.y - 0.25) < 1e-9)
    }

    /// Following the second footage, a click or a brush stroke is on it,
    /// not the top's.
    @Test func aClickIsOnTheFootageFollowed() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let first = try await fixture.addClip(luma: 128)
        let second = try await fixture.addClip(luma: 128)
        let layers = try #require(fixture.project.timeline(id: fixture.timelineID)?.layers.map(\.id))
        let firstIsTop = (layers.firstIndex(of: first.layerID) ?? 0) < (layers.firstIndex(of: second.layerID) ?? 0)
        let lower = firstIsTop ? second : first
        let (lowerAsset, lowerURL) = try footage(of: lower.clipID, in: fixture)
        let (_, upperURL) = try footage(of: (firstIsTop ? first : second).clipID, in: fixture)
        let added = fixture.project.addAdjustmentLayer(to: fixture.timelineID)
        let adjustment = try #require(added)
        let store = store()
        defer { try? FileManager.default.removeItem(at: store.root) }
        try store.write(white(), of: lowerURL, frame: 24)
        try store.write(white(), of: upperURL, frame: 24)
        let clip = try #require(fixture.project.clipAndLayer(adjustment.clipID, in: fixture.timelineID)?.clip)
        let timeline = try #require(fixture.project.timeline(id: fixture.timelineID))
        for follows in [SubjectFollows.second, .bottom] {
            let fix = try #require(SubjectFixAiming.target(
                at: CGPoint(x: 96, y: 18), of: clip, in: fixture.timelineID, at: CMTime(value: 1, timescale: 1),
                project: fixture.project, kind: .remove, follows: follows, store: store
            ))
            #expect(fix.assetID == lowerAsset, "\(follows)")
            // The brush's strokes go there too.
            let stroke = try #require(SubjectFixAiming.stroke(
                through: [CGPoint(x: 96, y: 18)], radius: 4, of: clip, in: fixture.timelineID, at: CMTime(value: 1, timescale: 1),
                project: fixture.project, kind: .brushOut, follows: follows, store: store
            ))
            #expect(stroke.assetID == lowerAsset, "\(follows)")
            let followed = SubjectFixAiming.followed(
                by: clip, in: timeline, at: CMTime(value: 1, timescale: 1), project: fixture.project, follows: follows
            )
            #expect(followed?.assetID == lowerAsset, "\(follows)")
        }
        // There is no third.
        #expect(SubjectFixAiming.followed(
            by: clip, in: timeline, at: CMTime(value: 1, timescale: 1), project: fixture.project, follows: .third
        ) == nil)
    }

    /// A hard frame's button goes to the timeline frame showing it, on a
    /// clip played forward or reversed.
    @Test func aFrameOfTheFileIsFoundOnTheTimeline() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let placed = try await fixture.addClip(luma: 128)
        let timeline = try #require(fixture.project.timeline(id: fixture.timelineID))
        for reversed in [false, true] {
            if reversed { fixture.project.editClip(placed.clipID, in: fixture.timelineID) { $0.time.speed = AnimatedValue(-100) } }
            let clip = try #require(fixture.project.clipAndLayer(placed.clipID, in: fixture.timelineID)?.clip)
            let followed = try #require(SubjectFixAiming.followed(by: clip, in: timeline, at: .zero, project: fixture.project))
            for frame in [0, 7, 24, 47] {
                let time = try #require(SubjectFixAiming.time(of: frame, in: followed, timeline: timeline, project: fixture.project))
                let shown = SubjectFixAiming.followed(by: clip, in: timeline, at: time, project: fixture.project)
                #expect(shown?.frame == frame, "frame \(frame), reversed \(reversed)")
            }
        }
    }

    @Test func framesHoldingOneDrawingAreFixedTogether() {
        let held = [UInt8](repeating: 100, count: 64 * 36)
        var noisy = held
        noisy[5] = 110
        let next = [UInt8](repeating: 140, count: 64 * 36)
        let drawings = SubjectMaskMaker.Drawings([held, noisy, held, next, next])
        #expect(drawings.frames(holding: 1) == [0, 1, 2])
        #expect(drawings.frames(holding: 4) == [3, 4])
    }

    @Test func aFixMakesItsStretchAgain() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let placed = try await fixture.addClip(luma: 128, frames: 12)
        let (asset, _) = try footage(of: placed.clipID, in: fixture)
        var mask = Effect(kind: .subjectMask)
        fixture.project.editClip(placed.clipID, in: fixture.timelineID) { $0.effects = [mask] }
        let before = try #require(SubjectMaskMaker.stretches(in: fixture.project).first)
        #expect(before.fixes.isEmpty)

        // A fix past the stretch's frames isn't its.
        mask.subjectFixes = [
            SubjectFix(assetID: asset, frame: 3, x: 0.5, y: 0.5, kind: .remove),
            SubjectFix(assetID: asset, frame: 400, x: 0.5, y: 0.5, kind: .remove),
        ]
        fixture.project.editClip(placed.clipID, in: fixture.timelineID) { $0.effects = [mask] }
        let after = try #require(SubjectMaskMaker.stretches(in: fixture.project).first)
        #expect(after.fixes.map(\.frame) == [3])
        #expect(after.place == before.place && after.name != before.name)
    }

    /// A flat gray movie is one flat area, and its frames one drawing: a
    /// click removing it at one frame clears the stored matte of each.
    @Test func aClickPatchesTheStoredMattesOfItsDrawingAtOnce() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let placed = try await fixture.addClip(luma: 128, frames: 6)
        let (asset, url) = try footage(of: placed.clipID, in: fixture)
        var mask = Effect(kind: .subjectMask)
        mask.subjectFixes = [SubjectFix(assetID: asset, frame: 2, x: 0.5, y: 0.5, kind: .remove)]
        fixture.project.editClip(placed.clipID, in: fixture.timelineID) { $0.effects = [mask] }
        let stretch = try #require(SubjectMaskMaker.stretches(in: fixture.project).first)
        let store = store()
        defer { try? FileManager.default.removeItem(at: store.root) }
        for frame in 0..<6 { try store.write(white(), of: url, frame: frame) }

        try await SubjectMaskMaker.patch(stretch, from: SubjectMaskMaker.Part.own(stretch), in: store)
        for frame in 0..<6 {
            let matte = try #require(store.values(of: url, frame: frame))
            #expect(matte.values.allSatisfy { $0 == 0 }, "frame \(frame)")
        }
    }

    @Test func aClickIsPatchedBeforeItsStretchIsMadeAgain() async throws {
        var fixture = try DrawingFixture()
        defer { fixture.cleanUp() }
        let placed = try await fixture.addClip(luma: 128, frames: 6)
        let (asset, _) = try footage(of: placed.clipID, in: fixture)
        var mask = Effect(kind: .subjectMask)
        fixture.project.editClip(placed.clipID, in: fixture.timelineID) { $0.effects = [mask] }
        let store = store()
        defer { try? FileManager.default.removeItem(at: store.root) }
        let maker = SubjectMaskMaker(store: store)
        let project = fixture.project
        maker.copies = { copiesOfThemselves(project) }
        let order = Order()
        maker.make = { stretch, _, store, _ in
            order.add(stretch.fixes.isEmpty ? "make" : "make fixed")
            try store.write(SubjectMatte(width: 4, height: 4, values: .init(repeating: 255, count: 16)), of: stretch.url, frame: 2)
        }
        maker.patch = { _, _, _ in order.add("patch") }
        maker.update(project: fixture.project)
        try await waitUntil("made") { maker.version == 1 }

        mask.subjectFixes = [SubjectFix(assetID: asset, frame: 2, x: 0.5, y: 0.5, kind: .remove)]
        fixture.project.editClip(placed.clipID, in: fixture.timelineID) { $0.effects = [mask] }
        maker.update(project: fixture.project)
        try await waitUntil("made again") { maker.version == 3 && maker.isSettled }
        #expect(order.items == ["make", "patch", "make fixed"])
    }
}

private final class Order: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    func add(_ item: String) { lock.withLock { list.append(item) } }
    var items: [String] { lock.withLock { list } }
}
