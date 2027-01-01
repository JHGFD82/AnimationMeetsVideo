import AppKit
import SwiftUI

/// Where a draft card stands over the editor (see `DraftCard`): the editor
/// dimmed, and the card along the bottom of the window, as wide as it,
/// standing as tall as the person dragged its grip, always leaving the top
/// of the editor, with the viewer, in sight. It slides up when it opens
/// and down when it closes, unless motion is reduced. Nothing is drawn
/// without a card.
struct DraftCardStage: View {
    let card: DraftCard?
    /// The editor's viewer, whose picture stays lit under the card: what is
    /// made in it shows there.
    var viewer: ViewerCanvasState?

    /// What the card always leaves above it: the editor's header and some
    /// of the viewer.
    static let roomAbove: CGFloat = 160

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .bottom) {
                if let card {
                    dim(card, in: proxy.frame(in: .global))
                        .transition(.opacity)
                    let maximum = max(card.minimumHeight, proxy.size.height - Self.roomAbove)
                    DraftCardChrome(card: card)
                        .environment(\.isInDraftCard, true)
                        .frame(height: min(card.displayedHeight, maximum))
                        .background {
                            UnevenRoundedRectangle(topLeadingRadius: Design.Radius.sheet, topTrailingRadius: Design.Radius.sheet, style: .continuous)
                                .fill(Design.Surface.base.color)
                                .shadow(color: .black.opacity(0.5), radius: 24, y: -4)
                                .decorative()
                        }
                        // Where it is, for the block to leave its input be.
                        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame in
                            card.frame = frame
                            if card.top != frame.minY { card.top = frame.minY }
                        }
                        .background(WindowReader { window in card.attach(to: window) })
                        .padding(.horizontal, Design.Space.step)
                        .id(ObjectIdentifier(card))
                        .transition(.move(edge: .bottom))
                        .onChange(of: maximum, initial: true) { _, maximum in card.maximumHeight = maximum }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottom)
        }
        // A card closed leaves the editor to work in at once: its dim takes
        // clicks until it has faded, which now and then it never did.
        .allowsHitTesting(card != nil)
        .animation(Design.Motion.respecting(Design.Motion.panel), value: card.map(ObjectIdentifier.init))
    }

    /// The editor behind the card, which takes no input meanwhile. Its
    /// clicks never reach it (`WindowInputBlock` takes them, and gives the
    /// card the keyboard); this is for VoiceOver, and keeps SwiftUI's
    /// hovering off the editor.
    /// What the card works on (`liveFrame`) shows through it, undimmed, and
    /// so does the picture, which takes no input unless it is that.
    private func dim(_ card: DraftCard, in stage: CGRect) -> some View {
        func inStage(_ frame: CGRect) -> CGRect { frame.isNull ? .null : frame.offsetBy(dx: -stage.minX, dy: -stage.minY) }
        let live = inStage(card.liveFrame)
        let lit = Self.lit(live: card.liveFrame, picture: viewer?.previewFrame ?? .null)
        let assets = inStage(card.assetsFrame)
        return DimAround(holes: [inStage(lit), assets]).fill(.black.opacity(0.32), style: FillStyle(eoFill: true))
            .contentShape(DimAround(holes: [live, assets]), eoFill: true)
            .onTapGesture { card.focus() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(card.name) is open")
            .accessibilityHint("Editing waits until it closes. Scroll and zoom the timeline to look along it.")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { card.focus() }
    }
}

extension DraftCardStage {
    /// What is left undimmed: the panel the card works on, else the picture.
    static func lit(live: CGRect, picture: CGRect) -> CGRect { live.isNull ? picture : live }
}

/// All of a rectangle but `holes`, which don't overlap, filled even-odd.
private struct DimAround: Shape {
    let holes: [CGRect]

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        for hole in holes where !hole.isNull { path.addRect(hole.intersection(rect)) }
        return path
    }
}

/// The card's grip and title over the draft editor itself.
struct DraftCardChrome: View {
    let card: DraftCard

    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: Design.Radius.sheet, topTrailingRadius: Design.Radius.sheet, style: .continuous)
        VStack(spacing: 0) {
            DraftCardGrip(card: card)
            Design.hairline.frame(height: 1)
            card.content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Design.Surface.base.color)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(Design.bevelEdge, lineWidth: 1)
                .decorative()
        }
        .preferredColorScheme(.dark)
        .tint(Design.accent)
        .focusedSceneValue(\.openDesigner, OpenDesigner(name: card.name))
    }
}

