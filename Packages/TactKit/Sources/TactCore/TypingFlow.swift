/// Voice typing's key as a pure state machine. The app's controller feeds it the keys and performs the
/// effects it returns, so every way through it is unit tested without a keyboard or a microphone.
///
/// Held, the key types what is said until it is let go. Tapped twice, it stays on without being held until
/// it is pressed again. Making the text is none of its business: the next press is heard at once, however far
/// the last dictation has got. Times are seconds on any clock that only goes forward.
public struct TypingFlow: Equatable, Sendable {
    public enum Event: Equatable, Sendable {
        case keyDown
        case keyUp
        /// Any other key was pressed.
        case otherKey
        case escape
        /// Somebody began to talk, or nobody does any more. Also sent once when that can be told from then on.
        case speaking(Bool)
        /// The button that finishes.
        case finishRequested
        /// The button that cancels, and whatever ends it from outside, like a locked screen.
        case cancelRequested
        /// `deadline` has come.
        case tick
    }

    public enum Effect: Equatable, Sendable {
        /// Starts to listen. Nothing shows yet: the key may be on its way to a shortcut.
        case begin
        /// It was held for long enough to be meant.
        case showListening
        case showLocked
        /// Stops listening and puts the text in.
        case finish
        /// Drops what was heard, silently.
        case cancel
    }

    /// A press shorter than this is a tap.
    public static let tap = 0.25
    /// A second press this soon after a tap keeps it on.
    public static let again = 0.35
    /// Nothing shows before the key was down for this long.
    public static let show = 0.1
    /// Nobody holds a key for this long: that it was let go never arrived.
    public static let longest = 600.0
    /// Kept on, and nobody has said anything for this long: it was forgotten.
    public static let quiet = 60.0

    private enum State: Equatable, Sendable {
        case idle
        case held(isShown: Bool)
        /// Let go so soon that a second press may follow.
        case tapped(at: Double)
        /// On without the key. The press that did this is still down at first.
        case locked(isHeld: Bool)
    }

    private var state = State.idle
    /// When the first press of this dictation was.
    private var begunAt = 0.0
    /// Since when nobody has talked. Nil while somebody does, and as long as that can't be told: whoever may be
    /// talking isn't cut off.
    private var quietSince: Double?

    public init() {}

    /// Nothing is being heard.
    public var isIdle: Bool { state == .idle }

    /// The key is down for what is being heard.
    public var isHeld: Bool {
        switch state {
        case .held, .locked(isHeld: true): true
        case .idle, .tapped, .locked: false
        }
    }

    /// When `tick` has to be sent, unless something else happens first.
    public var deadline: Double? {
        switch state {
        case .idle: nil
        case .held(let isShown): begunAt + (isShown ? Self.longest : Self.show)
        case .tapped(let time): time + Self.again
        case .locked: quietSince.map { $0 + Self.quiet }
        }
    }

    public mutating func handle(_ event: Event, at time: Double) -> [Effect] {
        // A tick can come late, after a key. What was due goes first.
        var effects: [Effect] = []
        while let deadline, time >= deadline {
            effects += expire()
        }
        return effects + take(event, at: time)
    }

    /// The time of `deadline` has come.
    private mutating func expire() -> [Effect] {
        switch state {
        case .held(isShown: false):
            state = .held(isShown: true)
            return [.showListening]
        case .held(isShown: true), .locked:
            state = .idle
            return [.finish]
        case .tapped:
            state = .idle
            return [.cancel]
        case .idle:
            return []
        }
    }

    private mutating func take(_ event: Event, at time: Double) -> [Effect] {
        switch (state, event) {
        case (.idle, .keyDown):
            state = .held(isShown: false)
            begunAt = time
            quietSince = nil
            return [.begin]
        case (.held, .keyUp) where time - begunAt < Self.tap:
            state = .tapped(at: time)
            return []
        case (.tapped, .keyDown):
            state = .locked(isHeld: true)
            return [.showLocked]
        case (.locked(isHeld: true), .keyUp):
            state = .locked(isHeld: false)
            return []
        case (_, .speaking(let isSpeaking)):
            quietSince = isSpeaking ? nil : time
            return []
        case (.held, .keyUp), (.locked, .keyDown), (.held, .finishRequested), (.locked, .finishRequested):
            state = .idle
            return [.finish]
        // With the key down another one makes a shortcut of it, like ⌥←. Once it is on by itself, the person
        // may type.
        case (.held, .otherKey), (.tapped, .otherKey), (.locked(isHeld: true), .otherKey):
            return cancel()
        case (.held, .escape), (.tapped, .escape), (.locked, .escape),
             (.held, .cancelRequested), (.tapped, .cancelRequested), (.locked, .cancelRequested):
            return cancel()
        default:
            return []
        }
    }

    /// The key may still be down. Letting it go then does nothing.
    private mutating func cancel() -> [Effect] {
        state = .idle
        return [.cancel]
    }
}
