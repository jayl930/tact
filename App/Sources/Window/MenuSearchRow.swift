import AppKit
import DesignSystem
import SwiftUI

/// The search at the top of a menu, as one more of its rows: no box, and its text lines up with the
/// names under it. It has the keyboard from the start, so typing searches at once, but shows a caret
/// only once something is typed or the field is clicked: the list is there to be picked from too.
struct MenuSearchRow: View {
    let hint: String
    @Binding var text: String
    var symbol = "magnifyingglass"
    /// As wide as the icons of the rows under it.
    var slot: CGFloat = 18
    /// The padding of the rows under it.
    var inset = Space.small
    /// For a field that is there to be typed in, like a new name: its caret shows from the start.
    var caretAtOnce = false
    /// Goes up with a click on a choice beside the field, which then gets the keyboard back.
    var clicks = 0
    /// Return in the field.
    var submit: (() -> Void)?
    /// Something was typed, or the field was clicked.
    @State private var used = false
    /// How often a click beside the field has given it the keyboard back.
    @State private var returns = 0
    @FocusState private var focused: Bool

    private var caretShown: Bool { caretAtOnce || used || !text.isEmpty }

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: symbol)
                .textRole(.small)
                .foregroundStyle(Palette.secondary)
                .frame(width: slot)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture(perform: takeKeyboard)
                .accessibilityHidden(true)
            TextField(hint: hint, text: $text)
                .textFieldStyle(.plain)
                .textRole(.body)
                .takesKeyboard($focused)
                .tint(caretShown ? nil : Color.clear)
                .onSubmit { submit?() }
                .frame(maxHeight: .infinity)
                .background {
                    ClickWatcher(caretShown: caretShown, returns: returns) { used = true }
                        .accessibilityHidden(true)
                }
            if !text.isEmpty {
                Button {
                    text = ""
                    takeKeyboard()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .textRole(.small)
                        .foregroundStyle(Palette.secondary)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("Clear search", "검색어 지우기"))
            }
        }
        .padding(.horizontal, inset)
        .frame(height: Metrics.control)
        .onChange(of: text) { used = true }
        .onChange(of: clicks) { returnKeyboard() }
    }

    /// For the symbol and the ×, which are part of the field: its caret shows too.
    private func takeKeyboard() {
        used = true
        returnKeyboard()
    }

    /// A click beside the field takes the keyboard from it, and this gives it back. Only after the click,
    /// when the window has taken it, and from false, as true again changes nothing. SwiftUI needs a turn
    /// in between to see the two.
    private func returnKeyboard() {
        returns += 1
        Task {
            focused = false
            await Task.yield()
            focused = true
        }
    }
}

/// Tells of a click on the field it lies behind, and leaves the click to that field. AppKit handles the
/// clicks in a text field, so a gesture on the field can miss them. It also brings the caret back while
/// the field is typed in: SwiftUI gives the caret its tint only when typing starts.
private struct ClickWatcher: NSViewRepresentable {
    let caretShown: Bool
    /// Goes up when the field is to get the keyboard back, to go on typing where its text ends.
    let returns: Int
    let action: () -> Void

    func makeNSView(context: Context) -> Watcher {
        let view = Watcher()
        view.action = action
        view.returns = returns
        return view
    }

    func updateNSView(_ view: Watcher, context: Context) {
        view.action = action
        if caretShown, !view.caretShown {
            view.showCaret()
        }
        view.caretShown = caretShown
        if returns != view.returns {
            view.returns = returns
            view.returning = true
            view.keepText()
        }
    }

    static func dismantleNSView(_ view: Watcher, coordinator: ()) {
        view.stop()
    }

    final class Watcher: NSView {
        var action: (() -> Void)?
        var caretShown = false
        var returns = 0
        /// From a click beside the field to the next key or click.
        var returning = false
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else {
                return
            }
            NotificationCenter.default.addObserver(self, selector: #selector(keepText),
                                                   name: NSTextView.didChangeSelectionNotification, object: nil)
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] event in
                self?.returning = false
                guard let self, let window, event.type == .leftMouseDown, event.window === window,
                      bounds.contains(convert(event.locationInWindow, from: nil)) else {
                    return event
                }
                action?()
                // After the click, which may have started the typing.
                Task { [weak self] in self?.showCaret() }
                return event
            }
        }

        /// The window's fields share one text view to type in: that one, only while it is in this field. It
        /// reaches a little past the field and scrolls with long text, but the middle of what shows of it doesn't.
        var editor: NSTextView? {
            guard let editor = window?.firstResponder as? NSTextView, editor.isFieldEditor else {
                return nil
            }
            let shown = editor.convert(editor.visibleRect, to: self)
            return bounds.contains(NSPoint(x: shown.midX, y: shown.midY)) ? editor : nil
        }

        /// AppKit selects all of the text as the field gets the keyboard back, and the next key would replace
        /// it. This runs as it does so, whenever SwiftUI updates, so no key comes in between.
        @objc func keepText() {
            guard returning, let editor, editor.selectedRange().length > 0 else {
                return
            }
            editor.moveToEndOfDocument(nil)
        }

        func showCaret() {
            editor?.insertionPointColor = .textInsertionPointColor
            editor?.updateInsertionPointStateAndRestartTimer(true)
        }

        func stop() {
            NotificationCenter.default.removeObserver(self, name: NSTextView.didChangeSelectionNotification, object: nil)
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
            monitor = nil
        }
    }
}
