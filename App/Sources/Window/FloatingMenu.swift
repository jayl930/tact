import DesignSystem
import SwiftUI

extension View {
    /// The menu of the enclosing `floatingMenu` hangs from this view while `open`.
    func menuAnchor(_ open: Bool) -> some View {
        anchorPreference(key: MenuAnchorKey.self, value: .bounds) { open ? $0 : nil }
    }

    /// Shows a menu under the view marked with `menuAnchor`, over an area that closes it on a click
    /// anywhere else. `content` gets the height there is below that view.
    func floatingMenu(
        width: CGFloat,
        close: @escaping () -> Void,
        @ViewBuilder content: @escaping (_ height: CGFloat) -> some View
    ) -> some View {
        overlayPreferenceValue(MenuAnchorKey.self, alignment: .topLeading) { anchor in
            if let anchor {
                GeometryReader { space in
                    let frame = space[anchor]
                    ZStack(alignment: .topLeading) {
                        Button(action: close) { Color.clear.contentShape(Rectangle()) }
                            .buttonStyle(.plain)
                            .accessibilityHidden(true)
                        content(space.size.height - frame.maxY - 20)
                            .frame(width: width)
                            .background(Palette.menu, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.hairline))
                            .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
                            .offset(x: max(8, min(frame.minX, space.size.width - width - 8)), y: frame.maxY + 6)
                    }
                }
                .background {
                    // Esc closes it too.
                    Button("", action: close).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
                }
            }
        }
        // A menu further out must not open for this one's anchor.
        .transformPreference(MenuAnchorKey.self) { $0 = nil }
    }
}

/// Where the open menu hangs from; nil while it is closed.
private struct MenuAnchorKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

/// One line of a floating menu.
struct MenuRow<Icon: View>: View {
    let title: String
    var muted = false
    /// A small symbol at the end: what is picked, or that more follows.
    var trailing: String?
    let action: () -> Void
    @ViewBuilder let icon: () -> Icon

    var body: some View {
        HoverRow(radius: 6, selected: false, action: action) {
            HStack(spacing: 9) {
                icon().foregroundStyle(Palette.secondary)
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(muted ? Palette.secondary : Palette.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let trailing {
                    Image(systemName: trailing)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Palette.secondary)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
        }
    }
}
