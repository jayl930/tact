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
    /// Return in the field.
    var submit: (() -> Void)?
    /// Something was typed, or the field was clicked.
    @State private var used = false
    @FocusState private var focused: Bool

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
                .caret(caretAtOnce || used || !text.isEmpty)
                .onSubmit { submit?() }
                .frame(maxHeight: .infinity)
                .background { ClickWatcher { used = true }.accessibilityHidden(true) }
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
    }

    /// A click beside the field takes the keyboard from it, so the symbol and the × give it back.
    private func takeKeyboard() {
        used = true
        focused = true
    }
}

private extension View {
    /// Shows or hides a field's caret, which SwiftUI draws in the tint. The one place that does: if the
    /// tint doesn't reach the caret, `insertionPointColor` of the window's field editor goes here.
    func caret(_ shown: Bool) -> some View {
        let color: Color? = shown ? nil : Color.clear
        return tint(color)
    }
}

/// Tells of a click on the view it lies behind, and leaves the click to that view. AppKit handles the
/// clicks in a text field, so a gesture on the field can miss them.
private struct ClickWatcher: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> Watcher {
        let view = Watcher()
        view.action = action
        return view
    }

    func updateNSView(_ view: Watcher, context: Context) {
        view.action = action
    }

    static func dismantleNSView(_ view: Watcher, coordinator: ()) {
        view.stop()
    }

    final class Watcher: NSView {
        var action: (() -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else {
                return
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                guard let self, let window, event.window === window,
                      bounds.contains(convert(event.locationInWindow, from: nil)) else {
                    return event
                }
                action?()
                return event
            }
        }

        func stop() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
            monitor = nil
        }
    }
}
