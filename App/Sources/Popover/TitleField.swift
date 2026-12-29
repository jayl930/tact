import AppKit
import SwiftUI

/// The popover's meeting name: one AppKit text field that stays put when it gains focus and when
/// recording starts. SwiftUI's plain TextField shifts its text when the field editor takes over,
/// and swapping it for a Text on Record made the title jump mid-animation.
struct TitleField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    /// Set on the AppKit field itself: SwiftUI's .accessibilityLabel on this view sent its label
    /// question back and forth with the field's until the app ran out of stack.
    let label: String
    let editable: Bool
    /// Return is done with the name. Otherwise it goes on to the window's default button.
    var endsOnReturn = false

    private static let font = NSFont.systemFont(ofSize: 17, weight: .semibold)

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.cell = StableCell(textCell: "")
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Self.font
        field.textColor = .labelColor
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.text = $text
        context.coordinator.endsOnReturn = endsOnReturn
        if field.accessibilityLabel() != label {
            field.setAccessibilityLabel(label)
        }
        if field.placeholderAttributedString?.string != placeholder {
            field.placeholderAttributedString = NSAttributedString(
                string: placeholder,
                attributes: [.font: Self.font, .foregroundColor: NSColor.secondaryLabelColor]
            )
        }
        if field.isEditable != editable {
            if !editable, field.currentEditor() != nil {
                field.window?.makeFirstResponder(nil)
            }
            field.isEditable = editable
            field.isSelectable = editable
        }
        if field.stringValue != text && field.currentEditor() == nil {
            field.stringValue = text
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        var endsOnReturn = false

        init(text: Binding<String>) {
            self.text = text
        }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField {
                text.wrappedValue = field.stringValue
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard endsOnReturn, commandSelector == #selector(NSResponder.insertNewline(_:)) else {
                return false
            }
            control.window?.makeFirstResponder(nil)
            return true
        }
    }
}

/// Draws and edits the text in the same rect, so nothing moves when editing starts.
private final class StableCell: NSTextFieldCell {
    override func titleRect(forBounds rect: NSRect) -> NSRect {
        let height = cellSize(forBounds: rect).height
        return NSRect(x: rect.minX, y: rect.midY - height / 2, width: rect.width, height: height)
    }

    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        super.drawInterior(withFrame: titleRect(forBounds: cellFrame), in: controlView)
    }

    override func edit(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, event: NSEvent?) {
        super.edit(withFrame: titleRect(forBounds: rect), in: controlView, editor: textObj, delegate: delegate, event: event)
    }

    override func select(
        withFrame rect: NSRect,
        in controlView: NSView,
        editor textObj: NSText,
        delegate: Any?,
        start selStart: Int,
        length selLength: Int
    ) {
        super.select(
            withFrame: titleRect(forBounds: rect),
            in: controlView,
            editor: textObj,
            delegate: delegate,
            start: selStart,
            length: selLength
        )
    }
}
