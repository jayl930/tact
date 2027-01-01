import Foundation

/// When Tact asks whether to record a meeting, and when it says that one is over, was forgotten or isn't
/// recorded as it should be. A pure state machine: the app tells it which meeting apps use the microphone,
/// whether Tact records, how the recording does and what time it is, on a clock that only goes forward. It
/// never starts or stops a recording.
public struct MeetingPrompts: Equatable, Sendable {
    public enum Prompt: Equatable, Sendable {
        /// This app has a meeting that isn't being recorded.
        case started(app: String)
        /// The meeting in the recording is over, and Tact still records.
        case ended
        /// Tact still records, and it seems nobody is meeting any more.
        case forgotten
        /// Something about the recording itself.
        case notice(Notice)
    }

    public enum Notice: Hashable, Sendable {
        case slept, micLost, micSilent, systemAudioLost, systemAudioSilent, lowSpace
    }

    /// A microphone test, or a page that only looks at the microphone, is shorter than this.
    public static let settles = 5.0
    /// Changing the microphone or the room lets go of it for a moment.
    public static let gap = 10.0
    /// How long the question at the start waits for an answer.
    public static let stays = 30.0
    /// What is left of that, at least, after the pointer or the list of meetings held it.
    public static let staysAfterHold = 5.0
    /// A recording this old may have been forgotten, however loud the room is.
    public static let longRecording = 2 * 3_600.0

    private struct Use: Equatable {
        var since: Double
        /// When it let go of the microphone; nil while it uses it.
        var offSince: Double?
        /// It has used the microphone long enough to be a meeting.
        var isMeeting = false
    }

    /// What the card shows. A notice covers the question, which is back after it.
    public var prompt: Prompt? { shownNotice.map(Prompt.notice) ?? question }

    private let asksAboutMeetings: Bool
    /// Any prompt but a notice.
    private var question: Prompt?
    /// Only while recording.
    private var shownNotice: Notice?
    private var uses: [String: Use] = [:]
    private var isRecording = false
    /// A meeting was going on during this recording, and its end hasn't been answered.
    private var recordsMeeting = false
    /// When the recording will be a long one; nil once that has passed.
    private var turnsLong: Double?
    /// A quiet room is why it asks whether the recording was forgotten, so sound answers that.
    private var askedByQuiet = false
    private var expires: Double?
    private var isHeld = false

    /// Without asking about meetings, only notices are shown.
    public init(asksAboutMeetings: Bool = true) {
        self.asksAboutMeetings = asksAboutMeetings
    }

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
        turnsLong = active ? now + Self.longRecording : nil
        shownNotice = nil
        // Recording answers the question at the start, and stopping the one at the end.
        close()
    }

    /// The room of the recording went quiet, or is loud again.
    public mutating func quiet(_ isQuiet: Bool, at now: Double) {
        advance(to: now)
        if isQuiet {
            forgotten(byQuiet: true)
        } else if askedByQuiet, question == .forgotten {
            close()
        }
    }

    /// Stays until it is closed, cleared or the recording ends. The newest one is shown.
    public mutating func notice(_ notice: Notice, at now: Double) {
        advance(to: now)
        if isRecording {
            shownNotice = notice
        }
    }

    /// What these say is no longer so.
    public mutating func clearNotice(_ notices: Set<Notice>, at now: Double) {
        advance(to: now)
        if let shownNotice, notices.contains(shownNotice) {
            self.shownNotice = nil
        }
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
        checkLength(at: now)
    }

    /// When to call `advance` next, if nothing happens before; nil when nothing is due.
    public var nextChange: Double? {
        var times = uses.values.compactMap { use in
            use.offSince.map { $0 + Self.gap } ?? (use.isMeeting ? nil : use.since + Self.settles)
        }
        if prompt != nil, !isHeld, let expires {
            times.append(expires)
        }
        // A question that is already there is enough.
        if question == nil, let turnsLong {
            times.append(turnsLong)
        }
        return times.min()
    }

    /// The card's × was clicked: the notice was read, not this meeting, or keep recording. Asks again only
    /// for another meeting, the next quiet or a long recording.
    public mutating func dismiss() {
        guard shownNotice == nil else {
            shownNotice = nil
            return
        }
        if question == .ended {
            recordsMeeting = false
        }
        close()
    }

    /// The pointer is on the card, or its list of meetings is open: it doesn't leave meanwhile.
    public mutating func hold(_ held: Bool, at now: Double) {
        // `nextChange` leaves this out while a question waits, and `dismiss` has no time to see it by: it
        // would ask again right after the ×.
        checkLength(at: now)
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
            // The meeting goes on, or the next one began: not over or forgotten after all.
            close()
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

    /// Once per recording. One that gets long during a meeting, or while a question waits, isn't asked about.
    private mutating func checkLength(at now: Double) {
        if let turnsLong, now >= turnsLong {
            self.turnsLong = nil
            forgotten(byQuiet: false)
        }
    }

    private mutating func forgotten(byQuiet: Bool) {
        guard isRecording, !hasMeeting, question == nil else {
            return
        }
        show(.forgotten, until: nil)
        askedByQuiet = byQuiet
    }

    private mutating func show(_ question: Prompt, until: Double?) {
        guard asksAboutMeetings else {
            return
        }
        self.question = question
        expires = until
        isHeld = false
    }

    private mutating func close() {
        question = nil
        expires = nil
        isHeld = false
    }
}
