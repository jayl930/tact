import AppKit
import SwiftUI

/// The floating main window: transcripts, meetings, people, settings.
@MainActor
final class MainWindowController {
    private let model: AppModel
    private let actions: AppActions
    private var window: NSWindow?
    private let navigation = Navigation()

    init(model: AppModel, actions: AppActions) {
        self.model = model
        self.actions = actions
    }

    func show(page: Page? = nil) {
        if let page {
            navigation.page = page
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
            window.minSize = NSSize(width: 860, height: 520)
            window.contentViewController = NSHostingController(rootView: root)
            window.setFrameAutosaveName("TactMainWindow")
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}
