import SwiftUI

/// A row of the inspector: a name, its control, and what may follow it (the
/// keyframe buttons). The control is beside the name while it has room
/// there. In a panel too narrow for that it goes under the name at the
/// row's whole width, so a wide one (two numbers, four named choices)
/// doesn't push the panel past its edges.
///
/// A second view is the control and a third the buttons; either may be
/// missing.
struct InspectorRowLayout: Layout {
    /// The least width the control is worth having beside the name. It goes
    /// under it too when it can't be made as narrow as the room is.
    var least: CGFloat = 64
    var spacing: CGFloat = Design.Space.tight
    /// Puts the name by the control's first line rather than its middle.
    var namesFirstLine = false

    /// How wide each part must be, the control as narrow as it goes.
    private struct Widths {
        var name: CGFloat
        var control: CGFloat
        /// With the space before them.
        var buttons: CGFloat
    }

    private func widths(of subviews: Subviews) -> Widths {
        Widths(
            name: subviews[0].sizeThatFits(.unspecified).width,
            control: subviews.count > 1 ? subviews[1].sizeThatFits(ProposedViewSize(width: 0, height: nil)).width : 0,
            buttons: subviews.count > 2 ? subviews[2].sizeThatFits(.unspecified).width + spacing : 0
        )
    }

    private func isBeside(_ widths: Widths, in width: CGFloat) -> Bool {
        widths.name + spacing + max(least, widths.control) + widths.buttons <= width
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count > 1 else { return subviews.first?.sizeThatFits(proposal) ?? .zero }
        let widths = widths(of: subviews)
        let ideal = widths.name + spacing + max(least, subviews[1].sizeThatFits(.unspecified).width) + widths.buttons
        // Never less than it takes, so that what overflows shows in tests.
        let width = max(proposal.width ?? ideal, widths.control, widths.name + widths.buttons)
        let name = subviews[0].sizeThatFits(.unspecified).height
        let buttons = subviews.count > 2 ? subviews[2].sizeThatFits(.unspecified).height : 0
        let beside = isBeside(widths, in: width)
        let room = beside ? width - widths.name - spacing - widths.buttons : width
        let control = subviews[1].sizeThatFits(ProposedViewSize(width: room, height: nil)).height
        return CGSize(width: width, height: beside ? max(name, control, buttons) : max(name, buttons) + Design.Space.tight + control)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count > 1 else {
            subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
            return
        }
        let widths = widths(of: subviews)
        let nameHeight = subviews[0].sizeThatFits(.unspecified).height
        let buttonsHeight = subviews.count > 2 ? subviews[2].sizeThatFits(.unspecified).height : 0
        let beside = isBeside(widths, in: bounds.width)
        // The line the name is on: the whole row, or what is above the control.
        let line = !beside ? max(nameHeight, buttonsHeight)
            : namesFirstLine ? min(bounds.height, Design.PanelControl.height) : bounds.height
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.minY + line / 2), anchor: .leading, proposal: .unspecified)
        if subviews.count > 2 {
            subviews[2].place(at: CGPoint(x: bounds.maxX, y: bounds.minY + line / 2), anchor: .trailing, proposal: .unspecified)
        }
        if beside {
            let room = bounds.width - widths.name - spacing - widths.buttons
            subviews[1].place(
                at: CGPoint(x: bounds.minX + widths.name + spacing, y: bounds.midY), anchor: .leading,
                proposal: ProposedViewSize(width: room, height: nil)
            )
        } else {
            subviews[1].place(
                at: CGPoint(x: bounds.minX, y: bounds.minY + line + Design.Space.tight), anchor: .topLeading,
                proposal: ProposedViewSize(width: bounds.width, height: nil)
            )
        }
    }
}
