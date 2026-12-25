import SwiftUI

public extension View {
    /// The surface of what floats over a page, a menu or a panel: a filled card behind this view, with
    /// its shadow, and a hairline around it. The shadow is the card's alone: on the whole view, every
    /// field, tab and digit in it cast one too.
    func menuSurface(_ fill: Color = Palette.menu) -> some View {
        background {
            RoundedRectangle(cornerRadius: Radius.card)
                .fill(fill)
                .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
        }
        .overlay { RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Palette.hairline) }
    }
}
