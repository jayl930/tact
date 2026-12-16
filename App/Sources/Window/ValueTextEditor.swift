import AppKit
import DesignSystem
import SwiftUI
import TactCore

/// Puts a value into a `ValueTextEditor` where its cursor is, from a menu beside it.
@MainActor
final class ValueInserter {
    fileprivate weak var view: NSTextView?

    func insert(_ name: String) {
        guard let view else {
            return
        }
        view.window?.makeFirstResponder(view)
        // As typing would: the change is announced, so it is saved and can be undone.
        let text = "[\(name)]"
        let range = view.selectedRange()
        guard view.shouldChangeText(in: range, replacementString: text) else {
            return
        }
        view.replaceCharacters(in: range, with: text)
        view.didChangeText()
        view.setSelectedRange(NSRange(location: range.location + (text as NSString).length, length: 0))
    }
}

/// A box of text with values in it. A value is typed and shown as `[Title]`, drawn on a tile so it
/// reads as one thing, and kept as `{{title}}` (`PluginTemplate`).
struct ValueTextEditor: NSViewRepresentable {
    /// The text as it is kept.
    @Binding var stored: String
    /// The JSON to send: it also knows `[Text to send]`, and is set in a fixed-width font.
    var json = false
    let language: AppLanguage
    var inserter: ValueInserter?
    /// The cursor is in the box: it gets the ring a field gets.
    var focused: Binding<Bool>?
    /// What VoiceOver calls it, where the box is not the text or the JSON to send.
    var label: String?

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let view = FocusTextView()
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        scroll.documentView = view
        view.focusChanged = { [coordinator = context.coordinator] now in coordinator.parent.focused?.wrappedValue = now }
        view.delegate = context.coordinator
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: 5, height: 8)
        // What is typed is sent as it is: no curly quotes, no corrected words.
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.string = PluginTemplate.shown(stored, in: language, body: json)
        view.setAccessibilityLabel(label ?? (json ? tr("What is sent", "주고받는 모양") : PluginTemplate.textName(language)))
        context.coordinator.style(view)
        inserter?.view = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let languageChanged = context.coordinator.parent.language != language
        context.coordinator.parent = self
        guard let view = scroll.documentView as? NSTextView else {
            return
        }
        inserter?.view = view
        // Only a change from outside replaces what is in the box: while typing, the box is ahead.
        if !view.hasMarkedText(), languageChanged || PluginTemplate.stored(view.string, body: json) != stored {
            view.string = PluginTemplate.shown(stored, in: language, body: json)
            context.coordinator.style(view)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ValueTextEditor

        init(_ parent: ValueTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else {
                return
            }
            // Not in the middle of composing a Korean syllable.
            if !view.hasMarkedText() {
                style(view)
            }
            let stored = PluginTemplate.stored(view.string, body: parent.json)
            if stored != parent.stored {
                parent.stored = stored
            }
        }

        /// Plain text everywhere, and a tile behind each value.
        func style(_ view: NSTextView) {
            guard let storage = view.textStorage else {
                return
            }
            let text = view.string
            let size = TextRole.body.size
            let font = parent.json ? NSFont.monospacedSystemFont(ofSize: size - 1, weight: .regular) : NSFont.systemFont(ofSize: size)
            let plain: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(Palette.text)]
            storage.beginEditing()
            storage.setAttributes(plain, range: NSRange(location: 0, length: (text as NSString).length))
            for range in PluginTemplate.valueRanges(in: text, language: parent.language, body: parent.json) {
                storage.addAttribute(.backgroundColor, value: NSColor(Palette.control), range: NSRange(range, in: text))
            }
            storage.endEditing()
            view.typingAttributes = plain
        }
    }
}

/// A text view that says when the cursor goes into it and leaves it.
final class FocusTextView: NSTextView {
    var focusChanged: (@MainActor (Bool) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became {
            focusChanged?(true)
        }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            focusChanged?(false)
        }
        return resigned
    }
}
