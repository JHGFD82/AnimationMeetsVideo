import CoreGraphics

/// When the external display's bar shows: at first, for long enough to be
/// seen, then only while the pointer is at its edge of the screen or over
/// it, so the picture has the screen to itself.
struct ExternalBarReveal: Equatable {
    /// The edge of the screen it stands along.
    enum Edge: String, CaseIterable, Identifiable {
        case bottom, top

        var id: Self { self }
        var name: String { self == .bottom ? "Bottom" : "Top" }
    }

    /// How long it shows at first.
    static let introduction = Duration.seconds(4)
    /// How near its edge the pointer brings it back.
    static let reach: CGFloat = 6
    /// How far past it the pointer goes before it leaves.
    static let slack: CGFloat = 20

    /// The display has only just been turned on.
    var isIntroducing = true
    private(set) var isReached = false

    var isShown: Bool { isIntroducing || isReached }

    /// The pointer is at `y` from the top of a screen `height` tall, or, nil,
    /// off it.
    mutating func pointer(at y: CGFloat?, height: CGFloat, barHeight: CGFloat, edge: Edge) {
        guard let y else {
            isReached = false
            return
        }
        let away = edge == .top ? y : height - y
        isReached = away <= (isShown ? barHeight + Self.slack : Self.reach)
    }
}
