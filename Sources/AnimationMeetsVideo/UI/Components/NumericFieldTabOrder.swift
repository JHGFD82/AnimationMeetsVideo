import SwiftUI

/// The order Tab moves through a panel's values in. A `NumericField` shows
/// text until it is clicked, so it isn't somewhere the key view loop stops:
/// Tab in an open field went on to whatever control came next, not to the
/// value beside it. Each field puts its place in the panel here, and Tab
/// (Shift-Tab) in an open one enters what was typed and opens the next
/// (previous) in reading order: along a row, then down, so Position X goes
/// to Position Y and then to the row below.
///
/// A panel holds its own (`numericFieldTabOrder()`), so Tab doesn't jump
/// into a panel beside it. Without one, Tab does what it did.
@MainActor @Observable
final class NumericFieldTabOrder {
    /// Each field's frame, in the global coordinate space.
    @ObservationIgnored private var frames: [UUID: CGRect] = [:]
    /// The field asked to open, which it clears as it does.
    var opening: UUID?

    func place(_ id: UUID, at frame: CGRect) { frames[id] = frame }

    func remove(_ id: UUID) {
        frames[id] = nil
        if opening == id { opening = nil }
    }

    /// Opens the field after `id`, or before it when `backward`. False when
    /// there is none, at either end.
    func move(from id: UUID, backward: Bool) -> Bool {
        let order = Self.readingOrder(frames)
        guard let index = order.firstIndex(of: id) else { return false }
        let next = backward ? index - 1 : index + 1
        guard order.indices.contains(next) else { return false }
        opening = order[next]
        return true
    }

    /// The frames' keys in reading order: rows from the top (frames whose
    /// middles are within half the shorter one's height of the row's first
    /// share it), each from the left.
    nonisolated static func readingOrder<ID>(_ frames: [ID: CGRect]) -> [ID] {
        let byHeight = frames.sorted { $0.value.midY < $1.value.midY }
        var rows: [[(key: ID, value: CGRect)]] = []
        for entry in byHeight {
            if let first = rows.last?.first,
               entry.value.midY - first.value.midY <= min(first.value.height, entry.value.height) / 2 {
                rows[rows.count - 1].append(entry)
            } else {
                rows.append([entry])
            }
        }
        return rows.flatMap { $0.sorted { $0.value.minX < $1.value.minX }.map(\.key) }
    }
}

private struct NumericFieldTabOrderKey: EnvironmentKey {
    static let defaultValue: NumericFieldTabOrder? = nil
}

extension EnvironmentValues {
    var numericFieldTabOrder: NumericFieldTabOrder? {
        get { self[NumericFieldTabOrderKey.self] }
        set { self[NumericFieldTabOrderKey.self] = newValue }
    }
}

/// Gives the views inside their own `NumericFieldTabOrder`.
private struct NumericFieldTabOrderModifier: ViewModifier {
    @State private var order = NumericFieldTabOrder()

    func body(content: Content) -> some View {
        content.environment(\.numericFieldTabOrder, order)
    }
}

extension View {
    /// Tab in one of these views' open values goes on to the next value
    /// among them (see `NumericFieldTabOrder`).
    func numericFieldTabOrder() -> some View {
        modifier(NumericFieldTabOrderModifier())
    }
}
