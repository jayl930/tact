import AppKit
import ApplicationServices
import Observation

/// Whether macOS lets Tact type into other apps and notice a key pressed there: the permission for
/// Accessibility. Unlike the one for system audio it counts at once, without opening Tact again.
@MainActor
@Observable
final class AccessibilityAccess {
    private(set) var isAllowed = AXIsProcessTrusted()
    /// `isAllowed` has changed.
    @ObservationIgnored var onChange: (() -> Void)?
    /// Looks whether it was allowed, after Tact asked for it.
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults

    private static let askedKey = "askedForAccessibility"
    /// Seconds it looks for. Whoever takes longer comes back to Tact, or leaves System Settings, at some point.
    private static let patience = 300

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Allowed in System Settings, then back here.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        // Or on to the app that is to be typed into.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == "com.apple.systempreferences" else {
                return
            }
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        let now = AXIsProcessTrusted()
        guard now != isAllowed else {
            return
        }
        isAllowed = now
        onChange?()
    }

    /// macOS asks once, in a window that leads to System Settings. After that Tact opens them itself.
    func allow() {
        refresh()
        guard !isAllowed else {
            return
        }
        if defaults.bool(forKey: Self.askedKey) {
            openSettings()
        } else {
            defaults.set(true, forKey: Self.askedKey)
            // The value of `kAXTrustedCheckOptionPrompt`, a global variable that Swift 6 doesn't let anyone read.
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
        wait()
    }

    /// Where the switch is, also to turn it off again.
    func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// macOS doesn't tell when the switch is turned on, and the key is to work from then on.
    private func wait() {
        waiting?.cancel()
        waiting = Task { [weak self] in
            for _ in 0..<Self.patience {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled, !isAllowed else {
                    return
                }
                refresh()
            }
        }
    }
}
