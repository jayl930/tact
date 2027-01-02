import ApplicationServices
import Foundation
import os
import TactAudio
import TactCore

/// Tells when the key for voice typing goes down and up, in whatever app is in front. While nobody dictates
/// it gets changes of the modifier keys and nothing else: what is typed never passes through here. From press
/// to end it hears of the other keys too, to know Esc and shortcuts.
///
/// What an event means is for `KeyWatch` to say, on a thread of its own (see `KeyListener`). Here it arrives in
/// order, a moment later, with the time it happened at on `HostClock`.
///
/// macOS allows it with the permission of `AccessibilityAccess`, and only when that is for every app.
@MainActor
final class KeyWatcher {
    var onKeyDown: (Double) -> Void = { _ in }
    var onKeyUp: (Double) -> Void = { _ in }
    /// Any other key, from the press until the dictation is over.
    var onOtherKey: (Double) -> Void = { _ in }
    /// Kept from the app in front.
    var onEscape: () -> Void = {}
    /// None of the modifiers that `awaitRelease` was asked about is down any more, or nobody can tell from now on.
    var onRelease: () -> Void = {}
    /// macOS doesn't allow it any more, and nothing is watched.
    var onLost: () -> Void = {}

    /// What is watched, nil for nothing.
    private(set) var key: TypingKey?
    private var listener: KeyListener?
    /// The last press that was told in this round.
    private var press = 0
    /// Counts up when all that was told is past. What was on its way then belongs to nothing any more.
    private var round = 0
    private let logger = Logger(subsystem: "Kryptic.Tact", category: "Typing")

    /// On the keys that Tact presses itself. Any number that others are unlikely to use: "Tact" in ASCII.
    nonisolated static let ownMark: Int64 = 0x5461_6374

    /// False when macOS doesn't let it, and nothing is watched then.
    func start(_ key: TypingKey) -> Bool {
        stop()
        let listener = KeyListener(key.watched, round: round) { [weak self] news, round in
            // Not a Task: these have to arrive in the order they happened.
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.heard(news, in: round) }
            }
        }
        guard listener.start() else {
            return false
        }
        self.listener = listener
        self.key = key
        return true
    }

    func stop() {
        listener?.stop()
        listener = nil
        key = nil
        beginRound()
        onRelease()
    }

    /// The key counts as up, whatever it did while the screen was locked and nothing was told.
    func forgetKey() {
        beginRound()
        listener?.forget(round)
    }

    private func beginRound() {
        round += 1
        press = 0
    }

    /// Nothing is heard or typed any more, so the other keys aren't listened to either.
    func isOver() {
        listener?.isOver(press)
    }

    /// What was said before is typed once more. Esc can stop that too.
    func goesOn() {
        listener?.goesOn()
    }

    /// Has `onRelease` called once none of these modifiers is down. False when nothing is watched: it never comes then.
    func awaitRelease(of flags: UInt64) -> Bool {
        listener?.awaitRelease(of: flags)
        return listener != nil
    }

    private func heard(_ news: KeyListener.News, in round: Int) {
        guard round == self.round else {
            return
        }
        switch news {
        case .signal(.pressed(let press), let time):
            self.press = press
            onKeyDown(time)
        case .signal(.letGo, let time): onKeyUp(time)
        case .signal(.otherKey, let time): onOtherKey(time)
        case .signal(.escape, _): onEscape()
        case .released: onRelease()
        case .lost:
            logger.notice("Voice typing isn't allowed any more")
            stop()
            onLost()
        }
    }
}

/// Listens to the keyboard on a thread of its own. macOS holds an event back until whoever keeps some of them has
/// answered: with fn as the key that is every press of a modifier key in every app, and in a dictation every key. On
/// the main thread the whole Mac's keyboard would wait for whatever Tact is drawing or saving. Here nothing else ever
/// runs, and nothing waits for the main thread.
private final class KeyListener: @unchecked Sendable {
    enum News: Sendable {
        /// What a key meant, and when.
        case signal(KeyWatch.Signal, at: Double)
        /// See `awaitRelease`.
        case released
        /// macOS doesn't allow it any more. Nothing comes after it.
        case lost
    }

    private let key: KeyWatch.Key
    private let tell: @Sendable (News, _ round: Int) -> Void
    private let logger = Logger(subsystem: "Kryptic.Tact", category: "Typing")
    /// The thread's. Set before `start` returns, and never again.
    private var loop: CFRunLoop?

    // Only touched on the thread.
    private var watch: KeyWatch
    private var round: Int
    private var modifiers: EventTap?
    private var keys: EventTap?

    /// `tell` is called on the thread, with the round that `forget` began last.
    init(_ key: KeyWatch.Key, round: Int, tell: @escaping @Sendable (News, _ round: Int) -> Void) {
        self.key = key
        self.round = round
        self.tell = tell
        watch = KeyWatch(key)
    }

    /// Returns once it listens, or false when macOS doesn't allow it. `stop` has to be called in the end.
    func start() -> Bool {
        let isReady = DispatchSemaphore(value: 0)
        // The thread holds on to this object until it ends, and the taps are gone by then.
        let thread = Thread { [self] in
            modifiers = EventTap(for: [.flagsChanged], keepsEvents: key.isKept) { [weak self] in
                self?.modifierChanged($0) ?? false
            } onTurnedOff: { [weak self] in
                self?.wasTurnedOff()
            }
            loop = modifiers == nil ? nil : CFRunLoopGetCurrent()
            isReady.signal()
            if modifiers != nil {
                CFRunLoopRun()
            }
        }
        thread.name = "Kryptic.Tact.typing.keys"
        thread.qualityOfService = .userInteractive
        thread.start()
        isReady.wait()
        return loop != nil
    }

