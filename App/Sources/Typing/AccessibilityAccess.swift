import AppKit
import ApplicationServices
import Observation
import TactCore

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
    /// The taps of `KeyWatcher` may exist: it is allowed, and System Settings isn't in front, where that can end.
    var mayListen: Bool { isAllowed && !settings.isInFront }
    /// macOS was asked again, whether the answer is another one or not: what couldn't be watched before may be
    /// possible now. Also when System Settings comes to the front.
    @ObservationIgnored var onRefresh: (() -> Void)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var settings = SettingsWatch(
        isInFront: NSWorkspace.shared.frontmostApplication?.bundleIdentifier == AccessibilityAccess.settingsID
    )

    private nonisolated static let settingsID = "com.apple.systempreferences"
    private static let askedKey = "askedForAccessibility"

    /// Makes the question one about every app. macOS has the two names from 27.3 on. They are looked up while
    /// Tact runs, so that it also builds with an SDK that doesn't know them. Safe on any thread: two texts of
    /// macOS that never change.
    private nonisolated(unsafe) static let everyAppOption: (key: CFString, value: CFString)? = {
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
            MainActor.assumeIsolated { self?.cameBack() }
        }
        // Or on to the app that is to be typed into: nobody gets there without leaving System Settings, or quitting it.
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let isSettings = app?.bundleIdentifier == AccessibilityAccess.settingsID
            let isApp = app?.activationPolicy == .regular
            MainActor.assumeIsolated { self?.cameToFront(isSettings: isSettings, isApp: isApp) }
        }
        center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == AccessibilityAccess.settingsID else {
                return
            }
            MainActor.assumeIsolated { self?.cameBack() }
        }
    }

    private func cameToFront(isSettings: Bool, isApp: Bool) {
        guard settings.cameToFront(isSettings: isSettings, isApp: isApp) else {
            return
        }
        if settings.isInFront {
            // Not asked now: nothing has changed yet, and the taps have to go at once.
            onRefresh?()
        } else {
            refresh()
        }
    }

    /// Tact is in front, or System Settings is gone.
    private func cameBack() {
        _ = settings.left()
        refresh()
    }

    /// As macOS says right now. Asking this shows nothing. Called from the thread that listens to the keys too.
    nonisolated static func currentReach() -> Reach {
        let told = toldReach()
        // Once Tact is taken off the list, macOS goes on saying that it is allowed until Tact is opened again.
        return told == .everyApp && !canKeepEvents() ? .nowhere : told
    }

    /// Whether macOS really lets Tact keep an event: it makes no tap for that without the permission. This one is gone
    /// again before it gets any.
    private nonisolated static func canKeepEvents() -> Bool {
        let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .tailAppendEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(1) << CGEventMask(CGEventType.keyDown.rawValue),
            callback: { _, _, event, _ in Unmanaged.passUnretained(event) },
            userInfo: nil
        )
        guard let port else {
            return false
        }
        CFMachPortInvalidate(port)
        return true
    }

    /// What macOS answers when it is asked.
    private nonisolated static func toldReach() -> Reach {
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
        // Set only when it changes: Settings would be drawn again for nothing.
        if now != reach {
            reach = now
        }
        onRefresh?()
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
}
