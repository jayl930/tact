import DesignSystem
import SwiftUI

/// Whether the row of people over a transcript is folded away while the text is read. The text says how it
/// is scrolled, and only the row reads `folded`: neither the page nor the text is drawn again for it.
@MainActor
@Observable
final class PeopleFold {
    private(set) var folded = false
    @ObservationIgnored private var fold = ScrollFold()
    @ObservationIgnored private var byUser = false

    /// The text is scrolled to a place.
    /// - Parameter end: The furthest it can be scrolled.
    func moved(to place: CGFloat, end: CGFloat) {
        fold.moved(to: place, end: end, byUser: byUser)
        tell()
    }

    /// The scroll view says how the text is moving. Sent to the line being played, it leaves the row alone.
    func moves(_ phase: ScrollPhase) {
        byUser = phase == .tracking || phase == .interacting || phase == .decelerating
    }

    func open() {
        fold.open()
        tell()
    }

    /// Written only when it changes: the text moves on every frame of a scroll, and the row would be drawn on each.
    private func tell() {
        if folded != fold.folded {
            folded = fold.folded
        }
    }
}
