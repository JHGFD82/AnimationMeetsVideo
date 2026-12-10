import Testing
@testable import AnimationMeetsVideo

/// The still background a shot shows (`SubjectPlate`), and what it takes
/// out of a matte.
struct SubjectPlateTests {
    static let width = 120, height = 270
    static let backdrop: [UInt8] = [90, 120, 40], dark: [UInt8] = [30, 25, 35]

    /// A frame: the backdrop, a dark chest of drawers that stays put, and
    /// the subject, as dark, at `subject`'s columns.
    static func picture(subject: Range<Int>, shift: Int = 0, grain: Int = 0) -> SubjectPicture {
        var pixels: [UInt8] = []
        for y in 0..<height {
            for x in 0..<width {
                let chest = (90 + shift..<110 + shift).contains(x) && (40..<80).contains(y)
                let color = subject.contains(x) && (100..<220).contains(y) || chest ? dark : backdrop
                // Grain that changes from frame to frame, within the tolerance.
                let noise = UInt8((x * 7 + y * 13 + grain) % 5)
                pixels += color.map { $0 + noise } + [255]
            }
        }
        return SubjectPicture(width: width, height: height, pixels: pixels)
    }

    static func matte(_ inside: (Int, Int) -> Bool) -> SubjectMatte {
        var values: [UInt8] = []
        for y in 0..<height {
            for x in 0..<width { values.append(inside(x, y) ? 255 : 0) }
        }
        return SubjectMatte(width: width, height: height, values: values)
    }

    static func body(_ columns: Range<Int>) -> SubjectMatte {
        matte { columns.contains($0) && (100..<220).contains($1) }
    }

    /// The subject walks across; Vision finds only her. A matte that took
    /// in the chest, as dark as she is, loses it, and keeps all of her.
    @Test func takesOutTheStillBackground() {
        var plate = SubjectPlate(width: Self.width, height: Self.height)
        for step in 0..<12 {
            let columns = (10 + step * 3)..<(40 + step * 3)
            plate.add(Self.picture(subject: columns, grain: step), found: Self.body(columns))
        }
        plate.finish()
        let columns = 20..<50
        let wrong = Self.matte { columns.contains($0) && (100..<220).contains($1) || (90..<110).contains($0) && (40..<80).contains($1) }
        let steadied = plate.removing(from: wrong, picture: Self.picture(subject: columns, grain: 99))
        #expect(steadied == Self.body(columns))
    }

    /// Under a moving camera the chest is never in one place, so nothing is
    /// steady and nothing is taken out.
    @Test func takesNothingOutUnderAMovingCamera() {
        var plate = SubjectPlate(width: Self.width, height: Self.height)
        for step in 0..<12 {
            let columns = 10..<40
            plate.add(Self.picture(subject: columns, shift: step % 2 == 0 ? 0 : -60, grain: step), found: Self.body(columns))
        }
        plate.finish()
        let columns = 10..<40
        let wrong = Self.matte { columns.contains($0) && (100..<220).contains($1) || (90..<110).contains($0) && (40..<80).contains($1) }
        #expect(plate.removing(from: wrong, picture: Self.picture(subject: columns, grain: 99)) == wrong)
    }

    /// Where the subject always stands, the plate never saw the background,
    /// so even a frame whose subject has the backdrop's colors keeps her.
    @Test func keepsWhatItNeverSaw() {
        var plate = SubjectPlate(width: Self.width, height: Self.height)
        let columns = 10..<40
        for step in 0..<12 { plate.add(Self.picture(subject: columns, grain: step), found: Self.body(columns)) }
        plate.finish()
        let matte = Self.body(columns)
        #expect(plate.removing(from: matte, picture: Self.picture(subject: 0..<0, grain: 99)) == matte)
    }
}
