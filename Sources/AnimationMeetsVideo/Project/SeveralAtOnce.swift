import Foundation

/// Runs `body` on each of `items`, at most `width` at once, and returns
/// what they give in the items' order. For waiting on many files: read
/// one by one, each waits for the last, and all at once they take every
/// thread Swift's tasks share.
func severalAtOnce<Item: Sendable, Value: Sendable>(
    _ items: [Item], width: Int = 4, _ body: @escaping @Sendable (Item) async -> Value
) async -> [Value] {
    await withTaskGroup(of: (Int, Value).self) { group in
        var values = [Value?](repeating: nil, count: items.count)
        var next = 0
        func start() {
            guard next < items.count else { return }
            let index = next, item = items[index]
            next += 1
            group.addTask { (index, await body(item)) }
        }
        for _ in 0..<width { start() }
        for await (index, value) in group {
            values[index] = value
            start()
        }
        return values.compactMap { $0 }
    }
}
