import CoreMedia
import SwiftUI

/// What a layer header's mask menus do.
struct LayerMaskActions {
    var onSetSource: (LayerMask.Source?) -> Void = { _ in }
    var onSetMode: (MatteMode) -> Void = { _ in }
    var onSetShowsAsMask: (Bool) -> Void = { _ in }
}

/// The choices of the layer that masks this one, and how: the contents of a
/// header's Masked By menu, and of the icon that says it is masked.
struct LayerMaskMenuItems: View {
    let summary: LayerMaskSummary
    let actions: LayerMaskActions

    var body: some View {
        Toggle("None", isOn: picked(nil))
        Toggle(
            summary.aboveName.map { "Layer Above (\($0))" } ?? "Layer Above",
            isOn: picked(.above)
        )
        .disabled(summary.aboveName == nil && summary.mask?.source != .above)
        if !summary.choices.isEmpty {
            Divider()
            ForEach(summary.choices) { choice in
                Toggle(choice.name, isOn: picked(.layer(choice.id)))
            }
        }
        if let mask = summary.mask {
            Divider()
            ForEach(MatteMode.allCases) { mode in
                Toggle(mode.name, isOn: Binding(get: { mask.mode == mode }, set: { _ in actions.onSetMode(mode) }))
            }
        }
    }

    private func picked(_ source: LayerMask.Source?) -> Binding<Bool> {
        Binding(get: { summary.mask?.source == source }, set: { _ in actions.onSetSource(source) })
    }
}

/// The icons in a layer's header that say it is masked, and that it masks
/// others, each a menu of what can be changed about it.
struct LayerMaskIcons: View {
    let summary: LayerMaskSummary
    let displayName: String
    let actions: LayerMaskActions
    /// Read only while the layer has stretches without its mask.
    var playhead: PlayheadState?

    var body: some View {
        if let text = summary.maskedByText {
            let gap = summary.gaps.isEmpty ? nil : playhead.flatMap { summary.gapText(at: $0.time) }
            Menu {
                LayerMaskMenuItems(summary: summary, actions: actions)
            } label: {
                icon(gap == nil ? "circle.lefthalf.filled" : "exclamationmark.circle", isOn: summary.maskName != nil && !summary.isMaskHidden)
            }
            .modifier(HeaderMenuStyle())
            .help(gap.map { "\(text). \($0)." } ?? "\(text).")
            .accessibilityLabel("Mask of \(displayName)")
            .accessibilityValue(gap.map { "\(text). \($0)" } ?? text)
        }
        if let text = summary.masksText {
            Menu {
                Toggle("Also Show", isOn: Binding(get: { summary.showsAsMask }, set: { actions.onSetShowsAsMask($0) }))
            } label: {
                icon(summary.showsAsMask ? "theatermasks" : "theatermasks.fill", isOn: true)
            }
            .modifier(HeaderMenuStyle())
            .help("\(text).")
            .accessibilityLabel("\(displayName) masks other layers")
            .accessibilityValue(text)
        }
    }

    private func icon(_ name: String, isOn: Bool) -> some View {
        Image(systemName: name)
            .font(Design.Typeface.label)
            .foregroundStyle(isOn ? Design.accent : Design.textTertiary)
            .frame(width: 18, height: 18)
            .contentShape(Rectangle())
    }

    private struct HeaderMenuStyle: ViewModifier {
        func body(content: Content) -> some View {
            content.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        }
    }
}
