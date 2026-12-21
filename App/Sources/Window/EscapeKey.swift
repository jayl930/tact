import AppKit
import SwiftUI

extension View {
    /// Esc does `action` while `active`, wherever the focus is in this view's window, unless something
    /// typed into has it: a field keeps its own Esc. For things that open without taking the focus,
    /// like a row of chips shown in full.
    func onEscape(_ active: Bool, perform action: @escaping () -> Void) -> some View {
        background {
            if active {
                EscapeKey(action: action).frame(width: 0, height: 0).accessibilityHidden(true)
            }
        }
    }
}

private struct EscapeKey: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> Catcher {
        let view = Catcher()
        view.action = action
        return view
    }

    func updateNSView(_ view: Catcher, context: Context) {
        view.action = action
    }

    static func dismantleNSView(_ view: Catcher, coordinator: ()) {
        view.stop()
    }

    final class Catcher: NSView {
        var action: (() -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else {
                return
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.keyCode == 53, event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]),
                      let window, event.window === window, !(window.firstResponder is NSText) else {
                    return event
                }
                action?()
                return nil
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
