import AppKit

extension NSTextView {
    /// Ends the syllable that is being composed, as it stands. It is in the text already, marked as not final, and
    /// what the text belongs to hasn't heard of it: the input method is told to forget it, which leaves the text
    /// alone, and it is typed over itself, as the input method would have done.
    func endComposing() {
        guard hasMarkedText() else {
            return
        }
        let composed = (string as NSString).substring(with: markedRange())
        inputContext?.discardMarkedText()
        if hasMarkedText() {
            insertText(composed, replacementRange: NSRange(location: NSNotFound, length: 0))
        }
    }
}
