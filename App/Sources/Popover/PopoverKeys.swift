import AppKit
import DesignSystem

/// Keyboard and trackpad.
extension PopoverModel {
    /// Returns true when the event was used.
    func handle(_ event: NSEvent) -> Bool {
        // Arrows belong to a text field that is being typed in (the title, the people search).
        if let editor = event.window?.firstResponder as? NSTextView, editor.isFieldEditor {
            return false
        }
        if let question {
            return question.handle(event)
        }
        if let recorded {
            return recorded.handle(event)
        }
        guard !isLocked else {
            return false
        }
        switch event.type {
        case .keyDown where !pickerShown:
            guard let step = [123: -1, 124: 1][event.keyCode] else {
                return false
            }
            // A key held down goes on card by card, not faster than they can be followed.
            if !event.isARepeat || Date().timeIntervalSince(lastMove) > Motion.cycleSeconds / 2 {
                move(by: step)
            }
            return true
        // The people picker scrolls its own grid.
        case .scrollWheel where !pickerShown:
            let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? -event.scrollingDeltaX : 0
            // One swipe is one meeting, however far it glides on.
            guard abs(delta) > 8, event.momentumPhase.isEmpty, !isDragging,
                  Date().timeIntervalSince(lastSwipe) > Motion.cycleSeconds else {
                return delta != 0
            }
            lastSwipe = Date()
            move(by: delta > 0 ? 1 : -1)
            return true
        default:
            return false
        }
    }
}
