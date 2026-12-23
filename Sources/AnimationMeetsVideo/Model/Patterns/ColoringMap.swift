/// Which coloring each instance takes: what each move of the layout does to
/// the colorings, as the coloring each becomes. With one coloring, all
/// there is so far, there is nothing to do, and the drawing asks this all
/// the same (docs/pattern-designer.md, "Alternating colors").
struct ColoringMap: Equatable, Sendable {
    var count = 1
    /// For each of `PatternGeometry.moves`.
    var moves: [[Int]] = []
    /// For the two strides.
    var across: [Int] = [0]
    var down: [Int] = [0]

    static let one = ColoringMap()

    /// The home instance has the first.
    func coloring(of instance: PatternInstance) -> Int {
        guard count > 1 else { return 0 }
        var coloring = moves.indices.contains(instance.move) ? moves[instance.move][0] : 0
        func apply(_ swap: [Int], _ times: Int) {
            guard swap.count == count else { return }
            // Swapped over and over, it comes round.
            var round = [coloring], next = swap[coloring]
            while next != coloring, round.count <= count {
                round.append(next)
                next = swap[next]
            }
            coloring = round[((times % round.count) + round.count) % round.count]
        }
        apply(across, instance.across)
        apply(down, instance.down)
        return coloring
    }
}
