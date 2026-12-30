import DesignSystem
import SwiftUI

extension View {
    /// The menu of the enclosing `floatingMenu` hangs from this view while `open`.
    func menuAnchor(_ open: Bool) -> some View {
        anchorPreference(key: MenuAnchorKey.self, value: .bounds) { open ? $0 : nil }
    }

    /// Shows a menu under the view marked with `menuAnchor`, over an area that closes it on a click
    /// anywhere else. `content` gets the height there is below that view. A `trailing` menu lines up
    /// with the anchor's right edge, so a button at the end of a column keeps its menu in that column.
    func floatingMenu(
        width: CGFloat,
        trailing: Bool = false,
        close: @escaping () -> Void,
        @ViewBuilder content: @escaping (_ height: CGFloat) -> some View
    ) -> some View {
        overlayPreferenceValue(MenuAnchorKey.self, alignment: .topLeading) { anchor in
            GeometryReader { space in
                ZStack(alignment: .topLeading) {
                    if let anchor {
                        let frame = space[anchor]
                        Button(action: close) { Color.clear.contentShape(Rectangle()) }
                            .buttonStyle(.plain)
                            .accessibilityHidden(true)
                        MenuPanel(width: width, padded: false, close: close) {
                            content(space.size.height - frame.maxY - 20)
                        }
                        .offset(x: max(8, min(trailing ? frame.maxX - width : frame.minX, space.size.width - width - 8)), y: frame.maxY + 6)
                        .transition(Motion.menu(anchor: .top))
                    }
                }
                .animation(Motion.menuIn, value: anchor != nil)
            }
        }
        // A menu further out must not open for this one's anchor.
        .transformPreference(MenuAnchorKey.self) { $0 = nil }
    }
}

/// The window's one menu, opened from any view with `tactMenu` and drawn by `menuHost` at the root of
/// the window, over everything and outside any clipping.
struct MenuPresentation {
    let anchor: Anchor<CGRect>
    let width: CGFloat
    /// Its right edge lines up with the view's, for a value at the end of a row.
    var trailing = false
    /// With less than this under the view it opens upward, if there is more room above.
    let room: CGFloat
    let close: () -> Void
    let content: (_ height: CGFloat) -> AnyView
}

private struct MenuPresentationKey: PreferenceKey {
    static var defaultValue: MenuPresentation? { nil }

    static func reduce(value: inout MenuPresentation?, nextValue: () -> MenuPresentation?) {
        value = value ?? nextValue()
    }
}

extension View {
    /// While `isPresented`, the window's menu hangs from this view. Picking a `MenuRow` closes it, as
    /// do a click elsewhere and Esc.
    /// - Parameter room: The height under which it opens upward, if there is more room above.
    func tactMenu(isPresented: Binding<Bool>, width: CGFloat = 220, trailing: Bool = false, room: CGFloat = 160,
                  @ViewBuilder content: @escaping (_ height: CGFloat) -> some View) -> some View {
        anchorPreference(key: MenuPresentationKey.self, value: .bounds) { anchor in
            guard isPresented.wrappedValue else {
                return nil
            }
            return MenuPresentation(anchor: anchor, width: width, trailing: trailing, room: room,
                                    close: { isPresented.wrappedValue = false },
                                    content: { height in AnyView(content(height)) })
        }
    }

    /// Esc does `action`, unless a menu of something in this view is open: Esc closes that one first.
    func onEscapeUnderMenus(perform action: @escaping () -> Void) -> some View {
        backgroundPreferenceValue(MenuPresentationKey.self) { menu in
            Color.clear.onEscape(menu == nil, perform: action)
        }
    }

