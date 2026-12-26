import AppKit

/// The drawer's window. It is there on every Space and over full screen apps, and leaves the keyboard
/// where it is.
final class LiveDrawerPanel: MenuBarPanel {
    override init() {
        super.init()
        // It stays where it is when Mission Control moves the windows, and isn't one to switch to.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // Said outright, though it is so already: until then macOS lets clicks through a see-through window
        // by what is drawn in it, and one on the handle went to the app below.
        ignoresMouseEvents = false
    }

    override var canBecomeKey: Bool { false }

    /// It belongs at the very edge, where macOS might otherwise move it from.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

/// Tells when the pointer moves in the window. SwiftUI's own hover may wait for the window to have the
/// keyboard, which this one doesn't take.
final class LiveDrawerContainer: FlippedView {
    var onPointer: (() -> Void)?

    init() {
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self
        ))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        return nil
    }

    override func mouseEntered(with event: NSEvent) {
        onPointer?()
    }

    override func mouseMoved(with event: NSEvent) {
        onPointer?()
    }

    override func mouseExited(with event: NSEvent) {
        onPointer?()
    }
}

/// Takes the clicks and drags on the handle, which SwiftUI draws under it. Places are on the screen: the
/// window itself moves while the handle is dragged. For VoiceOver it is a button.
final class LiveHandleView: NSView {
    var onDown: ((NSPoint) -> Void)?
    var onDrag: ((NSPoint) -> Void)?
    var onUp: (() -> Void)?
    /// Pressed without a pointer.
    var onPress: (() -> Void)?
    var isOpen = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        onDown?(NSEvent.mouseLocation)
    }

    override func mouseDragged(with event: NSEvent) {
        onDrag?(NSEvent.mouseLocation)
    }

    override func mouseUp(with event: NSEvent) {
        onUp?()
    }

    override func isAccessibilityElement() -> Bool { true }

    override func accessibilityRole() -> NSAccessibility.Role? { .button }

    override func accessibilityLabel() -> String? {
        isOpen ? tr("Close live captions", "실시간 자막 닫기") : tr("Open live captions", "실시간 자막 열기")
    }

    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return true
    }
}
