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
            .background {
                Button("", action: close).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
            }
            .accessibilityElement(children: .contain)
    }
}

/// The ? beside Settings in the sidebar. A second click closes the cards again.
struct IntroButton: View {
    /// What the sidebar's highlight is on while the cards are open.
    static let id = "intro"

    @Environment(Navigation.self) private var navigation
    let selected: Bool
    @State private var hovering = false

    var body: some View {
        Button {
            navigation.choosingFilter = false
            navigation.addingFavorite = false
            navigation.showsIntro.toggle()
        } label: {
            Image(systemName: "questionmark.circle")
                .textRole(.body)
                .foregroundStyle(selected || hovering ? Palette.text : Palette.secondary)
                .frame(width: 30, height: 30)
                .background { RowBackground(selected: selected, hovering: hovering, color: Palette.sidebarSelected, radius: 7) }
                .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle(radius: 7))
        .onHover { hovering = $0 }
        .animation(Motion.hovering(hovering), value: hovering)
        .help(tr("Show the intro again", "소개 다시 보기"))
        .accessibilityLabel(tr("Show the intro again", "소개 다시 보기"))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .zIndex(selected ? -1 : 0)
    }
}
