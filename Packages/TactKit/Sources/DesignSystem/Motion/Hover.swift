import SwiftUI

extension View {
    /// Keeps `hovering` true while the pointer is over this view. What the view draws from it comes in
    /// quickly and goes a little softer (`Motion.hovering`), so a pointer sweeping a list leaves a calm
    /// trail.
    public func tracksHover(_ hovering: Binding<Bool>) -> some View {
        onHover { hovering.wrappedValue = $0 }
            .animation(Motion.hovering(hovering.wrappedValue), value: hovering.wrappedValue)
    }
}
