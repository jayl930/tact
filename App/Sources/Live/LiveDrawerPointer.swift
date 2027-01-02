import AppKit
import DesignSystem

/// What the pointer is on, and the cursor it has there.
extension LiveDrawerController {
    /// What is at a point of the screen; nil where the window is empty, and while it leaves.
    func spot(at point: NSPoint) -> DrawerSpot? {
        let state = drawer.state
        guard isWanted, state.isOut, state.isShown, (state.part == .panel) == isOpen else {
            return nil
        }
        return geometry.spot(at: point, on: state.part, frame: drawnFrame)
    }

    /// It is on its way off the screen, or fades: the recording is over, or the panel folds and its tab isn't
    /// there yet.
    private var isLeaving: Bool {
        window.isVisible && (!isWanted || (drawer.state.part == .panel) != isOpen)
    }

    /// Shows what the pointer can take hold of, and lets it through where the window is empty.
    ///
    /// While it leaves there is nothing to take hold of, but clicks where it was are still taken, and do nothing:
    /// the second one of a double click on the bar isn't meant for the app below.
    func followPointer() {
        guard drag == nil else {
            return
        }
        guard window.isVisible else {
            showCursor(nil)
            return
        }
        let pointer = NSEvent.mouseLocation
        let spot = self.spot(at: pointer)
        // What fades stays as it is drawn.
        if !window.isFadingOut {
            let isHeld = spot != nil && spot != .tab
            if drawer.state.isHeld != isHeld {
                drawer.state.isHeld = isHeld
            }
            if drawer.state.isOnBar != (spot == .bar) {
                drawer.state.isOnBar = spot == .bar
            }
        }
        let isOutside = spot == nil
            && !(isLeaving && geometry.spot(at: pointer, on: drawer.state.part, frame: drawnFrame) != nil)
        showCursor(spot, isOutside: isOutside)
        let goesThrough = isOutside && window.frame.contains(pointer)
        if window.ignoresMouseEvents != goesThrough {
            window.ignoresMouseEvents = goesThrough
        }
        // A window that lets the pointer through isn't told where it is. Everywhere else it is, and then
        // nothing has to listen to every move of the pointer.
        if goesThrough {
            startMonitors()
        } else {
            stopMonitors()
        }
    }

    /// Set again at every move on an edge: the app in front may have set its own meanwhile.
    func showCursor(_ spot: DrawerSpot?, isOutside: Bool = false) {
        cursorAgain?.cancel()
        if case let .edges(edges)? = spot {
            BackgroundCursor.set(edges.cursor)
            hasEdgeCursor = true
            setCursorAgain()
        } else if hasEdgeCursor {
            hasEdgeCursor = false
            if isOutside {
                // Only counts while Tact is in front. Another app there may have set its own by now, and the
                // arrow must not replace it.
                NSCursor.arrow.set()
            } else {
                BackgroundCursor.set(.arrow)
            }
        }
    }

    /// Another app came to the front. It sets its own cursor then, also while the pointer rests on an edge.
    func keepCursor() {
        if hasEdgeCursor {
            followPointer()
        }
    }

    /// The app in front sets its own cursor when the pointer leaves it for an edge, and that can come just after
    /// ours. If the pointer then rests, no move puts it right. So it is set again for a while: every move, the
    /// end of a resize and another app in front start this anew, and leaving the edge stops it.
    private func setCursorAgain() {
        cursorAgain = Task { [weak self] in
            for wait in Self.cursorWaits {
                try? await Task.sleep(for: wait)
                // The pointer may have left without the window being told yet.
                guard !Task.isCancelled, let self, drag == nil, window.isVisible, !window.isFadingOut,
                      case let .edges(edges)? = spot(at: NSEvent.mouseLocation) else {
                    return
                }
                BackgroundCursor.set(edges.cursor)
            }
        }
    }

    /// The other app's came 7 to 12 ms after ours when it was measured. The second is for one that is slower. The
    /// rest, up to 2 seconds, are for Finder: after a click on the desktop it sets the arrow again and again for
    /// more than a second.
    private static let cursorWaits: [Duration] = [.milliseconds(30), .milliseconds(120)]
        + Array(repeating: .milliseconds(125), count: 15)

    private func startMonitors() {
        guard monitors.isEmpty else {
            return
        }
        let global = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            MainActor.assumeIsolated { self?.followPointer() }
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            MainActor.assumeIsolated { self?.followPointer() }
            return event
        }
        monitors = [global, local].compactMap(\.self)
    }

    func stopMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }
}
