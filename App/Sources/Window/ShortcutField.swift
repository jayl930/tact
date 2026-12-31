import AppKit
import Carbon
import DesignSystem
import SwiftUI
import TactCore

/// The record shortcut, as a button. Clicked, it takes the next keys pressed that can be one. Esc, a click
/// elsewhere, a second click or leaving the window keeps the one there was.
struct ShortcutField: View {
    @Environment(AppSettings.self) private var settings
    @Environment(Hotkey.self) private var hotkey
    /// Kept by the page, which says beside it what to press.
    @Binding var isListening: Bool

    var body: some View {
        let title = isListening ? tr("Press keys", "단축키 입력") : settings.recordShortcut.title
        ActionButton(title) { isListening.toggle() }
            .accessibilityLabel(tr("Record shortcut", "녹음 단축키"))
            .accessibilityValue(title)
            .background {
                if isListening {
                    ShortcutKeys(hotkey: hotkey) { shortcut in
                        if let shortcut {
                            settings.recordShortcut = shortcut
                        }
                        isListening = false
                    }
                    .accessibilityHidden(true)
                }
            }
            // Or it would listen again by itself when the page is back at this part.
            .onDisappear { isListening = false }
    }
}

/// Behind the button and as large, for as long as it listens: that is how long the hot key rests.
private struct ShortcutKeys: NSViewRepresentable {
    let hotkey: Hotkey
    /// With the new shortcut, or nil to keep the one there was.
    let onEnd: (Shortcut?) -> Void

    func makeNSView(context: Context) -> Catcher {
        let view = Catcher()
        view.hotkey = hotkey
        view.onEnd = onEnd
        return view
    }

    func updateNSView(_ view: Catcher, context: Context) {}

    static func dismantleNSView(_ view: Catcher, coordinator: ()) {
        view.stop()
    }

    final class Catcher: NSView {
        var hotkey: Hotkey?
        var onEnd: ((Shortcut?) -> Void)?
        private var monitor: Any?
        /// Pressed, and taken once the key is up: still held, it would record as soon as it is heard.
        private var pressed: Shortcut?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window else {
                return
            }
            hotkey?.rest()
            NotificationCenter.default.addObserver(self, selector: #selector(leave), name: NSWindow.didResignKeyNotification, object: window)
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .leftMouseDown, .rightMouseDown]) { [weak self] event in
                self?.takes(event) == true ? nil : event
            }
        }

        /// Every key of the window stays here, so none does anything else. A click goes on to what it is on.
        private func takes(_ event: NSEvent) -> Bool {
            guard event.type == .keyDown || event.type == .keyUp else {
                // One on the button ends it there.
                if event.window !== window || !bounds.contains(convert(event.locationInWindow, from: nil)) {
                    end()
                }
                return false
            }
            guard event.window === window else {
                return false
            }
            guard event.type == .keyDown else {
                if let pressed {
                    end(with: pressed)
                }
                return true
            }
            let modifiers = Shortcut.Modifiers(event.modifierFlags)
            if event.keyCode == 53, modifiers.isEmpty {
                end()
            } else if let shortcut = Shortcut(keyCode: event.keyCode, modifiers: modifiers, key: Self.sign(on: event.keyCode)) {
                pressed = shortcut
            }
            return true
        }

        /// Saved first, so that the hot key is the new one when it is heard again.
        private func end(with shortcut: Shortcut? = nil) {
            onEnd?(shortcut)
            stop()
        }

        @objc private func leave() {
            end()
        }

        /// However it ended, the hot key is heard again from here.
        func stop() {
            guard let monitor else {
                return
            }
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
            hotkey?.listen()
        }

        /// What a key types by itself on a Latin layout: in a Korean input source R is ㄱ.
        private static func sign(on keyCode: UInt16) -> String {
            guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
                  let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
                return ""
            }
            let layout = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
            var deadKeys: UInt32 = 0
            var length = 0
            var characters = [UniChar](repeating: 0, count: 4)
            let status = layout.withUnsafeBytes {
                UCKeyTranslate($0.bindMemory(to: UCKeyboardLayout.self).baseAddress, keyCode, UInt16(kUCKeyActionDisplay), 0,
                               UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, 4, &length, &characters)
            }
            return status == noErr ? String(utf16CodeUnits: characters, count: length) : ""
        }
    }
}

private extension Shortcut.Modifiers {
    init(_ flags: NSEvent.ModifierFlags) {
        self.init()
        let keys: [(NSEvent.ModifierFlags, Self)] = [(.control, .control), (.option, .option), (.shift, .shift), (.command, .command)]
        for (flag, modifier) in keys where flags.contains(flag) {
            insert(modifier)
        }
    }
}
