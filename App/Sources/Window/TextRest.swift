import SwiftUI

/// Has the paragraphs of a transcript's text drawn wider around what is in sight once the text has rested where it is
/// (`TextLayout.widen`).
///
/// A paragraph that a scroll brings in is made in the frame it comes in, and a tall one takes most of that frame. Made while nothing
/// moves, the first ones are there before a scroll starts. The drawing that first shows a text is not held up by them, and neither is
/// a list that is stepped through quickly: each of its texts is gone before it has rested.
@MainActor
final class TextRest {
    /// How long the text has to rest. What a click or a scroll moves on the page has come to rest by then as well, so making the
    /// paragraphs holds up none of it.
    private static let wait: Duration = .milliseconds(300)
    /// The steps they are drawn in, as shares of the way to a whole text area's height, and how long after one the next comes. Each is
    /// an update of its own, with a frame between them for whatever else is going on.
    private static let steps: [CGFloat] = [1 / 3, 2 / 3, 1]
    private static let breath: Duration = .milliseconds(34)

    private var scrolling = false
    private var waiting: Task<Void, Never>?

    /// The scroll view says how the text is moving, by the user's hand or on its way to a line. The wait is given up as that starts,
    /// and starts over when it has ended.
    func moves(_ phase: ScrollPhase, in layout: TextLayout) {
        scrolling = phase != .idle
        stirs(in: layout)
    }

    /// The text is at another place, or its heights or its room have changed: the wait starts over. While the text is scrolled there
    /// is none.
    func stirs(in layout: TextLayout) {
        waiting?.cancel()
        guard !scrolling else {
            return
        }
        waiting = Task { [weak layout] in
            try? await Task.sleep(for: Self.wait)
            for share in Self.steps where !Task.isCancelled {
                layout?.widen(share)
                try? await Task.sleep(for: Self.breath)
            }
        }
    }
}
