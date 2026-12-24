import Foundation

/// When Tact asks whether to record a meeting, and when it says that one is over. A pure state machine:
/// the app tells it which meeting apps use the microphone, whether Tact records and what time it is, on a
/// clock that only goes forward. It never starts or stops a recording.
public struct MeetingPrompts: Equatable, Sendable {
    public enum Prompt: Equatable, Sendable {
        /// This app has a meeting that isn't being recorded.
        case started(app: String)
        /// The meeting in the recording is over, and Tact still records.
        case ended
    }

    /// A microphone test, or a page that only looks at the microphone, is shorter than this.
    public static let settles = 5.0
    /// Changing the microphone or the room lets go of it for a moment.
    public static let gap = 10.0
    /// How long the question at the start waits for an answer.
    public static let stays = 30.0
    /// What is left of that, at least, after the pointer or the list of meetings held it.
    public static let staysAfterHold = 5.0

    private struct Use: Equatable {
        var since: Double
        /// When it let go of the microphone; nil while it uses it.
        var offSince: Double?
        /// It has used the microphone long enough to be a meeting.
        var isMeeting = false
    }

    public private(set) var prompt: Prompt?
    private var uses: [String: Use] = [:]
    private var isRecording = false
    /// A meeting was going on during this recording, and its end hasn't been answered.
    private var recordsMeeting = false
    private var expires: Double?
    private var isHeld = false

    public init() {}

    /// The meeting apps that use the microphone now.
    public mutating func microphone(usedBy apps: Set<String>, at now: Double) {
        // What was due before this change comes first: an app that comes back after the gap is a new meeting.
        advance(to: now)
        for (app, use) in uses where !apps.contains(app) && use.offSince == nil {
            if use.isMeeting {
                uses[app]?.offSince = now
            } else {
                uses[app] = nil
            }
        }
        for app in apps {
            if uses[app] == nil {
                uses[app] = Use(since: now)
            } else {
                uses[app]?.offSince = nil
            }
        }
    }

    public mutating func recording(_ active: Bool, at now: Double) {
        advance(to: now)
        guard active != isRecording else {
            return
        }
        isRecording = active
        recordsMeeting = active && hasMeeting
        // Recording answers the question at the start, and stopping the one at the end.
        close()
    }

    /// Moves on to `now`, and to what is due by then.
    public mutating func advance(to now: Double) {
        if prompt != nil, !isHeld, let expires, now >= expires {
            close()
        }
        for (app, use) in uses.sorted(by: { $0.value.since < $1.value.since }) {
            if let offSince = use.offSince {
                if now - offSince >= Self.gap {
                    uses[app] = nil
                    ended(app)
                }
            } else if !use.isMeeting, now - use.since >= Self.settles {
                uses[app]?.isMeeting = true
                started(app, at: now)
            }
        }
    }

    /// When to call `advance` next, if nothing happens before; nil when nothing is due.
    public var nextChange: Double? {
        var times = uses.values.compactMap { use in
            use.offSince.map { $0 + Self.gap } ?? (use.isMeeting ? nil : use.since + Self.settles)
        }
        if prompt != nil, !isHeld, let expires {
            times.append(expires)
        }
        return times.min()
    }

    /// The card's × was clicked: not this meeting, or keep recording. Asks again only for another meeting.
    public mutating func dismiss() {
        if prompt == .ended {
            recordsMeeting = false
        }
        close()
    }

    /// The pointer is on the card, or its list of meetings is open: it doesn't leave meanwhile.
    public mutating func hold(_ held: Bool, at now: Double) {
        guard held != isHeld, prompt != nil else {
            return
        }
        isHeld = held
        if !held, let expires {
            self.expires = max(expires, now + Self.staysAfterHold)
        }
    }

    private var hasMeeting: Bool { uses.values.contains(where: \.isMeeting) }

    private mutating func started(_ app: String, at now: Double) {
        if isRecording {
            recordsMeeting = true
            // The meeting goes on, or the next one began: not over after all.
            if prompt == .ended {
                close()
            }
        } else {
            show(.started(app: app), until: now + Self.stays)
        }
    }

    private mutating func ended(_ app: String) {
        if prompt == .started(app: app) {
            close()
        }
        // It waits for an answer however long it takes: Tact is still recording.
        if isRecording, recordsMeeting, !hasMeeting {
            show(.ended, until: nil)
        }
    }

    private mutating func show(_ prompt: Prompt, until: Double?) {
        self.prompt = prompt
        expires = until
        isHeld = false
    }

    private mutating func close() {
        prompt = nil
        expires = nil
        isHeld = false
    }
}
