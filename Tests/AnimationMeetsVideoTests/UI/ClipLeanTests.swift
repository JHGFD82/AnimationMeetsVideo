import AppKit
import QuartzCore
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// How a dragged clip leans.
@MainActor
struct ClipLeanTests {
    /// How far ahead the top of a clip is drawn, and how far behind its
    /// foot, at `x`.
    private func edge(_ x: CGFloat, degrees: Double, height: CGFloat) -> (top: CGFloat, foot: CGFloat) {
        let leaning = ClipLean.transform(degrees: degrees, height: height)
        return (CGPoint(x: x, y: 0).applying(leaning).x - x, CGPoint(x: x, y: height).applying(leaning).x - x)
    }

    @Test func itLeansByTheSpeedAndTheWayItGoes() {
        #expect(ClipLean.degrees(velocity: 0) == 0)
        #expect(ClipLean.degrees(velocity: 30) == 0)
        let slow = ClipLean.degrees(velocity: 200), brisk = ClipLean.degrees(velocity: 400), fast = ClipLean.degrees(velocity: 9_000)
        #expect(slow > 0 && slow < brisk && brisk < fast)
        #expect(fast == 14)
        #expect(ClipLean.degrees(velocity: -400) == -brisk)
    }

    /// Far enough to be seen at the speeds clips are dragged at, whatever
    /// their length.
    @Test(arguments: [(200.0, 4.0), (400, 6.5)])
    func anOrdinaryDragShows(_ velocity: Double, _ least: Double) {
        let edge = edge(0, degrees: ClipLean.degrees(velocity: velocity), height: 40)
        #expect(edge.top - edge.foot >= least)
    }

    @Test(arguments: [30.0, 40, 90, 200])
    func itLeansAboutItsMiddleAndNotFarOut(_ height: Double) {
        for x in [0.0, 120] {
            let edge = edge(x, degrees: 14, height: height)
            #expect(edge.top > 0 && abs(edge.top + edge.foot) < 0.001)
            #expect(edge.top <= 7.001)
        }
    }

    @Test func uprightItIsDrawnAsItIs() {
        let size = CGSize(width: 200, height: 40)
        #expect(ClipLean(isLifted: false, degrees: 0).effectValue(size: size) == ProjectionTransform())
        let raised = ProjectionTransform(CGAffineTransform(translationX: 0, y: -3))
        #expect(ClipLean(isLifted: true, degrees: 0).effectValue(size: size) == raised)
    }

    /// The picture under the pointer leans the same way as a clip.
    @Test func aDraggedPictureLeansTheSameWay() throws {
        let red = NSImage(size: CGSize(width: 60, height: 40), flipped: false) { rect in
            NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1).setFill()
            rect.fill()
            return true
        }
        func isRed(_ degrees: Double, x: Double, y: Double) throws -> Bool {
            let picture = ClipLean.picture(red, degrees: degrees)
            #expect(picture.size == CGSize(width: 74, height: 40))
            let image = try #require(picture.cgImage(forProposedRect: nil, context: nil, hints: nil))
            return try image.shown(x: x / 74, y: y / 40).red > 0.5
        }
        // Upright it is from 7 to 67, and leaning 5 points each way.
        for y in [3.0, 37] {
            #expect(try !isRed(0, x: 4, y: y) && isRed(0, x: 9, y: y) && isRed(0, x: 65, y: y) && !isRed(0, x: 70, y: y))
        }
        #expect(try isRed(14, x: 69, y: 3) && !isRed(14, x: 9, y: 3))
        #expect(try !isRed(14, x: 65, y: 37) && isRed(14, x: 5, y: 37))
        #expect(try isRed(-14, x: 5, y: 3) && !isRed(-14, x: 65, y: 3))
    }

    @Test func aDragLeansAndStandsUpAsItRests() {
        let isOn = ClipLean.isOn
        defer { ClipLean.isOn = isOn }
        ClipLean.isOn = { true }
        var seen: [Double] = []
        let lean = DragLean { seen.append($0) }
        var time = 100.0
        // 400 points a second, for a fifth of a second.
        for frame in 0...12 {
            time = 100 + Double(frame) / 60
            lean.moved(toX: CGFloat(frame) * 400 / 60, at: time)
            lean.step(at: time)
        }
        #expect(lean.degrees >= 8)
        #expect(seen == seen.sorted())
        // The pointer stays where it is, with the button down.
        for frame in 1...60 { lean.step(at: time + Double(frame) / 60) }
        #expect(lean.degrees == 0 && seen.last == 0)
        #expect(!lean.step(at: time + 2))

        lean.moved(toX: 0, at: time + 3)
        lean.moved(toX: -20, at: time + 3.02)
        lean.step(at: time + 3.02)
        lean.step(at: time + 3.03)
        #expect(lean.degrees < 0)
        lean.end()
        #expect(lean.degrees == 0 && seen.last == 0)

        ClipLean.isOn = { false }
        lean.moved(toX: 0, at: time + 4)
        lean.moved(toX: 20, at: time + 4.02)
        lean.step(at: time + 4.02)
        #expect(lean.degrees == 0)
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
            ForEach([-14.0, 0, 6, 10, 14], id: \.self) { degrees in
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
