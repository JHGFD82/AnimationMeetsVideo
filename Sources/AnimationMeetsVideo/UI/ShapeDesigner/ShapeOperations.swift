import CoreMedia
import SwiftUI

/// What the Shape Designer does to the shapes picked together, and to the
/// points of a path picked on the picture. Each button that can't act now
/// is dimmed, its help saying what it needs.
struct ShapeOperations: View {
    let hud: KeyframeGraphHUDs
    let key: KeyframeDesignerKey
    let canvas: ViewerCanvasState
    let picked: Set<UUID>
    /// Picks what an operation made or left, from back to front.
    let onPick: ([UUID]) -> Void

    @State private var radius = 24.0

    var body: some View {
        let clip = hud.project.clipAndLayer(key.clipID, in: key.timelineID)?.clip
        ScrollView {
            VStack(alignment: .leading, spacing: Design.Space.group) {
                if let clip {
                    pathfinder(clip.effects)
                    let shown = clip.designedShapes.filter { picked.contains($0.id) }
                    if shown.count == 1, let one = shown.first { points(of: one, in: clip) }
                    if shown.count == 2, shown.allSatisfy({ $0.kind == .path }) { ends(clip.effects) }
                }
            }
            .padding(Design.Space.rail)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(Design.Typeface.label)
        .controlSize(.small)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Shape operations")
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

    // MARK: Combining

    private func pathfinder(_ stack: [Effect]) -> some View {
        let refusal = stack.whyNotCombined(picked), combined = stack.hasCombined(picked), undivided = stack.whyNotDivided(picked)
        return section("Combine") {
            PanelTrack {
                ForEach(ShapeCombining.joining) { combining in
                    PanelSegmentButton(
                        glyph: .drawn { StrokeGlyphs.combining(combining, &$0, $1, $2) }, name: combining.name, isOn: false,
                        help: refusal ?? "\(combining.name): \(combining.help)", fills: true
                    ) {
                        edit("\(combining.name) Shapes") { effects, _ in
                            effects.combineShapes(picked, by: combining)
                            return picked
                        }
                    }
                }
            }
            .disabled(refusal != nil)
            HStack(spacing: Design.Space.close) {
                Button("Separate") {
                    edit("Separate Shapes") { effects, _ in
                        effects.separateShapes(picked)
                        return picked
                    }
                }
                .disabled(!combined)
                .help(combined ? ShapeCombining.separate.help : "Pick a combined shape first")
                Button("Merge") { edit("Merge Shapes") { effects, time in Set(effects.mergeShapes(picked, at: time)) } }
                    .disabled(!combined)
                    .help(combined ? "Make paths of the outline as it is at the playhead, to edit point by point" : "Combine shapes first")
                Button("Divide") { edit("Divide Shapes") { effects, time in Set(effects.divideShapes(picked, at: time)) } }
                    .disabled(undivided != nil)
                    .help(undivided ?? "Cut the shapes along each other\u{2019}s outlines, into a path for each part")
            }
        }
    }

    // MARK: Points

    @ViewBuilder private func points(of shape: Effect, in clip: TimelineClip) -> some View {
        if shape.kind == .path, let control = shape.control(.path) {
            let path = control.freePath(at: hud.sourceTime(of: key, followingPlay: false))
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
                        edit("Cut Path") { effects, _ in
                            let second = effects.cutPath(shape.id, at: index)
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
                    var made: UUID?
                    edit("Convert to Path") { effects, time in
                        made = effects.convertShapeToPath(shape.id, at: time)
                        return made.map { [$0] } ?? [shape.id]
                    }
                    if made == nil {
                        RefusalNotice.shared.tell("\u{201C}\(shape.displayName)\u{201D} has no size at the playhead, so there is no outline to make a path from.")
                    }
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
                edit("Round Corners") { effects, _ in
                    guard let index = effects.index(of: id) else { return [] }
                    effects[index].changeControl(.path) { $0.mapPath { $0.roundCorners(corners, radius: radius) } }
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
        let refusal = stack.whyNotJoined(picked)
        return section("Ends") {
            Button("Join Paths") { edit("Join Paths") { effects, time in effects.joinPaths(picked, at: time).map { [$0] } ?? picked } }
                .disabled(refusal != nil)
                .help(refusal ?? "Make one path of the two, joined at their nearest ends")
        }
    }

    private func canCut(_ points: Set<Int>, _ path: FreePath) -> Bool {
        guard points.count == 1, let index = points.first else { return false }
        return path.closed || (index > 0 && index < path.vertices.count - 1)
    }

    private func pickedPoints(of id: UUID, count: Int) -> Set<Int> {
        var points = canvas.pickedPoints(of: id, count: count)
        if let one = PathHandles.Part(canvas.picked)?.vertex { points.insert(one) }
        return points.filter { $0 < count }
    }

    /// Before what changes how many points there are.
    private func clearPoints(of id: UUID) {
        canvas.pickPoints([], of: id, count: 0)
        canvas.picked = .move
    }

    // MARK: Editing

    private func change(_ id: UUID, _ name: String, _ change: (inout FreePath) -> Void) {
        edit(name) { effects, time in
            guard let index = effects.index(of: id) else { return [] }
            effects[index].changeControl(.path) { $0.editPath(at: time, change) }
            return [id]
        }
    }

    /// Makes `change` to the clip's stack, at the playhead, as one step,
    /// and picks what it returns.
    private func edit(_ name: String, _ change: (inout [Effect], CMTime) -> Set<UUID>) {
        let time = hud.sourceTime(of: key, followingPlay: false)
        // In the stack's new order, which this view has only once it is
        // drawn again.
        var left: [UUID]?
        hud.history?.nameNextStep(name)
        hud.onEdit { project in
            left = project.editShapes(ofClip: key.clipID, in: key.timelineID) { stack in
                let ids = change(&stack, time)
                return stack.map(\.id).filter(ids.contains)
            }
        }
        if let left, !left.isEmpty { onPick(left) }
    }
}
