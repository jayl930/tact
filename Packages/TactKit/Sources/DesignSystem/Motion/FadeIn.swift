import SwiftUI

/// Fades in when it appears, like the buttons that take another's place in a header.
private struct FadeIn: ViewModifier {
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .onAppear {
                withAnimation(Motion.swap) { shown = true }
            }
    }
}

extension View {
    /// Fades in over `Motion.swap` when it appears.
    public func fadesIn() -> some View {
        modifier(FadeIn())
    }
}
