/// What voice typing makes of the keyboard, as a pure state machine: which events mean something, and which are
/// kept from the app in front. The app's `KeyWatcher` feeds it what macOS tells, on a thread of its own, and every
/// key somebody presses waits for the answer. So all it takes to give one is in here, and nothing has to be asked
/// of anybody else.
public struct KeyWatch: Equatable, Sendable {
    /// The key that is held to talk.
    public struct Key: Equatable, Sendable {
        /// The virtual key code of its events.
        public var code: Int64
        /// The bit of an event's flags that is set while it is down.
        public var flag: UInt64
        /// The bits of every other modifier.
        public var otherFlags: UInt64
        /// Nobody else gets it, because macOS would do something for it.
        public var isKept: Bool

        public init(code: Int64, flag: UInt64, otherFlags: UInt64, isKept: Bool) {
            self.code = code
            self.flag = flag
            self.otherFlags = otherFlags
            self.isKept = isKept
        }
    }

    public enum Signal: Equatable, Sendable {
        /// The key went down. Presses are counted from 1.
        case pressed(Int)
        case letGo
        /// Any other key was pressed.
        case otherKey
        case escape
    }

    /// What becomes of an event.
    public struct Answer: Equatable, Sendable {
        /// Everyone else doesn't get it.
        public var isKept = false
        public var signal: Signal?
        /// None of the modifiers that `awaitRelease` was asked about is down any more. Told once.
        public var isReleased = false
    }

    /// What becomes of a dictation when the key that is watched changes.
    public enum Ending: Equatable, Sendable {
        /// Nothing ends: no key was watched, and what is still to be typed goes on.
        case untouched
        /// What was said until now is typed.
        case finished
        case dropped
    }

    /// - Parameters:
    ///   - wasWatching: a key was watched until now.
    ///   - isOn: voice typing is switched on.
    ///   - mayListen: macOS allows it, and the taps may exist right now.
    public static func ending(wasWatching: Bool, isOn: Bool, mayListen: Bool) -> Ending {
        guard wasWatching else {
            return .untouched
        }
        // Nobody chose to throw away what they said only because Tact may not listen any more. Who switches voice
        // typing off, or takes another key, is done with it.
        return isOn && !mayListen ? .finished : .dropped
    }

    private static let escape: Int64 = 53
    /// What macOS may send of its own when 🌐, which is the fn key, is let go.
    private static let globe: Int64 = 179

    private let key: Key
    private var isDown = false
    private var presses = 0
    /// From the press of the key until the dictation is over.
    private var isDictating = false
    /// An Esc that was kept from the app in front hasn't been let go.
    private var escapeIsDown = false
    /// The modifiers somebody waits for, until none of them is down. 0: nobody waits.
    private var awaited: UInt64 = 0

    public init(_ key: Key) {
        self.key = key
    }

    /// The other keys have to be heard too, for Esc and shortcuts. Esc is kept until it is let go, or its repeats
    /// would end up in the app in front.
    public var needsKeys: Bool { isDictating || escapeIsDown }

    /// A modifier key went down or up. `flags` are those after it.
    public mutating func modifier(code: Int64, flags: UInt64) -> Answer {
        var answer = keyChanged(code: code, flags: flags)
        if awaited != 0, flags & awaited == 0 {
            awaited = 0
            answer.isReleased = true
        }
        return answer
    }

    /// Somebody waits until none of these modifiers is down, in place of whoever waited before. `now`: those that are
    /// down. True when there is nothing to wait for; else an answer says `isReleased` once.
    public mutating func awaitRelease(of flags: UInt64, now: UInt64) -> Bool {
        let isReleased = flags & now == 0
        awaited = isReleased ? 0 : flags
        return isReleased
    }

    private mutating func keyChanged(code: Int64, flags: UInt64) -> Answer {
        let down = flags & key.flag != 0
        let withOthers = flags & key.otherFlags != 0
        guard code == key.code else {
            if isDown, !down {
                // Its own event went missing.
                isDown = false
                return Answer(signal: .letGo)
            }
            return Answer(signal: isDown && withOthers ? .otherKey : nil)
        }
        // Behind ⌘ or ⇧ it is a part of a shortcut, and so is letting it go.
        guard down != isDown, isDown || !withOthers else {
            return Answer()
        }
        isDown = down
        guard down else {
            return Answer(isKept: key.isKept, signal: .letGo)
        }
        presses += 1
        isDictating = true
        return Answer(isKept: key.isKept, signal: .pressed(presses))
    }

    /// Any key but a modifier. `isOwn`: pressed by Tact, not by a person.
    public mutating func other(code: Int64, goesDown: Bool, isRepeat: Bool, isOwn: Bool) -> Answer {
        guard !isOwn else {
            return Answer()
        }
        let isEscape = code == Self.escape
        if isEscape, escapeIsDown, !goesDown || isRepeat {
            escapeIsDown = goesDown
            return Answer(isKept: true)
        }
        guard isDictating else {
            // The Esc it still waited for never came up.
            escapeIsDown = false
            return Answer()
        }
        if key.isKept, code == Self.globe {
            return Answer(isKept: true)
        }
        guard goesDown else {
            return Answer()
        }
        guard isEscape else {
            return Answer(signal: .otherKey)
        }
        escapeIsDown = true
        return Answer(isKept: true, signal: .escape)
    }

    /// Nothing was told for a moment, and the key may have been let go in it.
    public mutating func missedSomething(isStillDown: Bool) -> Signal? {
        guard isDown, !isStillDown else {
            return nil
        }
        isDown = false
        return .letGo
    }

    /// What was said before is made into text once more, without a press. Esc can stop that too.
    public mutating func goesOn() {
        isDictating = true
    }

    /// The dictation of this press is over. If the key was pressed again meanwhile, that one goes on.
    public mutating func isOver(press: Int) {
        if press == presses {
            isDictating = false
        }
    }

    /// Every dictation is over and every key counts as up, whatever it did while the screen was locked and nothing
    /// was told. The next press is number 1 again.
    public mutating func forget() {
        presses = 0
        isDown = false
        isDictating = false
        escapeIsDown = false
        awaited = 0
    }
}

/// Whether System Settings is where the person works right now. Only there can they take the permission for the
/// keyboard away, and with a tap that keeps events the whole Mac's keyboard and mouse may freeze at that moment. So no
/// tap exists while it is in front.
public struct SettingsWatch: Equatable, Sendable {
    public private(set) var isInFront: Bool

    public init(isInFront: Bool) {
        self.isInFront = isInFront
    }

    /// An app came to the front. `isApp`: one with a Dock icon. What has none may be macOS asking for the password in
    /// the middle of a change, and that change is made only after it: System Settings isn't left by that.
    /// Returns whether anything is another way now.
    public mutating func cameToFront(isSettings: Bool, isApp: Bool) -> Bool {
        guard isSettings || isApp else {
            return false
        }
        return set(isSettings)
    }

    /// System Settings was quit, or Tact itself is in front. Returns whether anything is another way now.
    public mutating func left() -> Bool {
        set(false)
    }

    private mutating func set(_ isInFront: Bool) -> Bool {
        defer { self.isInFront = isInFront }
        return isInFront != self.isInFront
    }
}
