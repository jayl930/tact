import AppKit

/// A question in the page goes once it is answered, and what is below it moves up under the pointer.
/// A second click on the answer, as people make by habit, would press that instead.
@MainActor
enum SecondClick {
    private static var monitor: Any?
    private static var ending: Task<Void, Never>?

    /// Drops clicks on the spot just clicked for as long as they count as one double click.
    static func ignore() {
        // Esc answers too, and leaves the pointer's clicks alone.
        guard NSApp.currentEvent?.type != .keyDown else {
            return
        }
        stop()
        let spot = NSEvent.mouseLocation
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
            let here = NSEvent.mouseLocation
            return hypot(here.x - spot.x, here.y - spot.y) < 6 ? nil : event
        }
        ending = Task {
            try? await Task.sleep(for: .seconds(NSEvent.doubleClickInterval))
            if !Task.isCancelled {
                stop()
            }
        }
    }

    private static func stop() {
        ending?.cancel()
        ending = nil
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
    }
}
