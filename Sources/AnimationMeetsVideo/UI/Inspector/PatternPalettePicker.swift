import CoreMedia
import SwiftUI

/// Picks the colors a pattern's instances take turns in from pictures of its
/// own art in each palette (docs/pattern-designer.md, "Alternating colors").
struct PatternPalettePicker: View {
    let project: EditingProject
    let timeline: Timeline
    let setup: PatternSetup
    let playhead: PlayheadState
    let onPick: (PatternPalette) -> Void
    @State private var isOpen = false

    private var shown: String { setup.palette?.name ?? (setup.coloringCount == .one ? "None" : "Custom") }

    var body: some View {
        PatternPickerField(name: "Palette", value: shown, isOpen: $isOpen) {
            PatternPaletteGallery(project: project, timeline: timeline, selection: setup.palette, time: playhead.actionTime) { picked in
                isOpen = false
                onPick(picked)
            }
        }
    }
}

/// Every palette as a tile: the pattern as it would be with it, or for one
/// with no art the palette's colors alone.
struct PatternPaletteGallery: View {
    let project: EditingProject
    let timeline: Timeline
    let selection: PatternPalette?
    let time: CMTime
    let onPick: (PatternPalette) -> Void
    @State private var pictures: [PatternPalette: NSImage]

    init(
        project: EditingProject, timeline: Timeline, selection: PatternPalette?, time: CMTime,
        pictures: [PatternPalette: NSImage] = [:], onPick: @escaping (PatternPalette) -> Void
    ) {
        self.project = project
        self.timeline = timeline
        self.selection = selection
        self.time = time
        self.onPick = onPick
        _pictures = State(initialValue: pictures)
    }

    var body: some View {
        PopoverFrame(width: 4 * PatternTileSize.size.width + 3 * Design.Space.step + 2 * Design.Space.rail, spacing: Design.Space.step) {
            Text("Palette")
                .font(Design.Typeface.groupTitle)
                .foregroundStyle(Design.textSecondary)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(
                columns: Array(repeating: GridItem(.fixed(PatternTileSize.size.width), spacing: Design.Space.step), count: 4), spacing: Design.Space.step
            ) {
                ForEach(PatternPalette.allCases, id: \.self) { palette in
                    PatternTile(name: palette.name, isOn: palette == selection, picture: pictures[palette]) {
                        PatternPaletteSwatch(palette: palette).opacity(timeline.hasClips ? 0.5 : 1)
                    } onPick: {
                        onPick(palette)
                    }
                }
            }
            Text("The first color is always the art\u{2019}s own. A palette replaces the settings and keyframes of the others.")
                .font(Design.Typeface.label)
                .foregroundStyle(Design.textSecondary)
        }
        .task { await draw() }
    }

    /// One after another, as `PatternLayoutGallery` does.
    private func draw() async {
        guard timeline.hasClips else { return }
        for palette in PatternPalette.allCases where pictures[palette] == nil {
            guard !Task.isCancelled else { return }
            if let picture = await Self.picture(of: timeline.id, in: palette, project, at: time) { pictures[palette] = picture }
        }
    }

    /// The pattern as picking `palette` would leave it.
    static func picture(of id: UUID, in palette: PatternPalette, _ project: EditingProject, at time: CMTime) async -> NSImage? {
        var changed = project
        changed.editPattern(id) { $0.paint(palette) }
        return await TimelinePreview(timelineID: id, project: changed).image(at: time, height: PatternTileSize.size.height)
    }
}

/// A palette without art to show it on: the starters' light color, and what
/// the two others make of it.
private struct PatternPaletteSwatch: View {
    let palette: PatternPalette

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(([PatternStarter.paper] + palette.looks.map { $0.change.applied(to: PatternStarter.paper) }).enumerated()), id: \.offset) { _, color in
                Color(.sRGB, red: color[0], green: color[1], blue: color[2])
            }
        }
    }
}
