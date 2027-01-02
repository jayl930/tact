import AppKit
import DesignSystem

/// The live text's window. It is there on every Space and over full screen apps, and leaves the keyboard
/// where it is.
///
/// It keeps the primary mouse button for itself: a drag from anywhere moves the panel, also from the text.
/// Taken here, before any view, nothing has to lie over the text for it, and scrolling still reaches that.
final class LiveDrawerPanel: MenuBarPanel {
    var onDown: (() -> Void)?
    var onDrag: (() -> Void)?
    var onUp: (() -> Void)?
    private let space = StillSpace()

    override init() {
        super.init()
        // Just below the Dock, as macOS's own Picture in Picture: a Dock that comes up isn't covered.
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
        // It stays where it is when Mission Control moves the windows, and isn't one to switch to.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // It slides out by itself. With macOS's own on top, one that is shown again right after stayed unseen for
        // a quarter of a second.
        animationBehavior = .none
        // Said outright, though it is so already: until then macOS lets clicks through a see-through window
        // by what is drawn in it, and one on the bar went to the app below.
        ignoresMouseEvents = false
    }

    override var canBecomeKey: Bool { false }

    /// Each time, as macOS may have put it back on the desktops when it came in.
    override func orderFrontRegardless() {
        super.orderFrontRegardless()
        space.hold(self)
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown: onDown?()
        case .leftMouseDragged: onDrag?()
        case .leftMouseUp: onUp?()
        default: super.sendEvent(event)
        }
    }

    /// The tab belongs at the very edge, where macOS might otherwise move it from.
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

/// The bar or the tab for VoiceOver: a button over the one that SwiftUI draws. The pointer's clicks never
/// come this far, see `LiveDrawerPanel`.
final class LiveDrawerButton: NSView {
    var onPress: (() -> Void)?
    var isOpen = false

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

extension DrawerEdges {
    /// The system's cursor for a drag of these edges.
    @MainActor var cursor: NSCursor {
        let position: NSCursor.FrameResizePosition = switch self {
        case .left: .left
        case .right: .right
        case .top: .top
        case .bottom: .bottom
        case [.top, .left]: .topLeft
        case [.top, .right]: .topRight
        case [.bottom, .left]: .bottomLeft
        default: .bottomRight
        }
        return .frameResize(position: position, directions: .all)
    }
}
