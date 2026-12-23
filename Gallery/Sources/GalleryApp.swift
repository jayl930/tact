import AppKit
import SwiftUI

/// Tact's motion on its own: every timing and every moving part of the design system, at any speed,
/// with Reduce Motion on or off. A tool for working on motion. It is built beside the app and is never
/// part of a release.
@main
struct GalleryApp: App {
    @NSApplicationDelegateAdaptor(GalleryDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup("Tact Motion") {
            GalleryWindow()
        }
        .defaultSize(width: 980, height: 660)
    }
}

/// One window: closing it quits.
private final class GalleryDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool {
        true
    }
}

/// The text in the Mac's language: `tr("Speed", "속도")`.
func tr(_ english: String, _ korean: String) -> String {
    Locale.preferredLanguages.first?.hasPrefix("ko") == true ? korean : english
}
