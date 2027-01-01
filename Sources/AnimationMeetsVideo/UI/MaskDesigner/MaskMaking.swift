import SwiftUI

/// A way to make a part of a mask (docs/mask-designer.md, "Starting a
/// mask"): drawn on the picture with one of the viewer's tools, or an effect
/// that finds what to keep.
enum MaskMaking: Hashable {
    case draw(ViewerTool, TraceTool.Marquee.Shape? = nil)
    case find(EffectKind)

    static let drawn: [MaskMaking] = [.draw(.trace), .draw(.pen), .draw(.marquee, .rectangle), .draw(.marquee, .ellipse), .draw(.lasso)]

    /// Those that find it, with a button each.
    static let found: [MaskMaking] = [.subjectMask, EffectKind(rawValue: "chromaKey"), EffectKind(rawValue: "lumaKey"), .matte]
        .compactMap { $0 }.map(MaskMaking.find)

    /// The rest, in the More menu: every effect that can be a part, but
    /// for those above and the ones drawn.
    static var others: [EffectKind] {
        let drawn: [EffectKind] = [.pathMask] + TraceTool.Marquee.Shape.allCases.compactMap(\.kind)
        return EffectRegistry.current.effects.map(\.kind).filter { $0.canBeMaskPart && !drawn.contains($0) && !found.contains(.find($0)) }
    }

    var name: String {
        switch self {
        case .draw(_, let shape?): shape.name
        case .draw(let tool, nil): tool.name
        case .find(.subjectMask): "Subject"
        case .find(.matte): "Picture"
        case .find(let kind): kind.rawValue == "chromaKey" ? "Color" : kind.rawValue == "lumaKey" ? "Brightness" : kind.name
        }
    }

    var systemImage: String {
        switch self {
        case .draw(_, let shape?): shape.systemImage
        case .draw(let tool, nil): tool.systemImage
        case .find(let kind): kind.systemImage
        }
    }

    /// What it is for, in a few words.
    var summary: String {
        switch self {
        case .draw(.trace, _): "Follow an ink outline"
        case .draw(.pen, _): "Place points and curves"
        case .draw(.marquee, let shape): shape == .ellipse ? "Drag out an oval" : "Drag out a box"
        case .draw: "Drag freehand"
        case .find(.subjectMask): "Find who is in front"
        case .find(.matte): "Use another picture"
        case .find(let kind): kind.rawValue == "chromaKey" ? "Key out a color" : kind.rawValue == "lumaKey" ? "Key by light or dark" : kind.name
        }
    }

    /// What to do on the picture with its tool picked.
    var hint: String? {
        guard case .draw(let tool, _) = self else { return nil }
        return switch tool {
        case .trace: "Click round the outline in the viewer, and on the first point to close it."
        case .pen: "Click in the viewer to place points, and on the first one to close the path."
        case .marquee: "Drag on the picture in the viewer, or press Return for one in the middle."
        default: "Drag round what to keep, in the viewer."
        }
    }

    var help: String {
        guard case .draw(let tool, _) = self, let key = tool.key else { return summary }
        return "\(summary) (\(key.shift ? "\u{21E7}" : "")\(key.letter.uppercased()))"
    }

    /// Whether its tool is the one picked.
    @MainActor func isPicked(in canvas: ViewerCanvasState) -> Bool {
        guard case .draw(let tool, let shape) = self else { return false }
        return canvas.tool == tool && (shape == nil || canvas.marquee == shape)
    }
}

/// How a mask with nothing in it begins, in place of its settings: the ways
/// to make its first part, each with what it is for.
struct MaskStart: View {
    let canvas: ViewerCanvasState
    let make: (MaskMaking) -> Void

