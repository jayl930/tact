import Foundation
import TactEngineKit

/// What the user said about a finished recording before it was transcribed: which meeting it was, who
/// was there, and how to transcribe and save it.
public struct MeetingAnswer: Equatable, Sendable {
    /// Nil for a new meeting.
    public var meetingID: Meeting.ID?
    public var title: String
    public var mode: MeetingMode
    public var language: String
    public var folderID: Folder.ID?
    public var attendeeIDs: [Person.ID]
    public var others: Int?

    public init(meetingID: Meeting.ID?, title: String, mode: MeetingMode, language: String, folderID: Folder.ID?, attendeeIDs: [Person.ID],
                others: Int? = nil) {
        self.meetingID = meetingID
        self.title = title
        self.mode = mode
        self.language = language
        self.folderID = folderID
        self.attendeeIDs = attendeeIDs
        self.others = others
    }

    /// What a recording is now.
    public init(_ recording: Recording) {
        self.init(meetingID: recording.meetingID, title: recording.title, mode: recording.mode, language: recording.language,
                  folderID: recording.folderID, attendeeIDs: recording.attendeeIDs, others: recording.others)
    }
}

/// A recording that is asked about: as it was then, and what was put in it from the question since, without an answer.
public struct AskedRecording: Equatable, Sendable {
    fileprivate let before: Recording
    /// What it was last given; see `ProcessingQueue.keepPicks`.
    fileprivate var given: MeetingAnswer

    public init(_ recording: Recording) {
        before = recording
        given = MeetingAnswer(recording)
    }

    /// The recording was changed elsewhere since, in the window: the question doesn't know.
    public func isBehind(_ recording: Recording) -> Bool {
        MeetingAnswer(recording) != given
    }
}

extension Recording {
    /// The user has said what it is, so there is nothing to ask: it is a saved meeting, or a new one with a
    /// name they gave it and somebody there besides them, listed or not. `isMe` tells the user among the people.
    public func isIdentified(isMe: (Person.ID) -> Bool) -> Bool {
        let someoneCame = (others ?? 0) > 0 || attendeeIDs.contains { !isMe($0) }
        return meetingID != nil || !AppLanguage.isUntitledMeeting(title) && someoneCame
    }

    /// Becomes another meeting while it is recorded, or gets other people or other settings. Automatic can
    /// be picked too, and leaves nothing of another pick behind: it settles at Stop. The tracks stay as they are
    /// being recorded. `lastTitle` is the title Tact last gave it; another one is the user's, given in the window
    /// meanwhile, and stays.
    public mutating func refile(as answer: MeetingAnswer, lastTitle: String) {
        if title == lastTitle {
            title = answer.title
        }
        meetingID = answer.meetingID
        attendeeIDs = answer.attendeeIDs
        others = answer.others
        folderID = answer.folderID
        language = answer.language
        if answer.mode != mode {
            mode = answer.mode
            modePicked = answer.mode != .auto
        }
    }

    /// Takes what the question's "New meeting" card says, as `refile` does while it is recorded. Automatic has
    /// settled by now on what it heard: picked again after another mode, it is that again.
    fileprivate mutating func take(_ picks: MeetingAnswer, of asked: AskedRecording) {
        var picks = picks
        if picks.mode == .auto {
            picks.mode = asked.before.mode
        }
        refile(as: picks, lastTitle: asked.given.title)
        if mode == asked.before.mode {
            modePicked = asked.before.modePicked
        }
    }

    /// Without what `take` gave it that an answer wouldn't replace: it is another meeting than the one typed in.
    /// A name given in the window since stays.
    fileprivate mutating func dropPicks(of asked: AskedRecording) {
        if title == asked.given.title {
            title = asked.before.title
        }
        mode = asked.before.mode
        modePicked = asked.before.modePicked
    }
}

