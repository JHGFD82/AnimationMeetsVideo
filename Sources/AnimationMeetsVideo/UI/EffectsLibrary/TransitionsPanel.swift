import SwiftUI

/// A transition being dragged from the panel onto a clip. It travels as an
/// `amv-transition:` URL: like scene drags it needs no registered content
/// type (this app runs unbundled), and being a URL rather than text keeps a
/// clip's transition drop target from catching scenes dropped on the
/// timeline.
struct TransitionDragPayload: Transferable {
    private static let scheme = "amv-transition"

    var kind: TransitionKind

    init(kind: TransitionKind) {
        self.kind = kind
    }

    init?(url: URL) {
        guard url.scheme == Self.scheme,
              let kind = TransitionKind(rawValue: String(url.absoluteString.dropFirst(Self.scheme.count + 1)))
        else { return nil }
        self.kind = kind
    }

    var url: URL { URL(string: "\(Self.scheme):\(kind.rawValue)")! }

    /// Starts dragging it, noting its kind for the timeline to show where
    /// it would go.
    @MainActor
    func beginDrag() -> NSItemProvider {
        TransitionDragSession.shared.begin(kind)
        return NSItemProvider(object: url as NSURL)
    }

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: { $0.url }, importing: { url in
            guard let payload = TransitionDragPayload(url: url) else { throw CocoaError(.coderInvalidValue) }
            return payload
        })
    }
}

/// The transitions that can be dragged onto either end of a clip, grouped
/// by what they do to the pictures: a tab of the Effects Library.
struct TransitionsPanel: View {
    var pictures = TransitionLibraryPictures.shared

    private let columns = [GridItem(.adaptive(minimum: 84), spacing: 8)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Design.Space.group) {
                    ForEach(TransitionCategory.allCases) { category in
                        VStack(alignment: .leading, spacing: Design.Space.close) {
                            Text(category.name)
                                .font(Design.Typeface.groupTitle)
                                .foregroundStyle(Design.textSecondary)
                                .accessibilityAddTraits(.isHeader)
                            LazyVGrid(columns: columns, spacing: Design.Space.step) {
                                ForEach(TransitionKind.allCases.filter { $0.category == category }) { kind in
                                    TransitionTile(kind: kind, pictures: pictures)
                                        .onDrag {
                                            TransitionDragPayload(kind: kind).beginDrag()
                                        } preview: {
                                            TransitionTile(kind: kind, pictures: pictures).frame(width: 100)
                                        }
                                }
                            }
                        }
                    }
                }
                .padding(Design.Space.group)
            }
            .sunken(.sunken)

            Text("Drag one onto the start or end of a clip; Audio ones onto a sound clip.")
                .font(Design.Typeface.label)
                .foregroundStyle(Design.textTertiary)
                .padding(.horizontal, Design.Space.group)
                .padding(.vertical, Design.Space.step)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Design.Surface.base.color)
                .overlay(alignment: .top) { Groove() }
        }
        .panelSurface(.base)
        .onAppear { pictures.draw() }
    }
}

/// One kind, partway through between two sample pictures, moving under the
/// pointer; an Audio one, which has no picture, as its symbol.
private struct TransitionTile: View {
    let kind: TransitionKind
    let pictures: TransitionLibraryPictures

    @State private var isHovering = false

    var body: some View {
        VStack(spacing: Design.Space.close) {
            if kind.isAudio {
                Image(systemName: kind.systemImage)
                    .font(Design.Typeface.glyphLarge)
                    .foregroundStyle(isHovering ? Design.textPrimary : Design.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .beveledChip(
                        fill: isHovering ? Design.Surface.floating.color : Design.Surface.overlay.color,
                        radius: Design.Radius.control
                    )
            } else {
                TransitionKindPicture(
                    kind: kind, still: pictures.still(kind), strip: isHovering ? pictures.strip(kind) : nil, shape: 16.0 / 9
                )
                .overlay {
                    RoundedRectangle(cornerRadius: Design.Radius.control, style: .continuous)
                        .strokeBorder(isHovering ? Design.textSecondary : Design.hairline, lineWidth: 1)
                }
            }
            Text(kind.name)
                .font(Design.Typeface.micro)
                .foregroundStyle(isHovering ? Design.textPrimary : Design.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(Design.Space.tight)
        .contentShape(Rectangle())
        .onHover {
            isHovering = $0
            if !kind.isAudio { pictures.feed.play($0 ? kind : nil) }
        }
        .editorAnimation(Design.Motion.select, value: isHovering)
        .help(kind.isAudio ? "\(kind.name): drag onto the start or end of a sound clip" : "\(kind.name): drag onto the start or end of a clip")
        .accessibilityElement(children: .combine)
    }
}
