import AppKit
import SwiftUI

/// The floating main window: transcripts, meetings, people, settings.
@MainActor
final class MainWindowController {
    static let id = NSUserInterfaceItemIdentifier("TactMainWindow")
    static let clickedElsewhere = Notification.Name("TactClickedElsewhere")

    private let model: AppModel
    private let actions: AppActions
    private var window: NSWindow?
    private let navigation = Navigation()
    private var clicks: Any?

    init(model: AppModel, actions: AppActions) {
        self.model = model
        self.actions = actions
    }

    func show(page: Page? = nil, meeting: UUID? = nil) {
        if let page {
            navigation.page = page
        }
        if let meeting {
            navigation.meeting = meeting
            navigation.page = .meetings
        }
        if window == nil {
            let root = MainWindow()
                .environment(model)
                .environment(model.settings)
                .environment(model.library)
                .environment(model.recorder)
                .environment(model.queue)
                .environment(model.models)
                .environment(model.voices)
                .environment(model.uploader)
                .environment(navigation)
                .environment(\.appActions, actions)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1_060, height: 660),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.identifier = Self.id
            // The smallest size comes from the content: the window's own `minSize` is replaced by it.
            window.contentViewController = NSHostingController(rootView: root.frame(minWidth: 860, minHeight: 520))
            // Setting the content shrinks the window to it. The place it was left in, if any, comes last.
            window.setContentSize(NSSize(width: 1_060, height: 660))
            window.center()
            window.setFrameAutosaveName(Self.id.rawValue)
            self.window = window
            watchClicks(in: window)
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// Tells the field being typed in about a click elsewhere, so `typing` can end it. SwiftUI only ends
    /// it when the click lands on something else that takes the keyboard.
    private func watchClicks(in window: NSWindow) {
        clicks = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak window] event in
            MainActor.assumeIsolated {
                // The text of a paragraph has a box around it that belongs to it.
                if let window, event.window === window, let editor = window.firstResponder as? NSTextView,
                   !editor.bounds.insetBy(dx: -14, dy: -10).contains(editor.convert(event.locationInWindow, from: nil)) {
                    NotificationCenter.default.post(name: Self.clickedElsewhere, object: nil)
                }
            }
            return event
        }
    }
}
