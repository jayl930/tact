import SwiftUI

@main
struct TactApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // Everything lives in the menu bar popover and the main window, both owned by AppDelegate.
        Settings {
            EmptyView()
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button(tr("Settings…", "설정…")) { delegate.showWindow(page: .settings) }
                    .keyboardShortcut(",")
            }
        }
    }
}
