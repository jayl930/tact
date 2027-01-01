import AppKit
import ApplicationServices
import Observation

/// Whether macOS lets Tact type into other apps and notice a key pressed there. System Settings calls this
/// permission Accessibility, and from macOS 27.3 on System & App Protection Override: a list the person adds
/// Tact to, for every app or for some. Unlike the one for system audio it counts at once, without opening
/// Tact again.
@MainActor
@Observable
final class AccessibilityAccess {
    /// How far macOS lets Tact go.
    enum Reach {
        case nowhere
        /// Of no use: the key never arrives, and what is pasted is dropped without a word.
        case someApps
        case everyApp
    }

    private(set) var reach = AccessibilityAccess.currentReach()
    var isAllowed: Bool { reach == .everyApp }
    /// `isAllowed` has changed.
    @ObservationIgnored var onChange: (() -> Void)?
    /// Looks whether it was allowed, after Tact asked for it.
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults

    private static let askedKey = "askedForAccessibility"
    /// Seconds it looks for. Whoever takes longer comes back to Tact, or leaves System Settings, at some point.
    private static let patience = 300

    /// Makes the question one about every app. macOS has the two names from 27.3 on. They are looked up while
    /// Tact runs, so that it also builds with an SDK that doesn't know them.
    private static let everyAppOption: (key: CFString, value: CFString)? = {
        guard #available(macOS 27.3, *),
              let key = constant("kAXTrustedCheckOptionTargetBundleIdentifier"),
              let value = constant("kAXTrustedCheckTargetAllApplications") else {
            return nil
        }
        return (key, value)
    }()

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

    /// As macOS says right now. Asking this shows nothing.
    static func currentReach() -> Reach {
        guard let everyAppOption else {
            return AXIsProcessTrusted() ? .everyApp : .nowhere
        }
        let options: [CFString: Any] = [everyAppOption.key: everyAppOption.value]
        if AXIsProcessTrustedWithOptions(options as CFDictionary) {
            return .everyApp
        }
        // This one is also true when it is allowed for some apps only.
        return AXIsProcessTrusted() ? .someApps : .nowhere
    }

    /// From macOS 27.3 on no window asks: the person adds Tact to the list in System Settings.
    var isAddedByHand: Bool {
        guard #available(macOS 27.3, *) else {
            return false
        }
        return true
    }

    func refresh() {
        let now = Self.currentReach()
        guard now != reach else {
            return
        }
        let wasAllowed = isAllowed
        reach = now
        if isAllowed != wasAllowed {
            onChange?()
        }
    }

    /// macOS asks once, in a window that leads to System Settings. After that Tact opens them itself. Where the
    /// person adds Tact by hand, asking shows nothing but puts Tact under Recently Requested there, so every
    /// press does both.
    func allow() {
        refresh()
        guard !isAllowed else {
            return
        }
        if isAddedByHand {
            Self.ask()
            openSettings()
        } else if defaults.bool(forKey: Self.askedKey) {
            openSettings()
        } else {
            defaults.set(true, forKey: Self.askedKey)
            Self.ask()
        }
        wait()
    }

    private static func ask() {
        // The value of `kAXTrustedCheckOptionPrompt`, a global variable that Swift 6 doesn't let anyone read.
        var options: [CFString: Any] = ["AXTrustedCheckOptionPrompt" as CFString: true]
        if let everyAppOption {
            options[everyAppOption.key] = everyAppOption.value
        }
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    /// A text that a library of macOS has under this name, nil where it has none.
    private nonisolated static func constant(_ name: String) -> CFString? {
        // RTLD_DEFAULT, which Swift doesn't import: looks in every library that is loaded.
        guard let address = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else {
            return nil
        }
        // Where the constant is, and the constant says where the text is. Reading it takes nothing from its owner.
        return address.load(as: CFString?.self)
    }

    /// Where it is allowed, also to take it back. The address is the same on every macOS, whatever the page is called.
    func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// macOS doesn't tell when it is allowed, and the key is to work from then on.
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