/// The strip along the card's top: its title, the grip to drag it taller
/// or shorter (↑ and ↓ too, with the grip focused, and VoiceOver's adjust),
/// and at its right, in the same place in every designer, the ways out:
/// Undo, Redo, Cancel and Done. A card with none has a close button.
struct DraftCardGrip: View {
    let card: DraftCard
    /// The height it drags, for a card whose panel keeps its own (the
    /// Pattern Designer's, where the timeline is); else the card's.
    var height: Binding<CGFloat>? = nil

    /// The height the drag began at, and where the pointer was then, on
    /// the screen: the card moves under the pointer as it resizes, so the
    /// card's own coordinates would move with it.
    @State private var dragStart: (height: CGFloat, y: CGFloat)?
    @State private var isHovering = false
    @FocusState private var isFocused: Bool

    /// How far a key press or VoiceOver's adjust moves the card's top.
    private static let step: CGFloat = 40

    var body: some View {
        HStack(spacing: Design.Space.step) {
            Text(card.title)
                .font(Design.Typeface.panelTitle)
                .foregroundStyle(Design.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            grip
            ways.frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, Design.Space.rail)
        .frame(height: DraftCard.gripHeight)
        .background(Design.Surface.raised.color)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .pointerStyle(.rowResize)
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { _ in
                    // Up the screen is taller.
                    let y = NSEvent.mouseLocation.y
                    let start = dragStart ?? (shownHeight, y)
                    dragStart = start
                    resize(to: start.height + y - start.y)
                }
                .onEnded { _ in
                    dragStart = nil
                    if height == nil { card.keepHeight() }
                }
        )
        .help("Drag to make the card taller or shorter")
    }

    @ViewBuilder private var ways: some View {
        if let exits = card.exits {
            exits
                .controlSize(.small)
                .font(Design.Typeface.label)
                .fixedSize()
                // The strip's pointer is for dragging it.
                .pointerStyle(.default)
        } else {
            Button(action: card.onClose) {
                Image(systemName: Design.Symbol.close)
            }
            .buttonStyle(.icon)
            .help("Close (⌘W)")
            .accessibilityLabel("Close \(card.name)")
        }
    }

    private var grip: some View {
        Capsule()
            .fill(isHovering || isFocused || dragStart != nil ? Design.textSecondary : Design.textTertiary.opacity(0.5))
            .frame(width: 36, height: 4)
            .padding(.vertical, Design.Space.close)
            .padding(.horizontal, Design.Space.step)
            .contentShape(Rectangle())
            .focusable()
            .focused($isFocused)
            .onKeyPress(.upArrow) { resize(by: Self.step) }
            .onKeyPress(.downArrow) { resize(by: -Self.step) }
            .claimsKeys([.upArrow, .downArrow], while: $isFocused)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(card.name) height")
            .accessibilityValue("\(Int(shownHeight)) points")
            .accessibilityHint("Adjust to make the card taller or shorter")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: _ = resize(by: Self.step)
                case .decrement: _ = resize(by: -Self.step)
                @unknown default: break
                }
            }
    }

    private var shownHeight: CGFloat { height?.wrappedValue ?? card.displayedHeight }

    private func resize(to tall: CGFloat) {
        if let height { height.wrappedValue = tall } else { card.resize(to: tall) }
    }

    private func resize(by delta: CGFloat) -> KeyPress.Result {
        resize(to: shownHeight + delta)
        if height == nil { card.keepHeight() }
        return .handled
    }
}

/// A panel of the window's own drawn as the designers' cards are, rounded
/// at the top and set in from the window's sides: the Pattern Designer's,
/// where the timeline is. The same views with or without it, so the
/// timeline isn't made again as it opens.
struct InPlaceCard: ViewModifier {
    let isShown: Bool

    func body(content: Content) -> some View {
        let radius = isShown ? Design.Radius.sheet : 0
        let shape = UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius, style: .continuous)
        content
            .background(Design.Surface.base.color.opacity(isShown ? 1 : 0))
            .clipShape(shape)
            .overlay { shape.strokeBorder(Design.bevelEdge, lineWidth: 1).opacity(isShown ? 1 : 0).decorative() }
            .padding(.horizontal, isShown ? Design.Space.step : 0)
            .padding(.top, isShown ? Design.Space.tight : 0)
            .background(Design.Surface.base.color.opacity(isShown ? 1 : 0))
    }
}
