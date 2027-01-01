import SwiftUI

@main
struct TactApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    /// The same key AppSettings keeps it under: the View menu lists Plugins only while it shows in the sidebar.
    @AppStorage("pluginsEnabled") private var pluginsEnabled = true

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
            CommandGroup(replacing: .newItem) {
                // Named after what it makes on the page showing: a meeting, a person, a folder.
                Button(delegate.navigation.newTitle) { delegate.send(.new) }
                    .keyboardShortcut("n")
                    .disabled(!delegate.navigation.makesNew)
                Button(tr("Upload File…", "파일 업로드…")) { delegate.send(.upload) }
                    .keyboardShortcut("o")
                    .disabled(delegate.navigation.settingUp)
            }
            CommandGroup(after: .textEditing) {
                Button(tr("Search", "검색")) { delegate.send(.find) }
                    .keyboardShortcut("f")
                    .disabled(!delegate.navigation.searches)
            }
            CommandGroup(before: .toolbar) {
                ForEach(Array(Page.sidebar(plugins: pluginsEnabled).enumerated()), id: \.element) { index, page in
                    Button(page.title) { delegate.showWindow(page: page) }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                }
                Divider()
            }
            // Space and the arrow keys do these in a transcript; menu items can't hold keys used for typing.
            CommandMenu(tr("Playback", "재생")) {
                Group {
                    Button(tr("Play or Pause (Space)", "재생/일시정지 (Space)")) { delegate.send(.playPause) }
                    Button(tr("Back 5 Seconds (←)", "5초 뒤로 (←)")) { delegate.send(.back) }
                    Button(tr("Forward 5 Seconds (→)", "5초 앞으로 (→)")) { delegate.send(.forward) }
                }
                .disabled(!delegate.navigation.plays)
            }
            // In place of macOS's own item, which says there is no help.
            CommandGroup(replacing: .help) {
                Button(tr("Tact Guide", "Tact 가이드")) { Guide.open() }
            }
        }
    }
}
