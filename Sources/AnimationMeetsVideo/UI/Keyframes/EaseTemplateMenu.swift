import AppKit
import SwiftUI

/// The ease templates in a keyframe's menu, in a submenu of their own
/// (docs/ease-templates.md): a list of them by name, which
/// `EaseTemplateSubmenu` shows as the animated browser when the menu
/// opens. The list is what VoiceOver gets, and the keyboard, under the
/// browser.
struct EaseTemplateMenu: View {
    /// What the templates go on: a stretch either side of a keyframe, or
    /// the whole of a transition. Each names the submenu, by which
    /// `EaseTemplateSubmenu` knows it.
    enum Subject: String, CaseIterable {
        case keyframes = "Ease Templates"
        case transition = "Curve Templates"
    }

    var subject = Subject.keyframes
    var templates = EaseTemplate.all
    /// The template, and the side of the keyframe Option picks.
    let onPick: (EaseTemplate, EaseSide) -> Void

    var body: some View {
        Menu(subject.rawValue) {
            ForEach(EaseTemplate.Family.allCases) { family in
                let members = templates.filter { $0.family == family }
                if !members.isEmpty {
                    Section(family.name) {
                        ForEach(members) { template in
                            Button(template.name) { onPick(template, Self.side) }
                                .help(template.detail)
                        }
                    }
                }
            }
        }
    }

    /// The stretch before the keyframe with Option held; but not with
    /// VoiceOver on, whose own keys hold it.
    private static var side: EaseSide {
        NSEvent.modifierFlags.contains(.option) && !NSWorkspace.shared.isVoiceOverEnabled ? .before : .after
    }
}

/// The same browser in a popover, which the keyboard and VoiceOver reach,
/// and which stays open to try one template after another.
struct EaseTemplatePopover: View {
    var subject = EaseTemplateMenu.Subject.keyframes
    var templates = EaseTemplate.all
    /// Whether to ask which side of the keyframe: with several picked the
    /// templates go between them instead.
    var asksSide = true
    let onPick: (EaseTemplate, EaseSide) -> Void
    @State private var side = EaseSide.after

    var body: some View {
        PopoverFrame(width: EaseTemplateGrid.width(for: templates) + 2 * Design.Space.rail, spacing: Design.Space.step) {
            HStack(spacing: Design.Space.step) {
                Text(subject.rawValue)
                    .font(Design.Typeface.groupTitle)
                    .foregroundStyle(Design.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if asksSide {
                    Picker("Stretch", selection: $side) {
                        Text("Before It").tag(EaseSide.before)
                        Text("After It").tag(EaseSide.after)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .help("Which side of the keyframe to put a template on; where there is nothing on that side, it goes on the other")
                }
            }
            EaseTemplateGridView(templates: templates) { template, other in onPick(template, other ? .before : side) }
        }
        .controlSize(.small)
    }
}

/// Opens the templates in a popover, beside the other ease controls of a
/// panel.
struct EaseTemplateButton: View {
    var subject = EaseTemplateMenu.Subject.keyframes
    var templates = EaseTemplate.all
    var asksSide = true
    /// A symbol instead of the word, for a row with little room.
    var isCompact = false
    let onPick: (EaseTemplate, EaseSide) -> Void
    @State private var isOpen = false

    var body: some View {
        Group {
            if isCompact {
                Button { isOpen = true } label: { Image(systemName: "square.grid.2x2") }
                    .buttonStyle(.icon)
                    .accessibilityLabel(subject.rawValue)
                    .help("\(subject.rawValue): ready-made eases, each shown moving")
            } else {
                Button("Templates…") { isOpen = true }
                    .help("Ready-made eases, each shown moving")
            }
        }
        .fixedSize()
        .popover(isPresented: $isOpen) {
            EaseTemplatePopover(subject: subject, templates: templates, asksSide: asksSide, onPick: onPick)
        }
    }
}
