import SwiftUI

/// The graphs and styles a Waveform can be set to, each drawn from the
/// sound it listens to, and what it is drawn along.
struct WaveformGallery: View {
    let hud: KeyframeGraphHUDs
    let key: KeyframeDesignerKey
    let wave: Effect
    let clip: TimelineClip
    let effects: EffectsPanelState
    /// Nil until the sound has been heard.
    let tiles: WaveformTiles?
    /// Which of them show, which are those drawn.
    @Binding var tab: WaveformTiles.Tab

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.step) {
            Picker("Show", selection: $tab) {
                Text("Graphs").tag(WaveformTiles.Tab.graphs)
                Text("Styles").tag(WaveformTiles.Tab.styles)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .help("Graphs are ways to draw the sound; styles are whole looks to start from")
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: Design.Space.close)], spacing: Design.Space.close) {
                    switch tab {
                    case .graphs: graphs
                    case .styles: styles
                    }
                }
            }
            along
        }
        .font(Design.Typeface.label)
        .controlSize(.small)
        .padding(Design.Space.rail)
    }

    @ViewBuilder private var graphs: some View {
        let current = WaveformGraph.current(of: wave)
        ForEach(WaveformGraph.allCases) { graph in
            WaveformTile(name: graph.name, picture: tiles?.graphs[graph], help: "Draw a \(graph.name.lowercased()) graph; the settings stay to change one by one", isOn: graph == current) {
                edit("\(graph.name) Graph") { graph.apply(to: &$0) }
            }
        }
    }

    private var styles: some View {
        ForEach(WaveformTiles.styles) { style in
            WaveformTile(name: style.name, picture: tiles?.styles[style.name], help: "Set everything but its place and size, as this style has it. Keyframes on those settings go.", isOn: false) {
                edit("\(style.name) Style") { $0.takeWaveformStyle(style.effect) }
            }
        }
    }

    // MARK: Shape

    @ViewBuilder private var along: some View {
        let shape = wave.choice(.waveShape, as: WaveformShape.self) ?? .line
        let takesPaths = clip.source == .graphic
        let followed = clip.effects.shapeFollowed(by: wave.id)
        VStack(alignment: .leading, spacing: Design.Space.close) {
            HStack(spacing: Design.Space.close) {
                Text("Along").foregroundStyle(Design.textSecondary)
                PanelSegmentedPicker(name: "Along", segments: InspectorGlyphs.segments(.waveShape) ?? [], selection: shape.rawValue) { picked in
                    // With nothing to follow yet, a path to draw.
                    if picked == WaveformShape.path.rawValue, followed == nil, takesPaths { return drawPath() }
                    edit("Waveform Shape") { $0.changeControl(.waveShape) { $0.enabled = true; $0.choice = picked } }
                }
                Spacer(minLength: 0)
                if shape == .path, let followed {
                    Toggle("Edit \(followed.displayName)", isOn: Binding(
                        get: { effects.selectedEffectID == followed.id }, set: { effects.select(effect: $0 ? followed.id : wave.id) }
                    ))
                    .toggleStyle(.button)
                    .help("Show the shape\u{2019}s handles on the picture in place of the waveform\u{2019}s")
                }
            }
            if takesPaths {
                HStack(spacing: Design.Space.close) {
                    Button("Draw a Path") { drawPath() }
                        .help("Draw a new path on the picture with the pen, for the waveform to follow")
                    let shapes = clip.effects.followableShapes
                    if !shapes.isEmpty {
                        Menu("Follow") {
                            ForEach(shapes) { shape in
                                Button(shape.displayName) {
                                    hud.history?.nameNextStep("Follow Shape")
                                    hud.onEdit { _ = $0.editShapes(ofClip: key.clipID, in: key.timelineID) { $0.drawWaveform(wave.id, along: shape.id) } }
                                }
                            }
                        }
                        .fixedSize()
                        .help("Draw the waveform along a shape this clip has, which goes right above it in the stack")
                    }
                }
            } else if shape == .path {
                Text("Only a clip of shapes can hold a path. Add a Waveform from the Generators tab to draw along one.")
                    .foregroundStyle(Design.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Adds a path for the pen, which the editor picks for one not drawn
    /// yet (`EditingProject.pathsAwaitingPen`).
    private func drawPath() {
        hud.history?.nameNextStep("Draw a Path")
        hud.onEdit { _ = $0.editShapes(ofClip: key.clipID, in: key.timelineID) { $0.addPathForWaveform(wave.id) } }
    }

    private func edit(_ name: String, _ change: (inout Effect) -> Void) {
        hud.history?.nameNextStep(name)
        hud.onEdit { $0.editEffect(wave.id, ofClip: key.clipID, in: key.timelineID, change) }
    }
}

/// One graph or style: its picture over its name, raised while it is set.
struct WaveformTile: View {
    let name: String
    let picture: WaveformPreview.Picture?
    let help: String
    let isOn: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Canvas { context, size in
                    guard let picture else { return }
                    let frame = WaveformPreview.frame, scale = min(size.width / frame.width, size.height / frame.height)
                    let moved = CGAffineTransform(translationX: (size.width - frame.width * scale) / 2, y: (size.height - frame.height * scale) / 2)
                        .scaledBy(x: scale, y: scale)
                    context.withCGContext { Self.draw(picture, in: $0, through: moved) }
                }
                .frame(height: 40)
                .background(Design.Surface.well.color, in: RoundedRectangle(cornerRadius: Design.Radius.control, style: .continuous))
                Text(name)
                    .font(Design.Typeface.micro)
                    .foregroundStyle(isOn || isHovered ? Design.textPrimary : Design.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(3)
            .frame(maxWidth: .infinity)
            .background(
                isOn ? Design.Surface.floating.color : isHovered ? Color.white.opacity(0.06) : .clear,
                in: RoundedRectangle(cornerRadius: Design.Radius.control, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(name)
        .accessibilityHint(help)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private static func draw(_ picture: WaveformPreview.Picture, in context: CGContext, through moved: CGAffineTransform) {
        context.concatenate(moved)
        context.clip(to: CGRect(origin: .zero, size: WaveformPreview.frame))
        for paint in picture.paints {
            context.saveGState()
            context.addPath(paint.area)
            if let gradient = paint.gradient {
                context.clip()
                GradientRendering.draw(gradient, in: context, covering: paint.area.boundingBoxOfPath, space: ShapeRendering.space)
            } else if paint.color.count == 4 {
                context.setFillColor(red: paint.color[0], green: paint.color[1], blue: paint.color[2], alpha: paint.color[3])
                context.fillPath()
            }
            context.restoreGState()
        }
    }
}
