import ApplicationServices
import Foundation
import os

/// Tells when the key for voice typing goes down and up, in whatever app is in front. While nobody dictates
/// it gets changes of the modifier keys and nothing else: what is typed never passes through here. From press
/// to end it hears of the other keys too, to know Esc and shortcuts.
///
/// macOS allows it with the permission of `AccessibilityAccess`, and only when that is for every app.
@MainActor
final class KeyWatcher {
    var onKeyDown: () -> Void = {}
    var onKeyUp: () -> Void = {}
    /// Any other key, while `watchesKeys`.
    var onOtherKey: () -> Void = {}
    /// Kept from the app in front.
    var onEscape: () -> Void = {}
    /// macOS doesn't allow it any more, and nothing is watched.
    var onLost: () -> Void = {}

    /// What is watched, nil for nothing.
    private(set) var key: TypingKey?
    /// Listens for Esc and the other keys as well. Only from the press of the key until the dictation is over.
    var watchesKeys = false {
        didSet {
            if watchesKeys != oldValue {
                followKeys()
            }
        }
    }

    private var modifiers: EventTap?
    private var keys: EventTap?
    private var isDown = false
    /// An Esc that was kept from the app in front hasn't been let go.
    private var escapeIsDown = false
    private let logger = Logger(subsystem: "Kryptic.Tact", category: "Typing")

    /// On the keys that Tact presses itself. Any number that others are unlikely to use: "Tact" in ASCII.
    nonisolated static let ownMark: Int64 = 0x5461_6374
    private static let escape: Int64 = 53
    /// What macOS may send of its own when 🌐, which is the fn key, is let go.
    private static let globe: Int64 = 179

    func start(_ key: TypingKey) {
        stop()
        // fn is kept from macOS, which would open the emoji panel or change the input source for it. The
        // others are only listened to.
        let tap = EventTap(for: [.flagsChanged], keepsEvents: key == .function) { [weak self] in
            self?.modifierChanged($0) ?? false
        } onInterruption: { [weak self] in
            self?.wasInterrupted()
        }
        guard let tap else {
            logger.error("Can't watch the key for voice typing")
            return
        }
        modifiers = tap
        self.key = key
    }

    func stop() {
        modifiers?.stop()
        modifiers = nil
        key = nil
        isDown = false
    }

    /// The key counts as up, whatever it did while the screen was locked and nothing was told.
    func forgetKey() {
        isDown = false
    }

    // MARK: The key

    /// Returns whether the event is kept from everyone else.
    private func modifierChanged(_ event: EventTap.Event) -> Bool {
        guard let key else {
            return false
        }
        let down = event.flags & key.flag != 0
        let withOthers = event.flags & key.otherFlags != 0
        guard event.code == key.keyCode else {
            if isDown, !down {
                // Its own event went missing.
                isDown = false
                onKeyUp()
            } else if isDown, withOthers {
                onOtherKey()
            }
            return false
        }
        // Behind ⌘ or ⇧ it is a part of a shortcut, and so is letting it go.
        guard down != isDown, isDown || !withOthers else {
            return false
        }
        isDown = down
        if down {
            onKeyDown()
        } else {
            onKeyUp()
        }
        return key == .function
    }

