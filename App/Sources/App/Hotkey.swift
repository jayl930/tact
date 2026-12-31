import Carbon
import Foundation
import Observation
import TactCore

/// The record shortcut, heard in every app. Carbon hot keys need no Accessibility permission.
@MainActor
@Observable
final class Hotkey {
    @ObservationIgnored var onPress: (() -> Void)?
    /// macOS turned the shortcut down, as when another app holds it.
    private(set) var isRefused = false
    @ObservationIgnored private var hotKey: EventHotKeyRef?
    private let settings: AppSettings

    init(settings: AppSettings) {
        self.settings = settings
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        // Unretained, and never taken off again: AppModel holds this for as long as Tact runs.
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else {
                return OSStatus(eventNotHandledErr)
            }
            let hotkey = Unmanaged<Hotkey>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async {
                MainActor.assumeIsolated { hotkey.onPress?() }
            }
            return noErr
        }, 1, &spec, context, nil)
    }

    /// While the next shortcut is pressed in Settings: the one in use would record.
    var isResting: Bool { hotKey == nil && !isRefused }

    /// Hears the shortcut in the settings, and no earlier one.
    func listen() {
        rest()
        let shortcut = settings.recordShortcut
        let id = EventHotKeyID(signature: OSType(0x5441_4354), id: 1)  // "TACT"
        let status = RegisterEventHotKey(UInt32(shortcut.keyCode), shortcut.modifiers.carbon, id, GetApplicationEventTarget(), 0, &hotKey)
        isRefused = status != noErr
    }

    func rest() {
        if let hotKey {
            UnregisterEventHotKey(hotKey)
        }
        hotKey = nil
        isRefused = false
    }
}

private extension Shortcut.Modifiers {
    var carbon: UInt32 {
        let keys: [(Self, Int)] = [(.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey)]
        return keys.reduce(0) { contains($1.0) ? $0 | UInt32($1.1) : $0 }
    }
}
