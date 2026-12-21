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
    private let navigation: Navigation
    private var clicks: Any?
    private var keys: Any?
    private let deletions: Deletions
    private let updates: Updates

    init(model: AppModel, updates: Updates, actions: AppActions, navigation: Navigation) {
        self.model = model
        self.updates = updates
        self.actions = actions
        self.navigation = navigation
        deletions = Deletions(library: model.library, queue: model.queue, navigation: navigation)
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
                .environment(model.neuralEngine)
                .environment(model.voices)
                .environment(model.uploader)
                .environment(model.plugins)
                .environment(model.summarizer)
                .environment(navigation)
                .environment(deletions)
                .environment(updates)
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
            // The window's own, so ⌘Z takes back typing and deletes in the order they were done.
            deletions.undoManager = window.undoManager
            watchClicks(in: window)
            watchKeys(in: window)
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// A menu item's command, for the page the window shows.
    func send(_ command: Navigation.Command) {
        show()
        navigation.send(command)
    }

    /// Space, the arrow keys, Return and ⌘⌫ act on the page, unless something is being typed in.
    private func watchKeys(in window: NSWindow) {
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak window] event in
            let taken = MainActor.assumeIsolated {
                // ⌃⌘F, the full-screen keys most Mac apps still take beside 🌐F, which the menu shows.
                if let window, event.window === window, event.keyCode == 3,
                   event.modifierFlags.intersection([.command, .option, .control, .shift]) == [.command, .control] {
                    window.toggleFullScreen(nil)
                    return true
                }
                guard let self, let window, event.window === window, !(window.firstResponder is NSText),
                      let command = Self.command(for: event), self.navigation.takes(command) else {
                    return false
                }
                self.navigation.send(command)
                return true
            }
            return taken ? nil : event
        }
    }

    private static func command(for event: NSEvent) -> Navigation.Command? {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers == .command {
            return event.keyCode == 51 ? .delete : nil
        }
        guard modifiers.isEmpty else {
            return nil
        }
        switch event.keyCode {
        case 49: return .playPause
        case 123: return .back
        case 124: return .forward
        case 126: return .previous
        case 125: return .next
        case 36, 76: return .rename
        default: return nil
        }
    }

    /// Ends typing on a click elsewhere: tells `typing` fields, and takes the keyboard from any field the
    /// click leaves it in. AppKit only moves it when the click lands on something else that takes it, so
    /// a field kept its ring after a click on a button or an empty part of the page.
    private func watchClicks(in window: NSWindow) {
        clicks = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak window] event in
            MainActor.assumeIsolated {
                // The text of a paragraph has a box around it that belongs to it.
                if let window, event.window === window, let editor = window.firstResponder as? NSTextView,
                   !editor.bounds.insetBy(dx: -14, dy: -10).contains(editor.convert(event.locationInWindow, from: nil)) {
                    NotificationCenter.default.post(name: Self.clickedElsewhere, object: nil)
                    // After the click: a click on another field has given it the keyboard by then.
                    DispatchQueue.main.async { [weak window, weak editor] in
                        if let window, let editor, window.firstResponder === editor {
                            window.makeFirstResponder(nil)
                        }
                    }
                }
            }
            return event
        }
    }
}
