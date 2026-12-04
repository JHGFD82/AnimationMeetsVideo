import CoreGraphics
import Testing
@testable import AnimationMeetsVideo

@Suite struct GeneratorsListTests {
    /// The tab counts its own columns, to rule between tiles but not
    /// before a row's first.
    @Test func columnsFitTheWidth() {
        // 12 padding each side; tiles at least 84 wide, 8 apart.
        #expect(GeneratorsList.columnCount(width: 0) == 1)
        #expect(GeneratorsList.columnCount(width: 200) == 2)
        #expect(GeneratorsList.columnCount(width: 300) == 3)
    }
}