    func stop() {
        perform { $0.close() }
    }

    func forget(_ round: Int) {
        perform {
            $0.round = round
            $0.watch.forget()
            $0.followKeys()
        }
    }

    func isOver(_ press: Int) {
        perform {
            $0.watch.isOver(press: press)
            $0.followKeys()
        }
    }

    func goesOn() {
        perform {
            $0.watch.goesOn()
            $0.followKeys()
        }
    }

    /// Tells `released` once none of these modifiers is down, which may be now.
    func awaitRelease(of flags: UInt64) {
        perform {
            if $0.watch.awaitRelease(of: flags, now: CGEventSource.flagsState(.hidSystemState).rawValue) {
                $0.tell(.released, $0.round)
            }
        }
    }

    // MARK: On the thread

    /// Has this done on the thread, after what it is doing now.
    private func perform(_ work: @escaping @Sendable (KeyListener) -> Void) {
        guard let loop else {
            return
        }
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { [weak self] in
            if let self {
                work(self)
            }
        }
        CFRunLoopWakeUp(loop)
    }

    /// Ends the thread.
    private func close() {
        modifiers?.stop()
        modifiers = nil
        keys?.stop()
        keys = nil
        CFRunLoopStop(CFRunLoopGetCurrent())
    }

    /// Returns whether the event is kept from everyone else.
    private func modifierChanged(_ event: EventTap.Event) -> Bool {
        take(watch.modifier(code: event.code, flags: event.flags))
    }

    /// Returns whether the event is kept from everyone else.
    private func keyPressed(_ event: EventTap.Event) -> Bool {
        take(watch.other(code: event.code, goesDown: event.type == .keyDown, isRepeat: event.isRepeat, isOwn: event.isOwn))
    }

    private func take(_ answer: KeyWatch.Answer) -> Bool {
        if let signal = answer.signal {
            tell(.signal(signal, at: HostClock.now), round)
        }
        if answer.isReleased {
            tell(.released, round)
        }
        followKeys()
        return answer.isKept
    }

    /// Listens to the other keys as well, or stops that.
    private func followKeys() {
        // Once `modifiers` is gone this thread ends, and an event of another tap would wait for it in vain.
        guard modifiers != nil else {
            return
        }
        if watch.needsKeys {
            guard keys == nil else {
                return
            }
            keys = EventTap(for: [.keyDown, .keyUp], keepsEvents: true) { [weak self] in
                self?.keyPressed($0) ?? false
            } onTurnedOff: { [weak self] in
                self?.wasTurnedOff()
            }
            if keys == nil {
                logger.error("Can't watch for Esc")
            }
        } else if keys != nil {
            // Not in the middle of the tap's own call: the key it is asked about would be held up.
            perform {
                if !$0.watch.needsKeys {
                    $0.keys?.stop()
                    $0.keys = nil
                }
            }
        }
    }

    /// macOS turned a tap off: an answer took too long, or the permission is gone. Without that it stays off, or
    /// every key would wait for it in vain.
    private func wasTurnedOff() {
        let isAllowed = AccessibilityAccess.currentReach() == .everyApp
        // The key may have been let go in the meantime.
        let isStillDown = isAllowed && CGEventSource.keyState(.hidSystemState, key: CGKeyCode(key.code))
        if let signal = watch.missedSomething(isStillDown: isStillDown) {
            tell(.signal(signal, at: HostClock.now), round)
        }
        guard isAllowed else {
            tell(.lost, round)
            perform { $0.close() }
            return
        }
        modifiers?.turnOn()
        keys?.turnOn()
    }
}

/// Events of the keyboard, on their way to the app in front. Made, asked and stopped on one thread, whose run loop it
/// listens on. It listens until `stop`, which has to be called before it is let go.
private final class EventTap {
    /// What there is to know of an event. The event itself stays where it came from.
    struct Event {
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
    private let onTurnedOff: () -> Void

    /// `onEvent` says whether the event is kept from everyone else, which only counts with `keepsEvents`.
    /// Nil when macOS doesn't allow it.
    init?(for types: [CGEventType], keepsEvents: Bool, onEvent: @escaping (Event) -> Bool, onTurnedOff: @escaping () -> Void) {
        self.onEvent = onEvent
        self.onTurnedOff = onTurnedOff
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
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        turnOn()
    }

    func turnOn() {
        if let port {
            CGEvent.tapEnable(tap: port, enable: true)
        }
    }

    func stop() {
        guard let port else {
            return
        }
        CGEvent.tapEnable(tap: port, enable: false)
        CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .commonModes)
        CFMachPortInvalidate(port)
        self.port = nil
        source = nil
    }

    fileprivate func arrived(_ event: Event) -> Bool {
        port != nil && onEvent(event)
    }

    fileprivate func wasTurnedOff() {
        if port != nil {
            onTurnedOff()
        }
    }
}

/// Called on the thread the tap was made on. Returns nil for an event nobody else gets.
private func eventArrived(
    _ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent, _ context: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let context else {
        return Unmanaged.passUnretained(event)
    }
    let tap = Unmanaged<EventTap>.fromOpaque(context).takeUnretainedValue()
    // There is no event with these two.
    guard type != .tapDisabledByTimeout, type != .tapDisabledByUserInput else {
        tap.wasTurnedOff()
        return nil
    }
    let isKept = tap.arrived(EventTap.Event(
        type: type,
        code: event.getIntegerValueField(.keyboardEventKeycode),
        flags: event.flags.rawValue,
        isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
        isOwn: event.getIntegerValueField(.eventSourceUserData) == KeyWatcher.ownMark
    ))
    return isKept ? nil : Unmanaged.passUnretained(event)
}
