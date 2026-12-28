import Testing
@testable import AnimationMeetsVideo

@MainActor
@Suite struct ViewerCanvasStateTests {
    @Test func theArrowIsTheToolThereIsAndComesBack() {
        let canvas = ViewerCanvasState()
        #expect(canvas.tool == .arrow)
        for tool in ViewerTool.allCases {
            canvas.pick(tool)
            canvas.returnToArrow()
            // The Tape Scrubber's dial is no way of drawing.
            #expect(canvas.tool == (tool == .tape ? .tape : .arrow))
        }
    }
}
