/// How one source does: when the watchdog starts it again, and when that hasn't helped. Silence is not
/// failure: only a missing callback counts.
struct SourceHealth: Equatable, Sendable {
    enum Step: Equatable, Sendable {
        /// Audio comes, or isn't overdue yet.
        case fine
        /// Nothing comes, but the last restart still has time.
        case wait
        /// Nothing comes: start it again. `isLost` the one time it turns out that this doesn't help.
        case restart(isLost: Bool)
    }

    /// No callback for this many seconds is a stall.
    static let stall = 5.0
    private static let triesBeforeLost = 3
    private static let backoff = 3.0
    private static let longestBackoff = 30.0

    /// Since it last gave audio.
    private(set) var restarts = 0
    private(set) var isLost = false
    /// The restarts while recording. Nobody misses a source during a pause, so those don't count towards lost.
    private var tries = 0
    private var nextRestart: Double = 0

    /// `lastAudio` is when audio last came, or could have come at the earliest. Follow a restart with `restarted`.
    mutating func step(lastAudio: Double, isPaused: Bool, at now: Double) -> Step {
        guard now - lastAudio > Self.stall else {
            self = SourceHealth()
            return .fine
        }
        guard now >= nextRestart else {
            return .wait
        }
        restarts += 1
        guard !isPaused else {
            return .restart(isLost: false)
        }
        let turnsLost = tries == Self.triesBeforeLost
        tries += 1
        isLost = isLost || turnsLost
        return .restart(isLost: turnsLost)
    }

    /// `now` is after the restart, which can take seconds itself.
    mutating func restarted(at now: Double) {
        nextRestart = now + min(Self.longestBackoff, Self.backoff * Double(restarts))
    }
}
