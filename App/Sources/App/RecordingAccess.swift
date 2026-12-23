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
        /// Sent to System Settings since Tact opened. macOS applies the switch to the next launch, so
        /// Tact can't tell whether it was turned on.
        case needsReopening
        case allowed
    }

    private(set) var microphone = RecordingAccess.microphoneState
    private(set) var systemAudio = RecordingAccess.State.notAllowed
    @ObservationIgnored private var sentToSettings = false
    @ObservationIgnored private let defaults: UserDefaults

    private static let askedKey = "askedForSystemAudio"
    private static let reopenedKey = "reopenedForAccess"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        refresh()
        // Allowed in System Settings, then back here.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        microphone = Self.microphoneState
        systemAudio = CGPreflightScreenCaptureAccess() ? .allowed : sentToSettings ? .needsReopening : .notAllowed
    }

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
        sentToSettings = true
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
    /// picks up where it left off.
    func reopenTact() {
        let script = """
        for i in $(/usr/bin/seq 100); do
          /bin/kill -0 "$0" 2>/dev/null || { /usr/bin/open "$1"; exit; }
          /bin/sleep 0.1
        done
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
        guard (try? process.run()) != nil else {
            return
        }
        defaults.set(true, forKey: Self.reopenedKey)
        NSApp.terminate(nil)
    }

    /// Whether this launch is `reopenTact`'s: the window comes back with it. True once.
    func takeReopened() -> Bool {
        let reopened = defaults.bool(forKey: Self.reopenedKey)
        defaults.removeObject(forKey: Self.reopenedKey)
        return reopened
    }
}
