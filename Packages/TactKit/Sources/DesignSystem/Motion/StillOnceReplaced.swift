import SwiftUI

extension View {
    /// For a view that goes at once when another takes its place, like a page of the window: from
    /// then on nothing in it animates. An animation that starts in a view in the update that takes it
    /// away keeps all of it on screen until that animation ends, over what took its place. A page that
    /// emptied itself as it left stayed a quarter of a second over the next one.
    ///
    /// `replaced` is asked whenever something in the view changes, so it reads what lives outside the
    /// view: a view on its way out is not told so by the one that held it.
    public func stillOnceReplaced(_ replaced: @escaping () -> Bool) -> some View {
        transaction { transaction in
            if replaced() {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
    }
}
