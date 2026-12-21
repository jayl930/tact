import DesignSystem
import SwiftUI
import TactCore

/// True when a settings row is too narrow for its title and a segmented control beside it.
/// The widths are what the row needs for both, in each language.
@MainActor func rowIsNarrow(_ width: CGFloat, english: CGFloat, korean: CGFloat) -> Bool {
    width < (AppLanguage.current == .korean ? korean : english)
}

/// Choices side by side, or a menu where a narrow window has no room for them: side by side they
/// squeezed the row's title to a few letters a line, or made the page wider than the window.
struct SegmentedOrMenu<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [Value]
    let label: String
    let compact: Bool
    var menuWidth: CGFloat = 180
    let title: (Value) -> String

    var body: some View {
        if compact {
            PopUpValue(label: label, value: title(selection), width: menuWidth) {
                ForEach(options, id: \.self) { option in
                    MenuRow(title(option), trailing: option == selection ? "checkmark" : nil) { selection = option }
                }
            }
        } else {
            Segmented(selection: $selection, options: options, title: title)
        }
    }
}

/// A setting's name and its control: side by side where both fit, else the control on its own line
/// under the name, so a narrow window neither cuts the value short nor squeezes the name to a few
/// letters a line. Takes exactly two views, the name first.
struct RowFit: Layout {
    var spacing: CGFloat = Space.medium
    /// The most the name needs beside the control before the two go on separate lines.
    var nameRoom: CGFloat = 150
    var lineGap: CGFloat = Space.small

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else {
            return .zero
        }
        let control = subviews[1].sizeThatFits(.unspecified)
        guard let width = proposal.width else {
            let name = subviews[0].sizeThatFits(.unspecified)
            return CGSize(width: name.width + spacing + control.width, height: max(name.height, control.height))
        }
        if fits(width, control: control, name: subviews[0]) {
            let name = subviews[0].sizeThatFits(ProposedViewSize(width: width - spacing - control.width, height: nil))
            return CGSize(width: width, height: max(name.height, control.height))
        }
        let name = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
        let below = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil))
        return CGSize(width: width, height: name.height + lineGap + below.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else {
            return
        }
        let control = subviews[1].sizeThatFits(.unspecified)
        if fits(bounds.width, control: control, name: subviews[0]) {
            let room = ProposedViewSize(width: bounds.width - spacing - control.width, height: nil)
            subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: room)
            subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: .unspecified)
            return
        }
        let full = ProposedViewSize(width: bounds.width, height: nil)
        let name = subviews[0].sizeThatFits(full)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.minY), anchor: .topLeading, proposal: full)
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + name.height + lineGap), anchor: .topLeading,
                          proposal: full)
    }

    /// A short name needs only its own width; a long one, or one with a note, wraps within `nameRoom`.
    private func fits(_ width: CGFloat, control: CGSize, name: LayoutSubview) -> Bool {
        control.width + spacing + min(name.sizeThatFits(.unspecified).width, nameRoom) <= width
    }
}
