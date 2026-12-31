import CoreMedia
import SwiftUI

/// Picks a pattern's layout from pictures of its own art in each
/// (docs/pattern-designer.md, "The designer").
struct PatternLayoutPicker: View {
    let project: EditingProject
    let timeline: Timeline
    let selection: PatternArrangement
    let playhead: PlayheadState
    let onPick: (PatternArrangement) -> Void
    @State private var isOpen = false

    var body: some View {
        PatternPickerField(name: "Layout", value: selection.name, isOpen: $isOpen) {
            PatternLayoutGallery(project: project, timeline: timeline, selection: selection, time: playhead.actionTime) { picked in
                isOpen = false
                onPick(picked)
            }
        }
    }
}

/// A field that opens a gallery of a pattern's art in each choice.
struct PatternPickerField<Gallery: View>: View {
    let name: String
    let value: String
    @Binding var isOpen: Bool
    @ViewBuilder let gallery: () -> Gallery

    var body: some View {
        Button { isOpen = true } label: {
            PanelField(glyph: nil, name: name) {
                Text(value)
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textPrimary)
                    .lineLimit(1)
            } accessory: {
                Image(systemName: "chevron.up.chevron.down")
                    .font(Design.Typeface.glyphTiny)
                    .foregroundStyle(Design.textTertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityValue(value)
        .popover(isPresented: $isOpen, content: gallery)
    }
}

/// One choice of such a gallery: its picture, or `placeholder` until that is
/// drawn, over its name.
struct PatternTile<Placeholder: View>: View {
    let name: String
    let isOn: Bool
    let picture: NSImage?
    @ViewBuilder let placeholder: () -> Placeholder
    let onPick: () -> Void

    var body: some View {
        Button(action: onPick) {
            VStack(spacing: Design.Space.tight) {
                ZStack {
                    Rectangle().fill(Color.black)
                    if let picture {
                        Image(nsImage: picture).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        placeholder()
                    }
                }
                .frame(width: PatternTileSize.size.width, height: PatternTileSize.size.height)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay {
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(isOn ? Color.accentColor : Design.hairline, lineWidth: isOn ? 2 : 1)
                }
                Text(name)
                    .font(Design.Typeface.label)
                    .foregroundStyle(isOn ? Design.textPrimary : Design.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

enum PatternTileSize {
    static let size = CGSize(width: 112, height: 63)
}

/// Every layout as a tile: the pattern as it would be with it, or for one
/// with no art the layout's own picture.
struct PatternLayoutGallery: View {
    let project: EditingProject
    let timeline: Timeline
    let selection: PatternArrangement
    let time: CMTime
    let onPick: (PatternArrangement) -> Void
    @State private var pictures: [PatternArrangement: NSImage]

    init(
        project: EditingProject, timeline: Timeline, selection: PatternArrangement, time: CMTime,
        pictures: [PatternArrangement: NSImage] = [:], onPick: @escaping (PatternArrangement) -> Void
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
            Text("Layout")
                .font(Design.Typeface.groupTitle)
                .foregroundStyle(Design.textSecondary)
                .accessibilityAddTraits(.isHeader)
            ScrollView {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.fixed(PatternTileSize.size.width), spacing: Design.Space.step), count: 4), spacing: Design.Space.step
                ) {
                    ForEach(PatternArrangement.offered, id: \.self) { tile($0) }
                }
            }
            .frame(maxHeight: 560)
            Text(timeline.joinedPointCount > 0
                 ? "Another layout has other lines, so it lets go of the Joins."
                 : "The cell\u{2019}s own numbers stay as they are where a layout has them.")
                .font(Design.Typeface.label)
                .foregroundStyle(Design.textSecondary)
        }
        .task { await draw() }
    }

    private func tile(_ layout: PatternArrangement) -> some View {
        PatternTile(name: layout.name, isOn: layout == selection, picture: pictures[layout]) {
            Image(nsImage: PatternLayoutPicture.image(layout)).opacity(timeline.hasClips ? 0.5 : 1)
        } onPick: {
            onPick(layout)
        }
    }

    /// One after another, so that they don't keep the viewer waiting; what
    /// is left undone when this closes is dropped.
    private func draw() async {
        guard timeline.hasClips else { return }
        for layout in PatternArrangement.offered where pictures[layout] == nil {
            guard !Task.isCancelled else { return }
            if let picture = await Self.picture(of: timeline.id, as: layout, in: project, at: time) { pictures[layout] = picture }
        }
    }

    /// The pattern as picking `layout` would leave it.
    static func picture(of id: UUID, as layout: PatternArrangement, in project: EditingProject, at time: CMTime) async -> NSImage? {
        var changed = project
        changed.editPattern(id) { $0.arrange(layout) }
        return await TimelinePreview(timelineID: id, project: changed).image(at: time, height: PatternTileSize.size.height)
    }
}
