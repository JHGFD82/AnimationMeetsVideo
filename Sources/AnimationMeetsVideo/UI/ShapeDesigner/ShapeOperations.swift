import CoreMedia
import SwiftUI

/// What joins the shapes picked together and takes them apart, in the Shape
/// Designer's toolbar: Unite, Subtract, Intersect and Exclude, then
/// Separate, Merge and Divide, or, where there isn't room, one menu of them
/// all. One that can't act now is dimmed, its help saying what it needs.
struct ShapeCombineBar: View {
    let actions: ShapeDesignActions

    var body: some View {
        let stack = actions.stack, picked = actions.picked
        let refusals = Dictionary(uniqueKeysWithValues: ShapeCombining.joining.map { ($0, stack.whyNotCombined(picked, by: $0)) })
        let refusal = stack.whyNotCombined(picked), combined = stack.hasCombined(picked), undivided = stack.whyNotDivided(picked)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Design.Space.step) {
                PanelTrack {
                    ForEach(ShapeCombining.joining) { combining in
                        PanelSegmentButton(
                            glyph: .drawn { StrokeGlyphs.combining(combining, &$0, $1, $2) }, name: combining.name, isOn: false,
                            help: (refusals[combining] ?? nil) ?? "\(combining.name): \(combining.help)"
                        ) { actions.combine(combining) }
                        .disabled((refusals[combining] ?? nil) != nil)
                    }
                }
                rest(combined, undivided)
            }
            .fixedSize()
            Menu("Combine") {
                ForEach(ShapeCombining.joining) { combining in
                    Button(combining.name) { actions.combine(combining) }.disabled((refusals[combining] ?? nil) != nil)
                }
                Divider()
                rest(combined, undivided)
            }
            .fixedSize()
            .help(refusal ?? "Join the shapes picked, or take them apart")
        }
        .layoutPriority(1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Combine")
    }

    @ViewBuilder private func rest(_ combined: Bool, _ undivided: String?) -> some View {
        Button("Separate") { actions.separate() }
            .disabled(!combined)
            .help(combined ? ShapeCombining.separate.help : "Pick a combined shape first")
        Button("Merge") { actions.merge() }
            .disabled(!combined)
            .help(combined ? "Make paths of the outline as it is at the playhead, to edit point by point" : "Combine shapes first")
        Button("Divide") { actions.divide() }
            .disabled(undivided != nil)
            .help(undivided ?? "Cut the shapes along each other\u{2019}s outlines, into a path for each part")
    }
}

/// The toolbar's Group, which is Ungroup with a group picked or shapes of
/// one. One that can't act now is dimmed, its help saying what it needs.
struct ShapeGroupButton: View {
    let actions: ShapeDesignActions

    var body: some View {
        let stack = actions.stack, picked = actions.picked
        let ungroups = !stack.wholeShapeGroups(in: picked).isEmpty && stack.whyNotGrouped(picked) != nil
        let refusal = ungroups ? stack.whyNotUngrouped(picked) : stack.whyNotGrouped(picked)
        Button(ungroups ? "Ungroup" : "Group") { if ungroups { actions.ungroup() } else { actions.group() } }
            .fixedSize()
            .disabled(refusal != nil)
            .help(refusal ?? (ungroups ? "Make the group separate shapes again (\u{21E7}\u{2318}G)"
                    : "Keep the shapes together: they move as one, and a shape in front cuts each of them (\u{2318}G)"))
    }
}

/// The toolbar's Points button, whose pop-over edits the points of the path
/// picked, makes a path of another shape, and joins two open paths. It stays
/// open while points are picked on the picture.
struct ShapePointsButton: View {
    let actions: ShapeDesignActions

    @State private var isOpen = false

    var body: some View {
        let shapes = actions.shapes.filter { actions.picked.contains($0.id) }
        let hasAny = shapes.count == 1 || shapes.count == 2 && shapes.allSatisfy { $0.kind == .path }
        Toggle("Points", isOn: $isOpen)
            .toggleStyle(.button)
            .fixedSize()
            .disabled(!hasAny && !isOpen)
            .help(hasAny ? "Align, space, round, cut and join a path\u{2019}s points, or make a path of the shape" : "Pick one shape, or two paths, first")
            .popover(isPresented: $isOpen, arrowEdge: .bottom) {
                ShapePoints(actions: actions)
                    .frame(width: 260)
            }
    }
}

/// What the Shape Designer does to the points of a path picked on the
/// picture. Each button that can't act now is dimmed, its help saying what
/// it needs.
struct ShapePoints: View {
    let actions: ShapeDesignActions

    @State private var radius = 24.0