    /// Draws the menu that is open somewhere below. Goes once, at the root of the window.
    /// - Parameter shows: Told whether a menu is open, at first and each time that changes.
    func menuHost(shows: @escaping (Bool) -> Void = { _ in }) -> some View {
        overlayPreferenceValue(MenuPresentationKey.self, alignment: .topLeading) { menu in
            GeometryReader { space in
                ZStack(alignment: .topLeading) {
                    if let menu {
                        let frame = space[menu.anchor]
                        // Below the view, or above it when there is no room below. It grows from the view
                        // itself: the frame it scales in spans the window, so a plain .top would pull a
                        // menu at the right edge in from the left.
                        let below = space.size.height - frame.maxY - 20
                        let upward = below < menu.room && frame.minY > below
                        Button(action: menu.close) { Color.clear.contentShape(Rectangle()) }
                            .buttonStyle(.plain)
                            .accessibilityHidden(true)
                        MenuPanel(width: menu.width, close: menu.close) {
                            menu.content(upward ? frame.minY - 20 : below)
                        }
                        .padding(.leading, max(8, min(menu.trailing ? frame.maxX - menu.width : frame.minX, space.size.width - menu.width - 8)))
                        .frame(width: space.size.width, height: max(0, upward ? frame.minY - 6 : space.size.height - frame.maxY - 6),
                               alignment: upward ? .bottomLeading : .topLeading)
                        .offset(y: upward ? 0 : frame.maxY + 6)
                        .transition(Motion.menu(anchor: UnitPoint(x: space.size.width > 0 ? frame.midX / space.size.width : 0.5,
                                                        y: upward ? 1 : 0)))
                    }
                }
                .animation(Motion.menuIn, value: menu != nil)
                .onChange(of: menu != nil, initial: true) { _, open in shows(open) }
            }
        }
    }
}

/// A menu that scrolls when there are more folders than fit.
struct ScrollingMenu<Content: View>: View {
    let height: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0, content: content)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: min(320, height))
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// How every menu looks: radius 10, one shadow, rows of 28. VoiceOver stays inside it
/// while it is open; Esc closes it.
struct MenuPanel<Content: View>: View {
    let width: CGFloat
    /// Off for content that sets its own inner margin.
    var padded = true
    let close: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .padding(padded ? Space.tight : 0)
        .frame(width: width, alignment: .leading)
        .menuSurface()
        .environment(\.closeMenu, close)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .background {
            Button("", action: close).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
        }
    }
}

extension EnvironmentValues {
    /// Closes the menu a row is in. Nothing outside a menu.
    @Entry var closeMenu: (() -> Void)?
}

/// A line between groups of menu rows.
struct MenuDivider: View {
    var body: some View {
        Hairline().padding(.vertical, Space.tight).padding(.horizontal, Space.tight)
    }
}

/// Where the open menu hangs from; nil while it is closed.
private struct MenuAnchorKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

extension String {
    /// This name with the letters that were typed to find it marked, like the words found in a transcript.
    func marking(_ typed: String) -> AttributedString {
        var text = AttributedString(self)
        if !typed.isEmpty, let range = text.range(of: typed, options: .caseInsensitive) {
            text[range].swiftUI.backgroundColor = Palette.found
        }
        return text
    }
}

/// One line of a menu. Picking it closes the menu it is in.
struct MenuRow<Icon: View>: View {
    let title: String
    /// Small grey text before the end, such as what a choice would read.
    var detail: String?
    var muted = false
    /// A small symbol at the end: what is picked, or that more follows.
    var trailing: String?
    /// Keeps the menu open: the row changes in place or opens more of the same menu.
    var stays = false
    /// Delete and the like, in the warning color.
    var danger = false
    /// What was typed to find it, marked in its title.
    var typed = ""
    /// Shaded as under the pointer: the row Return picks.
    var lit = false
    let action: () -> Void
    @ViewBuilder let icon: () -> Icon
    @Environment(\.closeMenu) private var closeMenu
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        HoverRow(radius: 6, selected: false, lit: lit) {
            if !stays, trailing != "chevron.right" {
                closeMenu?()
            }
            action()
        } content: {
            HStack(spacing: 9) {
                icon().foregroundStyle(Palette.secondary)
                Text(title.marking(typed))
                    .textRole(.body)
                    .foregroundStyle(danger ? Palette.warning : muted || !enabled ? Palette.secondary : Palette.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let detail {
                    Text(detail)
                        .textRole(.small)
                        .monospacedDigit()
                        .foregroundStyle(Palette.dim)
                        .lineLimit(1)
                }
                if let trailing {
                    Image(systemName: trailing)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Palette.secondary)
                        .accessibilityHidden(trailing == "chevron.right")
                }
            }
            .padding(.horizontal, Space.small)
            .frame(height: Metrics.control)
        }
        .accessibilityAddTraits(trailing == "checkmark" ? .isSelected : [])
    }
}

extension MenuRow where Icon == EmptyView {
    init(_ title: String, detail: String? = nil, muted: Bool = false, trailing: String? = nil, stays: Bool = false,
         danger: Bool = false, action: @escaping () -> Void) {
        self.init(title: title, detail: detail, muted: muted, trailing: trailing, stays: stays, danger: danger, action: action) {
            EmptyView()
        }
    }
}