    private var picked: MaskMaking? { MaskMaking.drawn.first { $0.isPicked(in: canvas) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Design.Space.group) {
                Text(picked?.hint ?? "Choose what to start the mask with. More can be added to it, or taken away, after.")
                    .font(Design.Typeface.label)
                    .foregroundStyle(picked == nil ? Design.textSecondary : Design.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                row("Draw on the picture", MaskMaking.drawn)
                row("Find in the picture", MaskMaking.found) { MaskMoreMenu(make: make) }
            }
            .padding(Design.Space.group)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(_ title: String, _ ways: [MaskMaking], @ViewBuilder after: () -> some View = { EmptyView() }) -> some View {
        VStack(alignment: .leading, spacing: Design.Space.close) {
            Text(title)
                .font(Design.Typeface.groupTitle)
                .foregroundStyle(Design.textPrimary)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: Design.Space.step) {
                ForEach(ways, id: \.self) { way in tile(way) }
                after()
            }
        }
    }

    private func tile(_ way: MaskMaking) -> some View {
        let isPicked = way.isPicked(in: canvas)
        return Button { make(way) } label: {
            HStack(spacing: Design.Space.step) {
                Image(systemName: way.systemImage)
                    .font(Design.Typeface.icon)
                    .foregroundStyle(isPicked ? Design.accent : Design.textSecondary)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(way.name)
                        .font(Design.Typeface.label.weight(.semibold))
                        .foregroundStyle(Design.textPrimary)
                    Text(way.summary)
                        .font(Design.Typeface.micro)
                        .foregroundStyle(Design.textSecondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Design.Space.step)
            .frame(maxWidth: 190, minHeight: 44)
            .beveledChip(fill: Design.Surface.raised.color, radius: Design.Radius.control)
            .overlay {
                RoundedRectangle(cornerRadius: Design.Radius.control, style: .continuous)
                    .strokeBorder(Design.accent, lineWidth: isPicked ? 2 : 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(way.help)
        .accessibilityLabel(way.name)
        .accessibilityHint(way.summary)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}

/// Adds a part to a mask that has some, over the list of them: the same
/// ways, a button each, and what the next shape drawn does.
struct MaskAddBar: View {
    let canvas: ViewerCanvasState
    /// The part the next outline drawn is a shape of, by name (Redraw).
    let redrawing: String?
    let make: (MaskMaking) -> Void

    private var picked: MaskMaking? { MaskMaking.drawn.first { $0.isPicked(in: canvas) } }

    var body: some View {
        HStack(spacing: Design.Space.step) {
            Text("Add")
                .font(Design.Typeface.label)
                .foregroundStyle(Design.textSecondary)
                .accessibilityHidden(true)
            // Names where there is room for them.
            ViewThatFits(in: .horizontal) {
                buttons(named: true)
                buttons(named: false)
            }
            MaskMoreMenu(make: make)
            Spacer(minLength: 0)
            if picked != nil {
                if let redrawing, canvas.toolRedraws {
                    Text("Your next shape redraws \u{201C}\(redrawing)\u{201D} here")
                        .font(Design.Typeface.label)
                        .foregroundStyle(Design.textSecondary)
                        .lineLimit(1)
                    Button("Add Instead") { canvas.redrawing = nil }
                        .help("Leave that part as it is, and make the next shape a part of its own")
                } else {
                    Text("Your next shape:")
                        .font(Design.Typeface.label)
                        .foregroundStyle(Design.textSecondary)
                        .accessibilityHidden(true)
                    MaskJoinControl(state: canvas, isNamed: true)
                }
            }
        }
        .controlSize(.small)
        .padding(.horizontal, Design.Space.group)
        .frame(height: 32)
    }

    private func buttons(named: Bool) -> some View {
        HStack(spacing: Design.Space.close) {
            ForEach(MaskMaking.drawn, id: \.self) { button($0, named: named) }
            Groove(axis: .vertical).frame(height: 18)
            ForEach(MaskMaking.found, id: \.self) { button($0, named: named) }
        }
        .fixedSize()
    }

    private func button(_ way: MaskMaking, named: Bool) -> some View {
        Button { make(way) } label: {
            HStack(spacing: Design.Space.tight) {
                Image(systemName: way.systemImage)
                if named { Text(way.name).font(Design.Typeface.label) }
            }
        }
        .buttonStyle(IconButtonStyle(isOn: way.isPicked(in: canvas)))
        .help("\(way.name): \(way.help)")
        .accessibilityLabel("Add \(way.name)")
        .accessibilityAddTraits(way.isPicked(in: canvas) ? .isSelected : [])
    }
}

/// The other effects that can be parts.
private struct MaskMoreMenu: View {
    let make: (MaskMaking) -> Void

    var body: some View {
        Menu("More") {
            ForEach(MaskMaking.others) { kind in
                Button(kind.name, systemImage: kind.systemImage) { make(.find(kind)) }
            }
        }
        .fixedSize()
        .controlSize(.small)
        .help("Start from another key or mask")
        .accessibilityLabel("Add Another Kind of Part")
    }
}
