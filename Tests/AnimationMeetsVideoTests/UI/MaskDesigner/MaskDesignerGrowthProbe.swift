import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// Whether the Mask Designer slows down with each mask drawn in it: draws
/// them with the pen, one after another, and prints how long the main thread
/// takes for each of a mask's clicks and for dragging one of its points, and
/// the memory held. Run alone, as `MASK_GROWTH=1 UI_EVENTS=1 swift test
/// --filter MaskDesignerGrowthProbe`; `MASKS` is how many (24). What is held
/// at rest is mostly frames drawn ahead of the playhead, up to the limit of
/// `ClipPictureCache`.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MASK_GROWTH"] != nil), .eventsOneAtATime)
struct MaskDesignerGrowthProbe {
    private var megabytes: Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return Int(info.phys_footprint >> 20)
    }

    @Test func drawing() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "amv-grow-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await InkFigure.writeMovie((0..<36).map { InkFigure.image(center: CGPoint(x: 200 + $0 * 7, y: 190)) }, holding: 2, to: url)
        var project = EditingProject.empty
        let main = project.rootTimelineID
        project.timelines[0].frameSize = CGSize(width: 1920, height: 1080)
        let media = MediaClip(
            name: "figure", kind: .video, url: url, duration: CMTime(value: 72, timescale: 24), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        let placed = project.importClip(media, intoTimeline: main)
        let clipID = try #require(placed).clipID
        let maskMade = project.addEffect(.combinedMask, toClip: clipID, in: main)
        let mask = try #require(maskMade)
        let state = ProjectState(project), history = ProjectHistory(project: project)
        history.current = { state.value }
        history.restore = { state.value = $0 }
        let graphs = KeyframeGraphHUDs(), canvas = ViewerCanvasState(), shown = MaskDesignerMenuTests.Shown(timelineID: main), playback = PlaybackModel()
        let harness = EventHarness(
            MaskDesignerMenuTests.SurfaceHost(state: state, history: history, graphs: graphs, shown: shown, canvas: canvas, playback: playback),
            size: CGSize(width: 1500, height: 1000)
        )
        try await harness.settle(600)
        graphs.openMaskDesigner(KeyframeDesignerKey(timelineID: main, clipID: clipID), mask: mask)
        try await harness.settle(2500)
        #expect(graphs.maskDesign != nil)
        func parts() -> [Effect] { state.value.clipAndLayer(clipID, in: main)?.clip.effects.everyMaskPart(of: mask) ?? [] }
        let area = canvas.pictureFrame
        print("picture \(area) parts \(parts().count)")
        for n in 1...(Int(ProcessInfo.processInfo.environment["MASKS"] ?? "") ?? 24) {
            canvas.pick(.pen)
            try await harness.settle(50)
            let x = 300 + Double(n % 8) * 100, y = 100 + Double(n / 8) * 90
            var times: [Double] = []
            for p in [CGPoint(x: x, y: y), CGPoint(x: x + 50, y: y + 5), CGPoint(x: x + 40, y: y + 50), CGPoint(x: x, y: y)] {
                harness.mouse(.mouseMoved, at: p)
                let clock = ContinuousClock(), start = clock.now
                harness.mouse(.leftMouseDown, at: p)
                harness.mouse(.leftMouseUp, at: p)
                // Until the main thread has drawn what came of it.
                for _ in 0..<3 { await withCheckedContinuation { c in RunLoop.main.perform { c.resume() } } }
                times.append((clock.now - start) / .milliseconds(1))
                try await harness.settle(40)
            }
            // A point of it dragged.
            var drag = 0.0
            if n % 3 == 0 || n == 1 {
                let from = CGPoint(x: x + 50, y: y + 5)
                harness.mouse(.leftMouseDown, at: from, flags: .command)
                try await harness.settle(30)
                for i in 1...12 {
                    let clock = ContinuousClock(), start = clock.now
                    harness.mouse(.leftMouseDragged, at: CGPoint(x: from.x + Double(i % 6) * 2, y: from.y - Double(i % 6)), flags: .command)
                    for _ in 0..<2 { await withCheckedContinuation { c in RunLoop.main.perform { c.resume() } } }
                    if i > 4 { drag += (clock.now - start) / .milliseconds(1) / 8 }
                }
                harness.mouse(.leftMouseUp, at: from, flags: .command)
                try await harness.settle(30)
            }
            if n % 3 == 0 || n == 1 {
                print("mask \(n): parts \(parts().count), click \(times.map { String(format: "%.0f", $0) }.joined(separator: "/")) ms, drag \(String(format: "%.1f", drag)) ms, \(megabytes) MB")
            }
        }
        // After a pause, as one looks at the picture, which has the frames
        // round the playhead drawn ahead.
        canvas.pick(.pen)
        var paused: [Double] = []
        for i in 0..<6 {
            try await harness.settle(1300)
            let p = CGPoint(x: 340 + Double(i) * 60, y: 420 + Double(i % 2) * 40)
            harness.mouse(.mouseMoved, at: p)
            let clock = ContinuousClock(), start = clock.now
            harness.mouse(.leftMouseDown, at: p)
            harness.mouse(.leftMouseUp, at: p)
            for _ in 0..<3 { await withCheckedContinuation { c in RunLoop.main.perform { c.resume() } } }
            paused.append((clock.now - start) / .milliseconds(1))
        }
        print("paused clicks \(paused.map { String(format: "%.0f", $0) }.joined(separator: "/")) ms")
        for _ in 0..<5 { try await harness.settle(1500); print("resting \(megabytes) MB") }
        print("rested \(megabytes) MB")
        graphs.closeAll()
        try await harness.settle(3000)
        print("designer closed \(megabytes) MB")
    }
}
}
