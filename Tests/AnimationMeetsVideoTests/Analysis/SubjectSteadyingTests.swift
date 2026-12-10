import Testing
@testable import AnimationMeetsVideo

/// Mattes steadied over the frames of drawn footage (`SubjectSteadying`):
/// a pixel whose picture stays the same keeps one side, and one whose
/// picture changes has the engine's own.
struct SubjectSteadyingTests {
    static let width = 120, height = 270

    /// A flat picture, `changed` painted another color.
    static func picture(changed: ((Int, Int) -> Bool)? = nil) -> SubjectPicture {
        var pixels: [UInt8] = []
        for y in 0..<height {
            for x in 0..<width { pixels += changed?(x, y) == true ? [200, 60, 60, 255] : [90, 120, 40, 255] }
        }
        return SubjectPicture(width: width, height: height, pixels: pixels)
    }

    static func matte(_ isSubject: (Int, Int) -> Bool) -> SubjectMatte {
        var values: [UInt8] = []
        for y in 0..<height {
            for x in 0..<width { values.append(isSubject(x, y) ? 255 : 0) }
        }
        return SubjectMatte(width: width, height: height, values: values)
    }

    static func body(_ x: Int, _ y: Int) -> Bool { (20..<60).contains(x) && (100..<200).contains(y) }
    static func prop(_ x: Int, _ y: Int) -> Bool { (70..<90).contains(x) && (100..<200).contains(y) }
    static func mouth(_ x: Int, _ y: Int) -> Bool { (30..<50).contains(x) && (120..<140).contains(y) }

    /// Steadies `frames` of (drawing, matte, picture, outcome) and returns
    /// their mattes in order.
    static func steady(_ frames: [(Int, SubjectMatte, SubjectPicture, SubjectMasker.Outcome)]) -> [SubjectMatte] {
        var steadying = SubjectSteadying()
        var out: [SubjectMatte] = []
        for (index, (drawing, matte, picture, outcome)) in frames.enumerated() {
            let frame = SubjectMasker.Frame(matte: matte, outcome: outcome, agreement: 1)
            if let done = steadying.add(index, drawing: drawing, frame: frame, picture: picture) { out += done.mattes }
        }
        if let done = steadying.finish() { out += done.mattes }
        return out
    }

    /// One drawing held three frames, which the engine cut a little
    /// differently each time, comes out as one matte, the one most of
    /// them agree on.
    @Test func framesOfOneDrawingShareTheMatteMostAgreeOn() {
        let picture = Self.picture()
        let base = Self.matte(Self.body)
        let more = Self.matte { Self.body($0, $1) || Self.prop($0, $1) }
        let less = Self.matte { Self.body($0, $1) && $0 >= 40 }
        let steadied = Self.steady([(0, more, picture, .repaired), (0, base, picture, .agreed), (0, less, picture, .agreed)])
        #expect(steadied.count == 3)
        #expect(steadied.allSatisfy { $0 == base })
    }

    /// Where the picture changes within a drawing, a mouth that moves
    /// while the rest holds, each frame keeps the engine's own matte.
    @Test func aPartThatMovesKeepsEachFramesOwn() {
        let still = Self.picture(), moved = Self.picture(changed: Self.mouth)
        let base = Self.matte(Self.body)
        let open = Self.matte { Self.body($0, $1) && !Self.mouth($0, $1) }
        let steadied = Self.steady([(0, base, still, .agreed), (0, open, moved, .agreed), (0, base, still, .agreed)])
        #expect(steadied[0] == base)
        #expect(steadied[1] == open)
        #expect(steadied[2] == base)
    }

    /// A part of the picture that stays the same into the next drawing
    /// stays on the side it was on, though the engine cut it otherwise
    /// there; one that changes is cut as the engine says.
    @Test func whatStaysTheSameKeepsItsSideIntoTheNextDrawing() {
        let picture = Self.picture()
        let with = Self.matte { Self.body($0, $1) || Self.prop($0, $1) }, without = Self.matte(Self.body)
        var steadied = Self.steady([(0, with, picture, .agreed), (0, with, picture, .agreed), (1, without, picture, .repaired)])
        #expect(steadied[2] == with)

        let propMoved = Self.picture(changed: Self.prop)
        steadied = Self.steady([(0, with, picture, .agreed), (0, with, picture, .agreed), (1, without, propMoved, .repaired)])
        #expect(steadied[2] == without)
    }

    /// A drawing repaired from colors doesn't carry what it got wrong into
    /// one Vision is trusted in; one Vision is trusted in carries into a
    /// repaired one.
    @Test func onlyASureDrawingCarriesIntoTheNext() {
        let picture = Self.picture()
        let with = Self.matte { Self.body($0, $1) || Self.prop($0, $1) }, without = Self.matte(Self.body)
        var steadied = Self.steady([(0, with, picture, .repaired), (1, without, picture, .agreed)])
        #expect(steadied[1] == without)
        steadied = Self.steady([(0, with, picture, .agreed), (1, without, picture, .repaired)])
        #expect(steadied[1] == with)
    }

    /// A drawing the person fixed is as they fixed it, not as the drawing
    /// before had it.
    @Test func aFixedDrawingIsNotCarriedOver() {
        let picture = Self.picture()
        let with = Self.matte { Self.body($0, $1) || Self.prop($0, $1) }, without = Self.matte(Self.body)
        let steadied = Self.steady([(0, with, picture, .agreed), (1, without, picture, .fixed)])
        #expect(steadied[1] == without)
    }

    /// A fleck of either side goes over to the side round it.
    @Test func clearsSpecks() {
        let base = Self.matte(Self.body)
        var flecked = base
        flecked.values[150 * Self.width + 40] = 0
        flecked.values[50 * Self.width + 100] = 255
        SubjectSteadying.clearSpecks(in: &flecked)
        #expect(flecked == base)
    }
}
