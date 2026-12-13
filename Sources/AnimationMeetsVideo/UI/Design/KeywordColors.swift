import SwiftUI

extension Design {
    /// The hues a keyword can be drawn in: the bar color presets' third
    /// row, light enough to read on the browser's dark well, without the
    /// red of the used line, or the blue of the selection.
    static let keywordHues: [BarColor] = [0xE99355, 0xC5A93B, 0x73C076, 0x03C3C3, 0xB897F0, 0xE887B6].map(BarColor.init)

    /// A keyword's color: the same for the same keyword (however it is
    /// spelled) in every window and every launch, so a thread on a
    /// filmstrip and the keyword's chip in the filter bar match.
    static func keywordColor(_ name: String) -> Color {
        // FNV-1a: Swift's own hashes change from one launch to the next.
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in Keywords.key(name).utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100_0000_01B3
        }
        return color(keywordHues[Int(hash % UInt64(keywordHues.count))])
    }
}