extension ProcessingQueue {
    /// Asks the user which meeting a finished recording was, until they answer or haven't done anything at the
    /// question for `answerTime`. One that would be transcribed at once waits for that, also when Tact is quit
    /// meanwhile; the others wait for a time of their own anyway.
    public func hold(_ id: Recording.ID) {
        guard let status = library.recordings.first(where: { $0.id == id })?.status, [.queued, .waiting].contains(status) else {
            return
        }
        do {
            try waitForAnswer(about: id)
            held = id
        } catch {
            // Not held, it is transcribed at once.
        }
    }

    /// The user did something at the question. Every letter and click counts, so one right after another changes
    /// nothing.
    public func keepHolding(_ id: Recording.ID) {
        if held == id, now().timeIntervalSince(lastAnswering) >= 5 {
            try? waitForAnswer(about: id)
        }
    }

    private func waitForAnswer(about id: Recording.ID) throws {
        if library.recordings.first(where: { $0.id == id })?.status == .queued {
            // A little longer than the question is there: it is let go first, with what was typed last.
            try library.update(id) { $0.nextAttemptAt = now().addingTimeInterval(answerTime + 10) }
        }
        lastAnswering = now()
        holdTimer?.cancel()
        holdTimer = Task { [weak self, answerTime] in
            try? await Task.sleep(for: .seconds(answerTime))
            guard !Task.isCancelled, let self, held == id else {
                return
            }
            onNoAnswer?()
            letGo(id)
        }
    }

    /// No answer will come: it is transcribed as it is, at the time set for it.
    public func letGo(_ id: Recording.ID) {
        guard held == id else {
            return
        }
        held = nil
        try? library.update(id) {
            if $0.status == .queued {
                $0.nextAttemptAt = nil
            }
        }
        kick()
    }

    /// Whether the user can still say what a recording was: it has audio and isn't transcribed yet.
    public func canAnswer(_ recording: Recording) -> Bool {
        !recording.transcribed && !recording.audioDeleted && (recording.status == .waiting || held == recording.id && recording.status == .queued)
    }

    /// What is typed and picked on the question's "New meeting" card is in the recording at once, so leaving the
    /// question without an answer loses nothing. Returns what to go on from. A recording of a saved meeting stays
    /// as it is: that it is another one takes an answer.
    public func keepPicks(_ picks: MeetingAnswer, of asked: AskedRecording) throws -> AskedRecording {
        guard picks.meetingID == nil, let recording = library.recordings.first(where: { $0.id == asked.before.id }),
              recording.meetingID == nil, canAnswer(recording) else {
            return asked
        }
        var changed = recording
        changed.take(picks, of: asked)
        guard changed != recording else {
            return asked
        }
        try library.update(recording.id) { $0.take(picks, of: asked) }
        var kept = asked
        kept.given = MeetingAnswer(changed)
        kept.given.title = picks.title
        return kept
    }

    /// Files the recording under what the user said it was, and transcribes it at once. `asked` is what the
    /// question has put in it until then.
    public func answer(_ id: Recording.ID, with answer: MeetingAnswer, after asked: AskedRecording? = nil, languageName: String) throws {
        guard let recording = library.recordings.first(where: { $0.id == id }), canAnswer(recording) else {
            return
        }
        if let asked {
            let isStillNew = answer.meetingID == nil && recording.meetingID == nil
            try library.update(id) {
                if isStillNew {
                    $0.take(answer, of: asked)
                } else {
                    $0.dropPicks(of: asked)
                }
            }
        }
        try changeMeeting(id, to: answer.meetingID, languageName: languageName)
        try library.update(id) {
            // A name it was given meanwhile isn't lost to the usual one.
            if answer.meetingID == nil, !AppLanguage.isUntitledMeeting(answer.title) || AppLanguage.isUntitledMeeting($0.title) {
                $0.title = answer.title
            }
            $0.attendeeIDs = answer.attendeeIDs
            $0.others = answer.others
            $0.folderID = answer.folderID
            $0.language = answer.language
            $0.detectsLanguage = false
            // Automatic has settled by now on what it heard.
            if answer.mode != .auto, answer.mode != $0.mode {
                $0.mode = answer.mode
                $0.modePicked = true
            }
        }
        held = nil
        transcribeNow(id)
    }
}