    /// macOS turned the tap off for a moment. The key may have been let go in it.
    private func wasInterrupted() {
        guard AccessibilityAccess.currentReach() == .everyApp else {
            logger.notice("Voice typing isn't allowed any more")
            if isDown {
                isDown = false
                onKeyUp()
            }
            // Not in the middle of the tap's own call.
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    self?.stop()
                    self?.onLost()
                }
            }
            return
        }
        if isDown, let key, !CGEventSource.keyState(.hidSystemState, key: CGKeyCode(key.keyCode)) {
            isDown = false
            onKeyUp()
        }
    }

    // MARK: The other keys

    private func followKeys() {
        if watchesKeys {
            guard keys == nil else {
                return
            }
            keys = EventTap(for: [.keyDown, .keyUp], keepsEvents: true) { [weak self] in
                self?.keyPressed($0) ?? false
            } onInterruption: {}
            if keys == nil {
                logger.error("Can't watch for Esc")
            }
        } else if keys != nil {
            // Not in the middle of the tap's own call: the key it is asked about would be held up.
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.stopWatchingKeys() }
            }
        }
    }

    /// Esc is kept from the app in front until it is let go, or its repeats would end up there.
    private func stopWatchingKeys() {
        guard !watchesKeys, !escapeIsDown else {
            return
        }
        keys?.stop()
        keys = nil
    }

    /// Returns whether the event is kept from everyone else.
    private func keyPressed(_ event: EventTap.Event) -> Bool {
        guard !event.isOwn else {
            return false
        }
        let isEscape = event.code == Self.escape
        if isEscape, escapeIsDown, event.type == .keyUp || event.isRepeat {
            if event.type == .keyUp {
                escapeIsDown = false
                followKeys()
            }
            return true
        }
        guard watchesKeys else {
            // The Esc it still waited for never came up.
            escapeIsDown = false
            followKeys()
            return false
        }
        if key == .function, event.code == Self.globe {
            return true
        }
        guard event.type == .keyDown else {
            return false
        }
        if isEscape {
            escapeIsDown = true
            onEscape()
        } else {
            onOtherKey()
        }
        return isEscape
    }
}

/// Events of the keyboard, on their way to the app in front. Listens until `stop`, which has to be called
/// before it is let go.
@MainActor
private final class EventTap {
    /// What there is to know of an event. The event itself stays where it came from.
    struct Event: Sendable {
        var type: CGEventType
        var code: Int64
        var flags: UInt64
        var isRepeat: Bool
        /// Pressed by Tact, not by a person.
        var isOwn: Bool
    }

    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private let onEvent: (Event) -> Bool
    private let onInterruption: () -> Void

    /// `onEvent` says whether the event is kept from everyone else, which only counts with `keepsEvents`.
    /// Nil when macOS doesn't allow it.
    init?(for types: [CGEventType], keepsEvents: Bool, onEvent: @escaping (Event) -> Bool, onInterruption: @escaping () -> Void) {
        self.onEvent = onEvent
        self.onInterruption = onInterruption
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
        port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: keepsEvents ? .defaultTap : .listenOnly,
            eventsOfInterest: mask,
            callback: eventArrived,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        )
        guard let port else {
            return nil
        }
        source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    func stop() {
        guard let port else {
            return
        }
        CGEvent.tapEnable(tap: port, enable: false)
        CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        CFMachPortInvalidate(port)
        self.port = nil
        source = nil
    }

    fileprivate func arrived(_ event: Event) -> Bool {
        port != nil && onEvent(event)
    }

    /// macOS turns a tap off that was slow to answer once. Without the permission it stays off: every key
    /// would wait for it in vain.
    fileprivate func wasTurnedOff() {
        guard let port else {
            return
        }
        if AccessibilityAccess.currentReach() == .everyApp {
            CGEvent.tapEnable(tap: port, enable: true)
        }
        onInterruption()
    }
}

/// Called on the main thread, where the taps' run loop is. Returns nil for an event nobody else gets.
private func eventArrived(
    _ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent, _ context: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let context else {
        return Unmanaged.passUnretained(event)
    }
    let tap = Unmanaged<EventTap>.fromOpaque(context).takeUnretainedValue()
    // There is no event with these two.
    guard type != .tapDisabledByTimeout, type != .tapDisabledByUserInput else {
        MainActor.assumeIsolated { tap.wasTurnedOff() }
        return nil
    }
    let arrived = EventTap.Event(
        type: type,
        code: event.getIntegerValueField(.keyboardEventKeycode),
        flags: event.flags.rawValue,
        isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
        isOwn: event.getIntegerValueField(.eventSourceUserData) == KeyWatcher.ownMark
    )
    let isKept = MainActor.assumeIsolated { tap.arrived(arrived) }
    return isKept ? nil : Unmanaged.passUnretained(event)
}
