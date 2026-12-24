import SwiftUI

extension View {
    /// Keeps `hovering` true while the pointer is over this view. What the view draws from it comes in
    /// quickly and goes a little softer (`Motion.hovering`), so a pointer sweeping a list leaves a calm
    /// trail. For a state that is drawn outside this view, see `reportsHover(to:)`.
    public func tracksHover(_ hovering: Binding<Bool>) -> some View {
        onHover { hovering.wrappedValue = $0 }
            .animation(Motion.hovering(hovering.wrappedValue), value: hovering.wrappedValue)
    }

    /// The same for a state that is drawn outside this view, like the outline of the box a button sits
    /// in. The animation of `tracksHover` reaches only what is inside the view, so such an outline
    /// changed in one frame. Here the pointer's change itself is animated, and whatever reads `hovering`
    /// eases with it. A value the code sets by itself still changes at once, like Record's when the
    /// button turns into the recorder.
    public func reportsHover(to hovering: Binding<Bool>) -> some View {
        onHover { on in
            withAnimation(Motion.hovering(on)) { hovering.wrappedValue = on }
        }
    }

    /// Draws this view's text in `over` while `hovering` and in `rest` otherwise, easing between the two
    /// like any hover. Only the colour is animated: the text gets a new one on every frame and is never
    /// animated itself, so it keeps its own way of changing, like a word that slides to the next one or a
    /// title that changes weight at once.
    ///
    /// A `foregroundStyle` in a scoped animation does not do this: the style reaches the text through the
    /// environment, which that animation leaves alone, and the colour changed in one frame.
    public func hoverTint(_ hovering: Bool, rest: Color, over: Color) -> some View {
        modifier(HoverTint(hovering: hovering, rest: rest, over: over))
    }
}

/// Holds how far the colour is from `rest` to `over`, and moves that amount once the pointer has come or
/// gone: in an update of its own, so nothing the view changes together with its hover is animated by it.
private struct HoverTint: ViewModifier {
    let hovering: Bool
    let rest: Color
    let over: Color
    @State private var amount: Double

    init(hovering: Bool, rest: Color, over: Color) {
        self.hovering = hovering
        self.rest = rest
        self.over = over
        _amount = State(initialValue: hovering ? 1 : 0)
    }

    func body(content: Content) -> some View {
        content
            .modifier(Tint(amount: amount, rest: rest, over: over))
            // Given here, right at the colour, and not by the change that moves the amount: a view
            // around this one that stops animations, as a segmented control does for its titles, then
            // does not stop the colour's.
            .animation(Motion.hovering(hovering), value: amount)
            .onChange(of: hovering) { _, on in amount = on ? 1 : 0 }
    }
}

/// The colour `amount` of the way from `rest` to `over`, handed down as the foreground style. The amount
/// is what is animated, so the text below gets a new colour on every frame and no animation of its own.
private struct Tint: ViewModifier, Animatable {
    var amount: Double
    let rest: Color
    let over: Color

    nonisolated var animatableData: Double {
        get { amount }
        set { amount = newValue }
    }

    func body(content: Content) -> some View {
        content.foregroundStyle(rest.partway(to: over, by: amount))
    }
}

extension Color {
    /// This colour, `amount` of the way to `other`. The two ends are the colours themselves, so a text at
    /// rest is drawn exactly as it always was. So is one that has the pointer's colour already, like a
    /// picked title.
    func partway(to other: Color, by amount: Double) -> Color {
        if amount <= 0 || self == other {
            return self
        }
        if amount >= 1 {
            return other
        }
        return mix(with: other, by: amount)
    }
}