    var body: some View {
        let picked = actions.picked, shown = actions.shapes.filter { picked.contains($0.id) }
        VStack(alignment: .leading, spacing: Design.Space.group) {
            if let clip = actions.clip {
                if shown.count == 1, let one = shown.first {
                    points(of: one, in: clip)
                } else if shown.count == 2, shown.allSatisfy({ $0.kind == .path }) {
                    ends(clip.effects)
                } else {
                    Text("Pick one shape, or two paths.")
                        .foregroundStyle(Design.textTertiary)
                }
            }
        }
        .padding(Design.Space.rail)
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(Design.Typeface.label)
        .controlSize(.small)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Points of the shape")
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Design.Space.close) {
            Text(title)
                .font(Design.Typeface.groupTitle)
                .foregroundStyle(Design.textSecondary)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    // MARK: Points

    @ViewBuilder private func points(of shape: Effect, in clip: TimelineClip) -> some View {
        if shape.kind == .path, let control = shape.control(.path) {
            let path = control.freePath(at: actions.hud.sourceTime(of: actions.key, followingPlay: false))
            let points = pickedPoints(of: shape.id, count: path.vertices.count)
            let driven = clip.effects.contains { $0.keyframing?.target == .control(effectID: shape.id, controlID: control.id) }
            section("Points") {
                Text(driven ? "A keyframing method moves this path. Take it off to edit the points." : Self.note(points.count))
                    .foregroundStyle(Design.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Group {
                    PanelTrack {
                        ForEach(PointAlignment.allCases) { alignment in
                            PanelSegmentButton(
                                glyph: .symbol(alignment.systemImage), name: alignment.name, isOn: false,
                                help: points.count < 2 ? "Pick two or more points first" : nil, fills: true
                            ) {
                                change(shape.id, alignment.name) { $0.align(points, alignment) }
                            }
                        }
                    }
                    .disabled(points.count < 2)
                    HStack(spacing: Design.Space.close) {
                        spacing(shape.id, points, across: true)
                        spacing(shape.id, points, across: false)
                    }
                    rounding(shape.id, points, of: path)
                    Button("Cut at Point") {
                        guard let index = points.first else { return }
                        clearPoints(of: shape.id)
                        actions.edit("Cut Path") { effects, time in
                            let second = effects.cutPath(shape.id, at: index, time: time)
                            return [second ?? shape.id]
                        }
                    }
                    .disabled(!canCut(points, path))
                    .help(canCut(points, path) ? (path.closed ? "Open the path at this point" : "Make two paths of it, from this point") : "Pick one point first, not the end of an open path")
                }
                .disabled(driven)
            }
        } else if Effect.convertibleToPath.contains(shape.kind) {
            section("Points") {
                Text("As a path, its points can be moved, aligned and rounded one by one. Its own settings and their keyframes go.")
                    .foregroundStyle(Design.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Convert to Path") {
                    actions.convertToPath(shape.id)
                }
                .help("Turn the shape into a path of points, as it is at the playhead")
            }
        }
    }

    private static func note(_ count: Int) -> String {
        switch count {
        case 0: "Pick points on the picture with the arrow: drag around them, or Command-click."
        case 1: "1 point picked"
        default: "\(count) points picked"
        }
    }

    private func spacing(_ id: UUID, _ points: Set<Int>, across: Bool) -> some View {
        Button(across ? "Space Across" : "Space Down") {
            change(id, across ? "Space Points Across" : "Space Points Down") { $0.space(points, across: across) }
        }
        .disabled(points.count < 3)
        .help(points.count < 3 ? "Pick three or more points first" : "Space the points evenly between the two farthest apart")
    }

    private func rounding(_ id: UUID, _ points: Set<Int>, of path: FreePath) -> some View {
        // With none picked, all its corners.
        let corners = Set(points.isEmpty ? Array(path.vertices.indices) : Array(points)).filter { path.isRoundable($0) }
        return HStack(spacing: Design.Space.close) {
            Button(points.isEmpty ? "Round All Corners" : corners.count == 1 ? "Round Corner" : "Round Corners") {
                clearPoints(of: id)
                actions.edit("Round Corners") { effects, time in
                    guard let index = effects.index(of: id) else { return [] }
                    effects[index].changeControl(.path) { $0.mapPath(points: corners, at: time) { $0.roundCorners($1, radius: radius) } }
                    return [id]
                }
            }
            .disabled(corners.isEmpty)
            .help(corners.isEmpty ? "Only a corner between two straight sides can be rounded" : "Make an arc of each corner")
            PanelField(glyph: .symbol("angle"), name: "Corner Radius") {
                NumericField(value: radius, unit: " px", dragStep: 1, dragRange: 1...2000, accessibilityName: "Corner Radius") {
                    radius = $0.clamped(between: 1, and: 2000)
                }
            }
            .frame(width: 84)
        }
    }

    private func ends(_ stack: [Effect]) -> some View {
        let refusal = stack.whyNotJoined(actions.picked)
        return section("Ends") {
            Button("Join Paths") { actions.joinPaths() }
                .disabled(refusal != nil)
                .help(refusal ?? "Make one path of the two, joined at their nearest ends")
        }
    }

    private func canCut(_ points: Set<Int>, _ path: FreePath) -> Bool {
        guard points.count == 1, let index = points.first else { return false }
        return path.closed || (index > 0 && index < path.vertices.count - 1)
    }

    private func pickedPoints(of id: UUID, count: Int) -> Set<Int> {
        var points = actions.canvas.pickedPoints(of: id, count: count)
        if let one = PathHandles.Part(actions.canvas.picked)?.vertex { points.insert(one) }
        return points.filter { $0 < count }
    }

    /// Before what changes how many points there are.
    private func clearPoints(of id: UUID) {
        actions.canvas.pickPoints([], of: id, count: 0)
        actions.canvas.picked = .move
    }

    // MARK: Editing

    private func change(_ id: UUID, _ name: String, _ change: (inout FreePath) -> Void) {
        actions.edit(name) { effects, time in
            guard let index = effects.index(of: id) else { return [] }
            effects[index].changeControl(.path) { $0.editPath(at: time, change) }
            return [id]
        }
    }
}
