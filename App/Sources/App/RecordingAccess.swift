import AppKit
import AVFoundation
import CoreGraphics
import Observation

/// What macOS lets Tact record: the microphone, and what the Mac plays. Asked for at setup, so nobody
/// has to open System Settings and restart Tact right before a call.
@MainActor
@Observable
final class RecordingAccess {
    enum State {
        case notAllowed
        /// Been to System Settings for it since Tact opened. macOS applies the switch to the next launch, so
        /// Tact can't tell whether it was turned on.
        case needsReopening
        case allowed
    }

    private(set) var microphone = RecordingAccess.microphoneState
    private(set) var systemAudio = RecordingAccess.State.notAllowed
    /// Asked for system audio since Tact opened.
    private(set) var asked = false
    /// Asked for it in an earlier launch: macOS shows its window only the first time.
    @ObservationIgnored let askedBefore: Bool
    /// Back from System Settings after asking: not before, or "Reopen" would show with nothing turned on.
    @ObservationIgnored private var beenToSettings = false
    /// Waits for Tact to quit, to open it again.
    @ObservationIgnored private var reopening: Process?
    @ObservationIgnored private let defaults: UserDefaults

    private static let askedKey = "askedForSystemAudio"
    private static let reopenedKey = "reopenedForAccess"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        askedBefore = defaults.bool(forKey: Self.askedKey)
        refresh()
        // Allowed in System Settings, then back here.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == "com.apple.systempreferences" else {
                return
            }
            MainActor.assumeIsolated { self?.leftSettings() }
        }
    }

    private func leftSettings() {
        beenToSettings = asked
        refresh()
    }

    func refresh() {
        microphone = Self.microphoneState
        systemAudio = Self.allowsSystemAudio ? .allowed : beenToSettings ? .needsReopening : .notAllowed
    }

    /// As macOS says right now. Asking this shows nothing.
    static var allowsSystemAudio: Bool { CGPreflightScreenCaptureAccess() }

    private static var microphoneState: State {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized ? .allowed : .notAllowed
    }

    /// macOS asks once. After that the switch is in System Settings.
    func allowMicrophone() {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined else {
            openSettings("Privacy_Microphone")
            return
        }
        Task {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
            refresh()
        }
    }

    /// macOS asks once, in a window that leads to System Settings. After that Tact opens them itself.
    func allowSystemAudio() {
        asked = true
        if defaults.bool(forKey: Self.askedKey) {
            openSystemAudioSettings()
        } else {
            defaults.set(true, forKey: Self.askedKey)
            _ = CGRequestScreenCaptureAccess()
        }
        refresh()
    }

    func openSystemAudioSettings() {
        openSettings("Privacy_ScreenCapture")
    }

    private func openSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Quits, and opens again once this Tact is gone: two at a time would share one library. A download
    /// picks up where it left off. Waits as long as quitting takes: a recording is saved first.
    func reopenTact() {
        cancelReopening()
        let script = """
        while /bin/kill -0 "$0" 2>/dev/null; do /bin/sleep 0.1; done
        /usr/bin/open "$1"
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
        guard (try? process.run()) != nil else {
            return
        }
        reopening = process
        defaults.set(true, forKey: Self.reopenedKey)
        NSApp.terminate(nil)
    }

    /// The user chose not to quit after all: a later quit must not open Tact again.
    func cancelReopening() {
        reopening?.terminate()
        reopening = nil
        defaults.removeObject(forKey: Self.reopenedKey)
    }

    /// Whether this launch is `reopenTact`'s: the window comes back with it. True once.
    func takeReopened() -> Bool {
        let reopened = defaults.bool(forKey: Self.reopenedKey)
        defaults.removeObject(forKey: Self.reopenedKey)
        return reopened
    }
}
