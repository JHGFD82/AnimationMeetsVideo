import SwiftUI

extension View {
    /// A file's name in the Assets tab (an episode's, a film's or any
    /// other's) set in a box with room around it: a larger place to click
    /// than the text alone, and, while the file is selected, filled and
    /// outlined in the selection's blue, so a selection shows at a glance
    /// even where its thumbnails are hidden.
    func fileNameBox(isSelected: Bool) -> some View {
        padding(.horizontal, FileNameBox.inset.width)
            .padding(.vertical, FileNameBox.inset.height)
            .background {
                RoundedRectangle(cornerRadius: Design.Radius.control, style: .continuous)
                    .fill(isSelected ? Design.accent.opacity(0.22) : .clear)
            }
            .overlay {
                RoundedRectangle(cornerRadius: Design.Radius.control, style: .continuous)
                    .strokeBorder(isSelected ? Design.accent : .clear, lineWidth: 1)
            }
            // Out by its own padding, so the name stays where it was and
            // lines up with the strips under it.
            .padding(.horizontal, -FileNameBox.inset.width)
            .padding(.vertical, -FileNameBox.inset.height)
            .contentShape(Rectangle().inset(by: -FileNameBox.inset.width))
    }
}

enum FileNameBox {
    /// How far the box reaches past the name on each side.
    static let inset = CGSize(width: 8, height: 4)
}
