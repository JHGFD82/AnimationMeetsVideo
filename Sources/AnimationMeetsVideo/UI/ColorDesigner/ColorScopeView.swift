import SwiftUI

/// The viewer's picture on the scope picked, with the reference's under it
/// in gray.
struct ColorScopeView: View {
    let feed: ScopeFeed
    let space: ProjectColorSpace
    @Binding var scope: ColorScope

    var body: some View {
        let reading = feed.reading
        VStack(spacing: 0) {
            HStack(spacing: Design.Space.step) {
                PanelSegmentedPicker(
                    name: "Scope", segments: ColorScope.allCases.map { PanelSegment(value: $0, glyph: .symbol($0.systemImage), name: $0.help) },
                    selection: scope
                ) { scope = $0 }
                Spacer(minLength: 0)
                Text(reading?.summary?.text ?? "")
                    .font(Design.Typeface.numericSmall)
                    .foregroundStyle(Design.textSecondary)
                    .lineLimit(1)
                    .help("How bright all but the darkest and brightest fiftieth of the picture is, and which color it leans to")
                    .decorative()
            }
            .padding(.horizontal, Design.Space.step)
            .frame(minHeight: 32)
            Groove(axis: .horizontal)
            Canvas { context, size in draw(reading, in: size, &context) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Design.Surface.well.color)
                .overlay {
                    if reading == nil {
                        Text("The picture shows here once the viewer has one.")
                            .font(Design.Typeface.label)
                            .foregroundStyle(Design.textTertiary)
                            .multilineTextAlignment(.center)
                            .padding(Design.Space.group)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(scope.name)
                .accessibilityValue(reading?.summary.map { "Brightness from \($0.text)" } ?? "No picture")
        }
    }

    // MARK: Drawing

    private func draw(_ reading: ScopeFeed.Reading?, in size: CGSize, _ context: inout GraphicsContext) {
        switch scope {
        case .waveform, .parade: drawTones(reading, in: size, &context)
        case .vectorscope: drawVectors(reading, in: size, &context)
        case .histogram: drawBins(reading, in: size, &context)
        }
    }

    private func label(_ text: String, at point: CGPoint, _ anchor: UnitPoint, _ context: GraphicsContext) {
        context.draw(Text(text).font(Design.Typeface.micro).foregroundStyle(Design.textTertiary), at: point, anchor: anchor)
    }

    private func line(_ from: CGPoint, _ to: CGPoint, _ opacity: Double, _ context: GraphicsContext) {
        context.stroke(Path { $0.move(to: from); $0.addLine(to: to) }, with: .color(.white.opacity(opacity)), lineWidth: 1)
    }

    /// The trace of another scope isn't this one's: the new one is on its
    /// way.
    private func image(_ trace: ScopeTrace?) -> Image? {
        guard let trace, trace.scope == scope, let image = trace.image else { return nil }
        return Image(decorative: image, scale: 1)
    }

    private func drawTones(_ reading: ScopeFeed.Reading?, in size: CGSize, _ context: inout GraphicsContext) {
        let plot = CGRect(x: 32, y: 10, width: max(size.width - 42, 10), height: max(size.height - 20, 10))
        for percent in [0, 25, 50, 75, 100] {
            let y = plot.maxY - plot.height * CGFloat(percent) / 100
            line(CGPoint(x: plot.minX, y: y), CGPoint(x: plot.maxX, y: y), percent % 100 == 0 ? 0.2 : 0.08, context)
            if percent % 50 == 0 { label("\(percent)", at: CGPoint(x: plot.minX - 6, y: y), .trailing, context) }
        }
        if let ghost = image(reading?.ghost) { context.draw(ghost, in: plot) }
        if let trace = image(reading?.trace) { context.draw(trace, in: plot) }
        guard scope == .parade else { return }
        for third in 1..<3 {
            let x = plot.minX + plot.width * CGFloat(third) / 3
            line(CGPoint(x: x, y: plot.minY), CGPoint(x: x, y: plot.maxY), 0.2, context)
        }
    }

    private func drawVectors(_ reading: ScopeFeed.Reading?, in size: CGSize, _ context: inout GraphicsContext) {
        let side = max(min(size.width, size.height) - 16, 10), difference = ColorDifference(space)
        let plot = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)
        func at(_ chroma: SIMD2<Float>) -> CGPoint {
            let place = ScopeTrace.place(chroma)
            return CGPoint(x: plot.minX + place.x * side, y: plot.minY + place.y * side)
        }
        context.stroke(Path(ellipseIn: plot), with: .color(.white.opacity(0.2)), lineWidth: 1)
        line(CGPoint(x: plot.minX, y: plot.midY), CGPoint(x: plot.maxX, y: plot.midY), 0.08, context)
        line(CGPoint(x: plot.midX, y: plot.minY), CGPoint(x: plot.midX, y: plot.maxY), 0.08, context)
        // The way skin leans, whoever's it is.
        let skin = SIMD2<Float>(-0.545, 0.839) * 0.46
        line(CGPoint(x: plot.midX, y: plot.midY), at(skin), 0.3, context)
        label("Skin", at: at(skin * 1.02), .bottom, context)
        if let ghost = image(reading?.ghost) { context.draw(ghost, in: plot) }
        if let trace = image(reading?.trace) { context.draw(trace, in: plot) }
        // Where color bars at 75% put each hue.
        for hue in ColorSummary.hues {
            let color = hue.color * 0.75, mark = at(difference.chroma(color.x, color.y, color.z))
            context.stroke(Path(CGRect(x: mark.x - 5, y: mark.y - 5, width: 10, height: 10)), with: .color(.white.opacity(0.35)), lineWidth: 1)
            label(hue.short, at: CGPoint(x: mark.x, y: mark.y - 7), .bottom, context)
        }
    }

    private func drawBins(_ reading: ScopeFeed.Reading?, in size: CGSize, _ context: inout GraphicsContext) {
        let plot = CGRect(x: 10, y: 10, width: max(size.width - 20, 10), height: max(size.height - 30, 10))
        for percent in [0, 25, 50, 75, 100] {
            let x = plot.minX + plot.width * CGFloat(percent) / 100
            line(CGPoint(x: x, y: plot.minY), CGPoint(x: x, y: plot.maxY), percent % 100 == 0 ? 0.2 : 0.08, context)
            if percent % 50 == 0 {
                label("\(percent)", at: CGPoint(x: x, y: plot.maxY + 10), percent == 0 ? .leading : percent == 100 ? .trailing : .center, context)
            }
        }
        func path(_ bins: [Float], closed: Bool) -> Path {
            Path { path in
                for (index, bin) in bins.enumerated() {
                    let point = CGPoint(x: plot.minX + plot.width * CGFloat(index) / CGFloat(max(bins.count - 1, 1)), y: plot.maxY - plot.height * CGFloat(bin))
                    if index == 0 { path.move(to: closed ? CGPoint(x: plot.minX, y: plot.maxY) : point) }
                    path.addLine(to: point)
                }
                guard closed else { return }
                path.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY))
                path.closeSubpath()
            }
        }
        guard let reading, reading.trace.scope == .histogram else { return }
        // Together they are white where all three are, as light adds up.
        context.drawLayer { layer in
            layer.blendMode = .plusLighter
            for (ink, bins) in zip(ScopeTrace.inks, reading.trace.bins) {
                let color = Color(red: Double(ink.x), green: Double(ink.y), blue: Double(ink.z))
                layer.fill(path(bins, closed: true), with: .color(color.opacity(0.45)))
            }
        }
        for bins in reading.ghost?.bins ?? [] {
            context.stroke(path(bins, closed: false), with: .color(.white.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
        }
    }
}
