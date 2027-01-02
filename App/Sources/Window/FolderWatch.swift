import AppKit
import SwiftUI
import TactCore

/// Keeps `FolderPresence` up to date while the window is there: when the list changes, a drive comes or goes, or the
/// user is back in Tact, where a folder may have been moved in Finder meanwhile.
private struct FolderWatch: ViewModifier {
    @Environment(Library.self) private var library
    @Environment(FolderPresence.self) private var presence

    func body(content: Content) -> some View {
        content
            .onChange(of: library.folders, initial: true) { check() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in check() }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in check() }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in check() }
    }

    private func check() {
        presence.check(library.folders)
    }
}

extension View {
    func watchesFolders() -> some View {
        modifier(FolderWatch())
    }
}
