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
}

extension ProcessingQueue {
    /// How long a recording that would be transcribed at once waits for the user to say what it was.
    public static let answerTime: TimeInterval = 120

    /// A queued recording waits a while, so the user can say which meeting it was. Without an answer it is
    /// transcribed as it is, also after Tact was quit. One that waits anyway needs no holding.
    public func hold(_ id: Recording.ID) {
        guard library.recordings.first(where: { $0.id == id })?.status == .queued else {
            return
        }
        do {
            try library.update(id) { $0.nextAttemptAt = now().addingTimeInterval(Self.answerTime) }
            held = id
        } catch {
            // Not held, it is transcribed at once.
        }
    }

    /// The user is still at it: at least another minute.
    public func keepHolding(_ id: Recording.ID) {
        guard held == id, let until = library.recordings.first(where: { $0.id == id })?.nextAttemptAt else {
            return
        }
        let later = now().addingTimeInterval(Self.answerTime / 2)
        if later > until {
            try? library.update(id) { $0.nextAttemptAt = later }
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

    /// Files the recording under what the user said it was, and transcribes it at once.
    public func answer(_ id: Recording.ID, with answer: MeetingAnswer, languageName: String) throws {
        guard let recording = library.recordings.first(where: { $0.id == id }), canAnswer(recording) else {
            return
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
