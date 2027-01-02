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

    public init(_ key: Key) {
        self.key = key
    }

    /// The other keys have to be heard too, for Esc and shortcuts. Esc is kept until it is let go, or its repeats
    /// would end up in the app in front.
    public var needsKeys: Bool { isDictating || escapeIsDown }

    /// A modifier key went down or up. `flags` are those after it.
    public mutating func modifier(code: Int64, flags: UInt64) -> Answer {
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
    }
}
