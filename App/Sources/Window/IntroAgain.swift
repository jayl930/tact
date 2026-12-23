import AppKit
import DesignSystem
import SwiftUI

/// The first run's cards once more, over the page, from the ? beside Settings. ×, Esc, the last card's
/// button and any page in the sidebar close it, and the page under it is as it was.
struct IntroAgain: View {
    let close: () -> Void

    var body: some View {
        SetupIntro(ready: true, again: true, skip: close, finish: close) { EmptyView() }
            .padding(IntroMetrics.margins)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // Nothing of the page under it shows through or takes a click.
            .background(Palette.background)
            .contentShape(Rectangle())
            .overlay(alignment: .topTrailing) {
                ActionButton(tr("Close", "닫기"), systemImage: "xmark", kind: .quiet, iconOnly: true, action: close).padding(14)
            }
            .onEscapeUnderMenus(perform: close)
            .accessibilityElement(children: .contain)
    }
}

/// The ? at the end of the Settings row in the sidebar: drawn like the tabs' icons and highlighted like a
/// tab. A second click closes the cards again.
struct IntroButton: View {
    /// What the sidebar's highlight is on while the cards are open.
    static let id = "intro"

    @Environment(Navigation.self) private var navigation
    let selected: Bool
    @Binding var hovering: Bool

    var body: some View {
        Button {
            navigation.choosingFilter = false
            navigation.addingFavorite = false
            navigation.showsIntro.toggle()
            // Pressed without a click, a field on the page would keep the keyboard, and its Esc, under the cards.
            NSApp.windows.first { $0.identifier == MainWindowController.id }?.makeFirstResponder(nil)
        } label: {
            Image(systemName: "questionmark.circle")
                .frame(width: 16)
                .textRole(.body)
                .foregroundStyle(selected ? Palette.text : Palette.secondary)
                .padding(.horizontal, 8)
                .frame(height: 30)
                .background { RowBackground(selected: selected, hovering: hovering, color: Palette.sidebarSelected, radius: 7) }
                .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle(radius: 7))
        .onHover { hovering = $0 }
        .animation(Motion.hovering(hovering), value: hovering)
        .help(tr("Show the intro again", "소개 다시 보기"))
        .accessibilityLabel(tr("Show the intro again", "소개 다시 보기"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
