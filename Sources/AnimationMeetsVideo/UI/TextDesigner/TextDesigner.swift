import CoreMedia
import SwiftUI

/// The Text Designer (docs/text-designer.md): a card along the bottom of
/// the editor, under the viewer it leaves working, for one Text effect.
/// Along the top, Play and a loop of the clip, and its two pages. **Text**
/// has the words and all their settings (`TextDesignerText`). **Motion**
/// has how the letters move: which of the text's motions is shown and a
/// menu of ready-made ones to add; below, on the left the words and the
/// letters with the pattern over them (`TextMotionChart`), and on the right
/// the motion's settings with their keyframes, as the effects panel lists
/// them (`settings`); or, with none yet, the ready-made ones to start from
/// (`TextMotionGallery`). The range and pivots are dragged on the picture
/// (`TextRangeHandles`).
struct TextDesigner<Settings: View>: View {
    let hud: KeyframeGraphHUDs
    let key: KeyframeDesignerKey
    let textID: UUID
    let effects: EffectsPanelState
    let playhead: PlayheadState
    /// Nil in a picture of the designer.
    var session: KeyframeDesignSession?
    /// The settings of one effect of the clip.
    @ViewBuilder let settings: (UUID) -> Settings

    enum Page: Hashable { case text, motion }

    /// Which page shows: what is picked says, but for the ready-made motions
    /// of a text with none, which leave the text picked.
    @State private var page = Page.text
    /// The motion shown last, kept when a click elsewhere picks nothing.
    @State private var lastShown: UUID?

    private var clip: TimelineClip? { hud.project.clipAndLayer(key.clipID, in: key.timelineID)?.clip }
    private var text: Effect? { clip?.effects.first { $0.id == textID && $0.kind == .text } }
    private var motions: [Effect] { clip?.textAnimators(of: textID) ?? [] }
    private var shown: Effect? {
        let motions = motions
        return motions.first { $0.id == effects.selectedEffectID } ?? motions.first { $0.id == lastShown } ?? motions.last
    }

    var body: some View {
        let motions = motions, shown = shown
        VStack(spacing: 0) {
            EffectDesignerBar(hud: hud, tone: .textDesigner, key: key, session: session) { controls(motions, shown) }
            if let text, let clip {
                if page == .text {
                    TextDesignerText(hud: hud, key: key, text: text, clip: clip, effects: effects, playhead: playhead, settings: settings)
                } else if let shown {
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            words(text)
                            TextMotionChart(hud: hud, key: key, textID: text.id, motionID: shown.id, playhead: playhead)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        Groove(axis: .vertical)
                        settings(shown.id)
                            .id(shown.id)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    VStack(spacing: 0) {
                        words(text)
                        TextMotionGallery { add($0) }
                    }
                }
            } else {
                Text("This text is no longer on the clip.")
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textTertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Design.Surface.base.color)
        .toolEdge(.textDesigner)
        // The handles on the picture are those of what is picked, so it
        // stays one of these.
        .onChange(of: shown?.id, initial: true) { _, id in lastShown = id }
        .onChange(of: effects.selectedEffectID, initial: true) { _, picked in
            if let picked, motions.contains(where: { $0.id == picked }) {
                page = .motion
            } else if picked == textID, !motions.isEmpty {
                page = .text
            } else if picked == nil {
                effects.select(effect: page == .motion ? shown?.id ?? textID : textID)
            }
        }
    }

    private func words(_ text: Effect) -> some View {
        TextDesignerWords(text: text) { edited in
            hud.onEdit { $0.editEffect(textID, ofClip: key.clipID, in: key.timelineID) { $0.text = edited } }
        }
    }

    private func show(_ next: Page) {
        page = next
        effects.select(effect: next == .motion ? shown?.id ?? textID : textID)
    }

    @ViewBuilder private func controls(_ motions: [Effect], _ shown: Effect?) -> some View {
        PanelSegmentedPicker(
            name: "Page",
            segments: [
                PanelSegment(value: Page.text, glyph: .text("Text"), name: "Text: the words, their font, paragraph, fill and stroke"),
                PanelSegment(value: Page.motion, glyph: .text("Motion"), name: "Motion: how the letters move"),
            ],
            selection: page
        ) { show($0) }
            .fixedSize()
        if page == .motion, let shown {
            Picker("Motion", selection: Binding(get: { shown.id }, set: { effects.select(effect: $0) })) {
                ForEach(motions) { Text($0.displayName).tag($0.id) }
            }
            .labelsHidden()
            .frame(maxWidth: 200)
            .fixedSize()
            .help("Which of the text\u{2019}s motions is shown. They apply in order, top to bottom.")
            Menu("Add Motion") {
                Section("Keep Moving") { items(TextMotion.moving) }
                Section("Bring In") { items(TextMotion.arriving) }
                Divider()
                Button("Plain Text Behavior") { add(nil, kind: .textBehavior) }
                Button("Plain Text Animator") { add(nil, kind: .textAnimator) }
            }
            .fixedSize()
            .help("Add another motion to the letters, after the ones they have")
            Button("Remove") { remove(shown) }
                .help("Take this motion off the letters")
        }
    }

    private func items(_ motions: [TextMotion]) -> some View {
        ForEach(motions) { motion in
            Button(motion.name) { add(motion) }.help(motion.summary)
        }
    }

    private func add(_ motion: TextMotion?, kind: EffectKind = .textBehavior) {
        var added: UUID?
        hud.history?.nameNextStep("Add \(motion?.name ?? kind.name)")
        hud.onEdit { added = $0.addTextMotion(motion, kind: kind, toText: textID, ofClip: key.clipID, in: key.timelineID) }
        guard let added else { return }
        lastShown = added
        effects.select(effect: added)
    }

    private func remove(_ motion: Effect) {
        let motions = motions, index = motions.firstIndex { $0.id == motion.id } ?? 0
        // The one before it, or else the one after.
        let next = index > 0 ? motions[index - 1].id : motions.dropFirst().first?.id
        hud.history?.nameNextStep("Remove \(motion.displayName)")
        hud.onEdit { $0.removeEffect(motion.id, fromClip: key.clipID, in: key.timelineID) }
        lastShown = next
        effects.select(effect: next ?? textID)
    }
}

/// The ready-made motions as tiles, to start from: each draws what it does
/// on a few letters, and plays while the pointer is over it.
struct TextMotionGallery: View {
    let onPick: (TextMotion) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Design.Space.group) {
                Text("Pick how the letters move. Everything about it can be changed afterward.")
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textSecondary)
                section("Keep Moving", TextMotion.moving)
                section("Bring In", TextMotion.arriving)
            }
            .padding(Design.Space.rail)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func section(_ title: String, _ motions: [TextMotion]) -> some View {
        VStack(alignment: .leading, spacing: Design.Space.close) {
            Text(title)
                .font(Design.Typeface.groupTitle)
                .foregroundStyle(Design.textPrimary)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132, maximum: 180), spacing: Design.Space.step)], alignment: .leading, spacing: Design.Space.step) {
                ForEach(motions) { motion in TextMotionTile(motion: motion) { onPick(motion) } }
            }
        }
    }
}

