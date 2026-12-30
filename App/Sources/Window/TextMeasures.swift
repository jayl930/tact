import SwiftUI

/// The measures and the waits a transcript's text is laid out by, and what it asks of its scroll view.
extension TextLayout {
    /// Room under every paragraph and over the first one.
    nonisolated static let gap: CGFloat = 18
    /// Room at the text's sides, and under its last paragraph.
    nonisolated static let margin: CGFloat = 24
    /// The middle of what is in sight, as shares of its height. The line being played is left alone
    /// while it is there, and brought to where the middle starts when it leaves.
    nonisolated static let middle: ClosedRange<CGFloat> = 0.3...0.7
    /// How far down what is in sight someone's line is put when their menu opens: under most of the menu.
    nonisolated static let underMenu: CGFloat = 0.45
    /// This much of a paragraph has to be in sight for it to be seen: about a line of its text.
    nonisolated static let seen: CGFloat = 24
    /// How long the column's width has to stay as it is before the heights of the paragraphs that
    /// aren't drawn are told again for it. Dragging the window's edge changes it on every frame.
    nonisolated static let settle: Duration = .milliseconds(200)
    /// For how long after a new text first had its heights guessed (`begin`), another width is
    /// taken at once. As the app starts, the column passes through a width it doesn't keep
    /// (measured: 315 pt, then 777 pt). A text that comes back after the summary has its heights
    /// already, and a width that only passes must not make guesses of them: it waits for the width
    /// to stay (`settle`), as for any later change.
    nonisolated static let fresh: Duration = .milliseconds(500)
    /// For how long after a text that came back first said where it is, it is put where it is sent,
    /// without the movement. Measured on a Mac: a movement asked together with that first report
    /// starts from the text's very start, and the whole text flies by. Asked 103 ms later it starts
    /// from where the text is. A put lands right.
    nonisolated static let landing: Duration = .milliseconds(150)
    /// The width of the column and the height of the text area that a text was last shown in. A new text
    /// starts as if it had them (`init`), so its first paragraphs are in its first drawing. Without them
    /// it draws nothing until its first layout has said how big it is, and the page is laid out once
    /// without its text. They are wrong when the window's size changed with no text in it, or when the
    /// page has more or less over its text than the last one had: the real ones follow in that first
    /// layout, are taken as any change of them is (`fit`, `size`), and are kept here then (`remember`).
    private(set) static var last: CGSize?

    /// Keeps the room a text is shown in, for the next new text to start from (`last`): called when the
    /// text says how wide its column or how tall its area is. A width or a height of 0 is no room a
    /// text is shown in, and nothing is kept of it.
    static func remember(width: CGFloat, height: CGFloat) {
        guard width > 0, height > 0 else {
            return
        }
        last = CGSize(width: width, height: height)
    }

    /// A line to go to, and how far down what is in sight it is to be, as a share of its height.
    struct Goal {
        var line: Int
        var share: CGFloat
    }

    /// Something to do with the text's place: put it there at once, or move it there with
    /// `Motion.scroll`. The text does it (`TranscriptText.act`), since the place is its scroll view's.
    enum Ask: Equatable {
        case put(CGFloat)
        case glide(CGFloat)
    }
}
