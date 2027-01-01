import AppKit
import QuartzCore
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// How a dragged clip leans.
@MainActor
struct ClipLeanTests {
    /// Where a point of a clip `size` large is drawn.
    private func drawn(_ point: CGPoint, degrees: Double, size: CGSize) -> CGPoint {
        let all = ClipLean.transform(degrees: degrees, size: size)
        let depth = point.x * all.m14 + point.y * all.m24 + all.m44
        return CGPoint(
            x: (point.x * all.m11 + point.y * all.m21 + all.m41) / depth, y: (point.x * all.m12 + point.y * all.m22 + all.m42) / depth
        )
    }

    /// How tall the clip is drawn at its left edge and its right.
    private func heights(degrees: Double, size: CGSize) -> (left: CGFloat, right: CGFloat) {
        func height(_ x: CGFloat) -> CGFloat {
            drawn(CGPoint(x: x, y: size.height), degrees: degrees, size: size).y - drawn(CGPoint(x: x, y: 0), degrees: degrees, size: size).y
        }
        return (height(0), height(size.width))
    }

    @Test func itLeansByTheSpeedAndTheWayItGoes() {
        #expect(ClipLean.degrees(velocity: 0, width: 100) == 0)
        #expect(ClipLean.degrees(velocity: 60, width: 100) == 0)
        let slow = ClipLean.degrees(velocity: 400, width: 100), fast = ClipLean.degrees(velocity: 1_200, width: 100)
        #expect(slow > 0 && slow < fast)
        #expect(fast == 16)
        #expect(ClipLean.degrees(velocity: 9_000, width: 100) == 16)
        #expect(ClipLean.degrees(velocity: -400, width: 100) == -slow)
    }

    /// No edge is raised past 30 points, but for the rounding.
    @Test(arguments: [2.0, 100, 400, 2_000, 50_000])
    func aLongClipLeansLess(_ width: Double) {
        let degrees = ClipLean.degrees(velocity: 5_000, width: width)
        #expect(degrees >= 0 && degrees <= 16)
        #expect(sin(degrees * .pi / 180) * width / 2 <= max(30, sin(0.5 * .pi / 180) * width / 2) + sin(0.5 * .pi / 180) * width / 2)
    }

    @Test func theEdgeGoingFirstIsRaised() {
        let size = CGSize(width: 200, height: 40)
        let right = heights(degrees: 12, size: size), left = heights(degrees: -12, size: size)
        #expect(right.right > 40 && right.left < 40)
        #expect(left.left > 40 && left.right < 40)
        // Its middle stays where it is.
        let middle = drawn(CGPoint(x: 100, y: 20), degrees: 12, size: size)
        #expect(abs(middle.x - 100) < 0.001 && abs(middle.y - 20) < 0.001)
    }

    /// Drawn well clear of its neighbors' middles however fast it goes.
    @Test(arguments: [20.0, 100, 400, 1_500])
    func itsEdgesStayNearWhereItLands(_ width: Double) {
        let size = CGSize(width: width, height: 40)
        let degrees = ClipLean.degrees(velocity: 5_000, width: width)
        #expect(abs(drawn(CGPoint(x: width, y: 20), degrees: degrees, size: size).x - width) < 24)
        #expect(abs(drawn(CGPoint(x: 0, y: 20), degrees: degrees, size: size).x) < 24)
    }

    @Test func flatItIsDrawnAsItIs() {
        let size = CGSize(width: 200, height: 40)
        #expect(ClipLean(isLifted: false, degrees: 0).effectValue(size: size) == ProjectionTransform())
        let raised = ProjectionTransform(CGAffineTransform(translationX: 0, y: -3))
        #expect(ClipLean(isLifted: true, degrees: 0).effectValue(size: size) == raised)
    }

    @Test func stillnessIsHeardOnceAndNotOnceTakenBack() async throws {
        let book = ClipDragBook()
        var heard: [String] = []
        book.whenStill(after: 0.01) { heard.append("first") }
        book.whenStill(after: 0.02) { heard.append("second") }
        try await waitUntil("the pointer rests") { !heard.isEmpty }
        #expect(heard == ["second"])
        book.whenStill(after: 0.01) { heard.append("third") }
        book.whenStill(after: nil) {}
        var later = false
        ClipDragBook().whenStill(after: 0.05) { later = true }
        try await waitUntil("a while after") { later }
        #expect(heard == ["second"])
    }

    /// Written out with the snapshots, to look at.
    @Test func aLeaningClipToLookAt() throws {
        guard let directory = SnapshotSupport.directory else { return }
        let view = VStack(spacing: 20) {
            ForEach([-16.0, 0, 8, 16], id: \.self) { degrees in
                // Not a real block: this renderer draws no AppKit views,
                // which its flash is.
                HStack {
                    Text("Clip 01")
                    Spacer()
                    Text("\(Int(degrees))\u{00B0}")
                }
                .padding(.horizontal, 8)
                .foregroundStyle(.white)
                .frame(width: 200, height: 40)
                .background(Design.ClipTone.video.color, in: RoundedRectangle(cornerRadius: Design.Radius.chip))
                .modifier(ClipLean(isLifted: false, degrees: degrees))
            }
        }
        .padding(30)
        .background(.black)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: directory.appending(path: "clip-lean.png"))
    }
}
