import CoreMedia

/// A layout as the menus name it: Brick and Half Drop are Grid at a row or
/// a column Stagger of a half, and only Grid is saved
/// (docs/pattern-designer.md, "Layouts").
enum PatternArrangement: Hashable, Sendable {
    case brick, halfDrop
    case layout(PatternLayout)

    /// Those the menus offer, Grid's names together.
    static let offered: [PatternArrangement] = [.layout(.grid), .brick, .halfDrop]
        + PatternLayout.allCases.filter { $0 != .grid }.map(PatternArrangement.layout)

    var name: String {
        switch self {
        case .brick: "Brick"
        case .halfDrop: "Half Drop"
        case .layout(let layout): layout.name
        }
    }
}

extension PatternSetup {
    /// What its numbers match now; Grid while its Stagger is keyframed.
    var arrangement: PatternArrangement {
        guard layout == .grid, let stagger = cell.control(.cellStagger), stagger.enabled, !stagger.isAnimated,
              abs(stagger.values(at: .zero)[0]) == 50
        else { return .layout(layout) }
        return (cell.choice(.cellStaggerAxis) ?? PatternCell.StaggerAxis.rows) == .rows ? .brick : .halfDrop
    }

    /// Picks a layout, with the Stagger its name stands for. Another pick
    /// of Grid from Brick or Half Drop takes theirs away.
    mutating func arrange(_ picked: PatternArrangement) {
        guard picked != arrangement else { return }
        func stagger(_ percent: Double, _ axis: PatternCell.StaggerAxis?) {
            layout = .grid
            cell.changeControl(.cellStagger) { control in
                control.enabled = true
                control.number = AnimatedValue(ComponentValue(values: [percent]))
            }
            if let axis { cell.changeControl(.cellStaggerAxis) { $0.choice = axis.rawValue } }
        }
        switch picked {
        case .brick: stagger(50, .rows)
        case .halfDrop: stagger(50, .columns)
        case .layout(.grid) where layout == .grid: stagger(0, nil)
        case .layout(let layout): self.layout = layout
        }
    }

    /// The cell's controls its layout leaves free, in the order shown; the
    /// others do nothing in it.
    var freeControls: [ControlKind] {
        let follows = cell.choice(.cellFollowsArt) == OnOff.on
        // Follow Art sizes the cell in place of these.
        let free = follows ? layout.freeValues.filter { ![.width, .height, .size].contains($0) } : layout.freeValues
        var kinds: [ControlKind] = []
        if free.contains(.width) { kinds.append(.cellSize) }
        if free.contains(.size) { kinds.append(.cellSide) }
        if free.contains(.stagger) { kinds += [.cellStagger, .cellStaggerAxis] }
        if free.contains(.lean) { kinds.append(.cellLean) }
        if free.contains(.point) { kinds.append(.cellPoint) }
        return kinds + [.cellCenter]
    }
}

extension EditingProject {
    /// New Pattern: an empty pattern with the settings of `timelineID`, a
    /// layer for art over one that stops at the cell for its background.
    /// Returns its ID.
    mutating func addNewPattern(like timelineID: UUID) -> UUID? {
        guard let like = timeline(id: timelineID) else { return nil }
        let id = addPattern(name: newPatternName(), like: like)
        updateTimeline(id) { timeline in
            var background = TimelineLayer(kind: .video, clips: [])
            background.customName = "Background"
            background.cellReach = .cutToCell
            timeline.layers = [TimelineLayer(kind: .video, clips: []), background]
        }
        return id
    }

    /// A pattern in a timeline of another color space, whose colors aren't
    /// converted (docs/rendering.md).
    struct MismatchedPattern: Hashable {
        var pattern: UUID
        var timeline: UUID
    }

    var patternsInOtherColorSpaces: Set<MismatchedPattern> {
        let patterns = Dictionary(timelines.filter(\.isPattern).map { ($0.id, $0.colorSpace) }, uniquingKeysWith: { first, _ in first })
        guard !patterns.isEmpty else { return [] }
        var found: Set<MismatchedPattern> = []
        for timeline in timelines {
            for layer in timeline.layers {
                for clip in layer.clips {
                    guard case .timeline(let id) = clip.source, let space = patterns[id], space != timeline.colorSpace else { continue }
                    found.insert(MismatchedPattern(pattern: id, timeline: timeline.id))
                }
            }
        }
        return found
    }

    /// What to say of the patterns an edit put in a timeline of another
    /// color space, by placing one or changing either's; nil when it put
    /// none.
    func colorSpaceNote(after old: EditingProject) -> String? {
        let now = patternsInOtherColorSpaces
        guard !now.isEmpty else { return nil }
        let new = now.subtracting(old.patternsInOtherColorSpaces)
        guard let first = new.min(by: { $0.pattern.uuidString < $1.pattern.uuidString }), let pattern = timeline(id: first.pattern), let timeline = timeline(id: first.timeline)
        else { return nil }
        return "\u{201C}\(pattern.name)\u{201D} is \(pattern.colorSpace.rawValue) and \u{201C}\(timeline.name)\u{201D} is \(timeline.colorSpace.rawValue). Its colors aren't converted, so they will look different there."
    }
}
