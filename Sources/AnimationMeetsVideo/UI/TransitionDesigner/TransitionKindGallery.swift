import SwiftUI

/// Every kind of transition as a picture of it halfway between the two
/// pictures it is on, under the names of the transitions panel's groups.
/// The one there now is raised. Under the pointer one plays, with the
/// transition's own curve; a click puts it there, keeping the length, the
/// curve and the settings the two kinds share.
struct TransitionKindGallery: View {
    let hud: KeyframeGraphHUDs
    let key: KeyframeDesignerKey
    let edge: TransitionEdge
    let transition: ClipTransition
    let feed: TransitionFeed

    private struct Group: Identifiable {
        let category: TransitionCategory
        let kinds: [TransitionKind]

        var id: TransitionCategory { category }
    }

    private static let groups: [Group] = TransitionCategory.allCases
        .map { category in Group(category: category, kinds: TransitionPreview.kinds.filter { $0.category == category }) }
        .filter { !$0.kinds.isEmpty }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Design.Space.group) {
                ForEach(Self.groups) { group in
                    VStack(alignment: .leading, spacing: Design.Space.close) {
                        Text(group.category.name)
                            .font(Design.Typeface.groupTitle)
                            .foregroundStyle(Design.textSecondary)
                            .accessibilityAddTraits(.isHeader)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92, maximum: 132), spacing: Design.Space.close)], alignment: .leading, spacing: Design.Space.close) {
                            ForEach(group.kinds) { kind in
                                TransitionKindTile(
                                    kind: kind, still: feed.stills.output?[kind], strip: feed.strip.output.flatMap { $0.kind == kind ? $0 : nil },
                                    shape: feed.shape, curve: transition.curve, isOn: kind == transition.kind,
                                    onHover: { feed.play($0 ? kind : nil) }, action: { set(kind) }
                                )
                            }
                        }
                    }
                }
            }
            .padding(Design.Space.rail)
        }
    }

    private func set(_ kind: TransitionKind) {
        guard kind != transition.kind else { return }
        let key = key, edge = edge
        hud.onEdit { $0.setTransitionKind(kind, at: edge, of: key.clipID, in: key.timelineID) }
    }
}

/// One kind: its picture over its name.
struct TransitionKindTile: View {
    let kind: TransitionKind
    /// Nil until the pictures have been read.
    let still: TransitionPreview.Picture?
    /// It moving, once that is drawn.
    let strip: TransitionPreview.Strip?
    /// The frame's width over its height.
    let shape: CGFloat
    let curve: TransitionCurve
    let isOn: Bool
    let onHover: (Bool) -> Void
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                TransitionKindPicture(kind: kind, still: still, strip: isHovered ? strip : nil, shape: shape, curve: curve)
                    .overlay {
                        RoundedRectangle(cornerRadius: Design.Radius.control, style: .continuous)
                            .strokeBorder(isOn ? Design.accent : Design.hairline, lineWidth: isOn ? 2 : 1)
                    }
                Text(kind.name)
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
        .onHover {
            isHovered = $0
            onHover($0)
        }
        .help(isOn ? "\(kind.name), the transition here now" : "Change it to \(kind.name), keeping its length and curve")
        .accessibilityLabel(kind.name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A kind partway through, or going round while it has a `strip` and motion
/// isn't reduced; its symbol until its picture is drawn.
struct TransitionKindPicture: View {
    let kind: TransitionKind
    let still: TransitionPreview.Picture?
    var strip: TransitionPreview.Strip?
    /// The frame's width over its height.
    let shape: CGFloat
    var curve = TransitionCurve.linear

    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    /// How long it takes to go round, in seconds, resting at each end.
    private static let length = 2.0
    private static let rest = 0.3

    var body: some View {
        let moves = strip != nil && !reducesMotion
        SwiftUI.TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moves)) { context in
            let shown = moves ? strip?.picture(at: progress(at: context.date)) : still
            ZStack {
                Design.Surface.well.color
                if let image = shown?.image {
                    Image(decorative: image, scale: 1).resizable().interpolation(.high)
                } else {
                    Image(systemName: kind.systemImage).foregroundStyle(Design.textTertiary)
                }
            }
        }
        .aspectRatio(shape, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: Design.Radius.control, style: .continuous))
    }

    private func progress(at date: Date) -> Double {
        let time = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.length)
        return curve.value(at: (time - Self.rest) / (Self.length - 2 * Self.rest))
    }
}
