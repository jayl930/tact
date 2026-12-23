import SwiftUI

/// A page that slides in over the one it replaces, which has already gone: 24 pt from the side it comes
/// from, fading in as it comes; with Reduce Motion it only fades. Across the whole pane it left the pane
/// nearly empty for the first frames.
public struct PageArrival: ViewModifier {
    let edge: Edge
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var settled: Bool
    private static let distance: CGFloat = 24

    public init(from edge: Edge, slides: Bool) {
        self.edge = edge
        _settled = State(initialValue: !slides)
    }

    public func body(content: Content) -> some View {
        let sign: CGFloat = edge == .trailing ? 1 : -1
        let away = settled || reduced ? 0 : sign * Self.distance
        content
            .opacity(settled ? 1 : 0)
            .offset(x: away)
            .onAppear {
                guard !settled else {
                    return
                }
                withAnimation(Motion.push) { settled = true }
            }
    }
}