/// One of the gallery's tiles.
struct TextMotionTile: View {
    let motion: TextMotion
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @State private var isHovered = false

    /// Where a still tile stops: partway in for one that arrives.
    private static let stillTime = 0.42
    /// How long the tile takes to go round.
    private static let length = 1.6

    var body: some View {
        Button(action: action) {
            VStack(spacing: Design.Space.tight) {
                SwiftUI.TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isHovered || reducesMotion)) { context in
                    let time = isHovered && !reducesMotion
                        ? context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.length) : Self.stillTime
                    Canvas { context, size in Self.draw(motion, at: time, size, in: &context) }
                }
                .frame(height: 44)
                Text(motion.name)
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textPrimary)
            }
            .padding(Design.Space.close)
            .frame(maxWidth: .infinity)
            .background(Design.Surface.raised.color, in: RoundedRectangle(cornerRadius: Design.Radius.control))
            .overlay {
                RoundedRectangle(cornerRadius: Design.Radius.control)
                    .strokeBorder(isHovered ? Design.accent : Design.hairline, lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(motion.summary)
        .accessibilityLabel(motion.name)
        .accessibilityHint(motion.summary)
    }

    /// The motion on a few letters, as the renderer places them.
    private static func draw(_ motion: TextMotion, at seconds: Double, _ size: CGSize, in context: inout GraphicsContext) {
        let height = Double(size.height) * 0.5
        guard height > 1 else { return }
        var effect = Effect(kind: motion.kind)
        motion.setUp(&effect, size: height, from: .zero, to: CMTime(value: 1, timescale: 1))
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        guard let animator = TextOutline.Animator(effect, at: time) else { return }
        let outline = TextOutline(
            setting: .init(string: "Letters", fontName: "HelveticaNeue-Medium", size: height),
            center: CGPoint(x: size.width / 2, y: size.height / 2), animators: [animator]
        )
        for piece in outline.pieces(fill: nil, stroke: nil) {
            context.fill(Path(piece.path), with: .color(Design.textPrimary.opacity(piece.opacity)))
        }
    }
}
