import Foundation
import GRDB
import TactEngineKit

public enum MeetingMode: String, Codable, Sendable, CaseIterable, DatabaseValueConvertible {
    /// Records like Online, and becomes In person or Online once it is over, by what the Mac played. Only
    /// a meeting, or a recording that is still running, is in this mode; see `settled`.
    case auto
    case inPerson
    case online
    case hybrid

    public func title(_ language: AppLanguage) -> String {
        switch self {
        case .auto: language.pick("Automatic", "자동")
        case .inPerson: language.pick("In person", "대면")
        case .online: language.pick("Online", "온라인")
        case .hybrid: language.pick("Hybrid", "하이브리드")
        }
    }

    /// All but In person also record what the Mac plays.
    public var capturesSystemAudio: Bool { self != .inPerson }

    /// Without the Mac's sound these would miss the other side, so they don't start until macOS allows
    /// it. Automatic records the microphone alone then.
    public var needsSystemAudio: Bool { self == .online || self == .hybrid }

    /// The Mac played this much in an online meeting, chimes left out.
    public static let onlineSeconds = 3.0

    /// What a recording in this mode is, once it is over: the mode that was picked, or for Automatic the
    /// one the Mac's sound tells. `systemSeconds` is how long something went on sounding there; nil when that
    /// wasn't recorded, as in an uploaded file.
    public func settled(systemSeconds: Double?) -> MeetingMode {
        guard self == .auto else {
            return self
        }
        return (systemSeconds ?? 0) < Self.onlineSeconds ? .inPerson : .online
    }
}

public struct Folder: Codable, Sendable, Identifiable, Hashable, FetchableRecord, PersistableRecord {
    public var id: UUID
    public var name: String
    public var path: String
    public var position: Int

    public init(id: UUID = UUID(), name: String, path: String, position: Int) {
        self.id = id
        self.name = name
        self.path = path
        self.position = position
    }

    public var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
}

public struct Person: Codable, Sendable, Identifiable, Hashable, FetchableRecord, PersistableRecord {
    /// The name of the person seeded at first launch.
    public static func defaultMeName(_ language: AppLanguage) -> String {
        language.pick("Me", "나")
    }

    public var id: UUID
    public var name: String
    public var colorIndex: Int
    public var isMe: Bool

    public init(id: UUID = UUID(), name: String, colorIndex: Int, isMe: Bool = false) {
        self.id = id
        self.name = name
        self.colorIndex = colorIndex
        self.isMe = isMe
    }

    /// Still called what the first launch named them, which says nothing about who they are.
    public var isUnnamedMe: Bool {
        isMe && AppLanguage.allCases.contains { Self.defaultMeName($0) == name }
    }

    /// How many avatar colors there are, besides the grey one for "Me".
    public static let colorCount = 7

    /// One character for avatars: first letter of the name.
    public var initial: String { name.first.map { String($0) } ?? "?" }
}

public struct PersonGroup: Codable, Sendable, Identifiable, Hashable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "personGroup"
    public var id: UUID
    public var name: String
    public var memberIDs: [UUID]

    public init(id: UUID = UUID(), name: String, memberIDs: [UUID] = []) {
        self.id = id
        self.name = name
        self.memberIDs = memberIDs
    }
}

/// A saved recurring meeting: shows up in the popover with its defaults.
public struct Meeting: Codable, Sendable, Identifiable, Hashable, FetchableRecord, PersistableRecord {
    public var id: UUID
    public var name: String
    public var colorIndex: Int
    public var mode: MeetingMode
    /// A code of `SpokenLanguage`, or `SpokenLanguage.auto`.
    public var language: String
    /// The folder its transcripts are saved in as files too; nil keeps them in Tact.
    public var folderID: UUID?
    public var attendeeIDs: [UUID]
    /// How many people come besides the ones listed, 0 for nobody. Nil: the voices tell. See `AttendeeLimit`.
    public var others: Int?
    public var position: Int
    /// Its transcripts' file name, as `FileNameTemplate.stored`; nil for the standard one.
    public var fileName: String?
    /// How its recordings get their summaries; nil until that was changed: only when asked, with the
    /// plugin from Settings, kept in Tact.
    public var summaryRule: SummaryRule?
    /// The switches at the top of the popover, as they were left on its card: live text at the screen's
    /// edge, and Presentation Mode.
    public var showsLive: Bool
    public var presentation: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        colorIndex: Int,
        mode: MeetingMode = .auto,
        language: String = SpokenLanguage.auto,
        folderID: UUID?,
        attendeeIDs: [UUID] = [],
        others: Int? = nil,
        position: Int,
        showsLive: Bool = false,
        presentation: Bool = false
    ) {
        self.id = id
        self.name = name
        self.colorIndex = colorIndex
        self.mode = mode
        self.language = language
        self.folderID = folderID
        self.attendeeIDs = attendeeIDs
        self.others = others
        self.position = position
        self.showsLive = showsLive
        self.presentation = presentation
    }
}

/// What Tact learned about one person's voice from one source: a voice print, never the audio.
public struct VoiceClip: Codable, Sendable, Identifiable, Hashable, FetchableRecord, PersistableRecord {
    public var id: UUID
    public var personID: UUID
    public var source: String
    public var duration: Double
    public var embedding: [Float]
    public var embeddingModelID: String
    public var createdAt: Date
    /// How many parts of the source it was learned from.
    public var parts: Int
    /// The transcript it was learned from; nil for an audio file.
    public var recordingID: UUID?

    public init(
        id: UUID = UUID(),
        personID: UUID,
        source: String,
        duration: Double,
        embedding: [Float],
        embeddingModelID: String,
        createdAt: Date = Date(),
        parts: Int = 1,
        recordingID: UUID? = nil
    ) {
        self.id = id
        self.personID = personID
        self.source = source
        self.duration = duration
        self.embedding = embedding
        self.embeddingModelID = embeddingModelID
        self.createdAt = createdAt
        self.parts = parts
        self.recordingID = recordingID
    }
}

/// One recorded or imported meeting, its processing state and (once done) its transcript.
public struct Recording: Codable, Sendable, Identifiable, Hashable, FetchableRecord, PersistableRecord {
    public enum Status: String, Codable, Sendable, DatabaseValueConvertible {
        case recording
        /// Waiting for the Mac to wake (On return) or for the user (Manual).
        case waiting
        case queued
        case processing
        case done
        case failed
    }

    public enum WaitReason: String, Codable, Sendable, DatabaseValueConvertible {
        case onReturn
        case manual
    }

    public var id: UUID
    public var title: String
    public var meetingID: UUID?
    public var startedAt: Date
    /// When Stop was pressed; nil while recording and for uploaded files, which end at `startedAt + duration`.
    public var endedAt: Date?
    /// The length that was recorded, without pauses: a meeting from 09:39 to 10:30 can be 45 min long.
    public var duration: Double
    /// Automatic only while it is being recorded. See `settleMode` and `settledMode`.
    public var mode: MeetingMode
    /// `SpokenLanguage.auto` until its first transcript tells which.
    public var language: String
    /// It was recorded with Automatic: transcribed again, it hears the language again. Set by its first
    /// transcript, which gives `language` the one it was in.
    public var detectsLanguage: Bool
    /// The mode was picked, not told by Automatic. Nil in recordings made before this was kept.
    public var modePicked: Bool?
    /// The folder its transcript is saved in as a file too; nil keeps it in Tact.
    public var folderID: UUID?
    public var attendeeIDs: [UUID]
    /// As `Meeting.others`.
    public var others: Int?
    /// Directory under Application Support holding mic.aac and, with `hasSystemTrack`, system.aac
    /// (.m4a in recordings made before the switch to crash-safe files).
    public var audioDirectory: String
    /// File name of the mic (or imported) track inside `audioDirectory`.
    public var micFileName: String
    public var hasSystemTrack: Bool
    public var audioDeleted: Bool
    public var status: Status
    public var waitReason: WaitReason?
    public var attempts: Int
    public var lastError: String?
    public var nextAttemptAt: Date?
    public var modelUsed: String?
    public var result: MeetingResult?
    /// Where the Markdown export was written, and a hash of what was written, to detect user edits.
    public var exportPath: String?
    public var exportHash: String?
    /// How macOS finds the file again after it was renamed or moved. No hash means it was edited, renamed
    /// or moved outside Tact, and Tact leaves it as it is.
    public var exportBookmark: Data?
    /// What a plugin wrote about it, and where that was written as a file of its own.
    public var summary: MeetingSummary?
    /// The folder its summary is saved in as a file too; nil keeps it in Tact. Its rule sets it when the
    /// first summary is made.
    public var summaryFolderID: UUID?
    public var summaryPath: String?
    public var summaryHash: String?
    public var summaryBookmark: Data?
    /// True while its rule will ask for the summary by itself: set when the transcript arrives, cleared
    /// when the summary is asked for, by the rule or by hand, or when the user says not to.
    public var summaryWaiting: Bool?
    /// What the list needs from `result` and `summary`, kept beside them so the list can be read without
    /// them: those two are most of a library's size. Library keeps these up to date on every save.
    public var speakerPersonIDs: [UUID]
    public var speakerCount: Int
    public var hasTranscript: Bool
    public var hasSummary: Bool
    /// Where the recording was paused and for how long; the audio leaves that time out. Nil for
    /// recordings made before this was kept, and for uploaded files.
    public var pauses: [RecordingPause]?

    public init(
        id: UUID = UUID(),
        title: String,
        meetingID: UUID?,
        startedAt: Date,
        mode: MeetingMode,
        language: String,
        folderID: UUID?,
        attendeeIDs: [UUID],
        others: Int? = nil,
        audioDirectory: String,
        micFileName: String = "mic.aac",
        hasSystemTrack: Bool
    ) {
        self.id = id
        self.title = title
        self.meetingID = meetingID
        self.startedAt = startedAt
        self.duration = 0
        self.mode = mode
        self.modePicked = mode != .auto
        self.language = language
        self.detectsLanguage = false
        self.folderID = folderID
        self.attendeeIDs = attendeeIDs
        self.others = others
        self.audioDirectory = audioDirectory
        self.micFileName = micFileName
        self.hasSystemTrack = hasSystemTrack
        self.audioDeleted = false
        self.status = .recording
        self.attempts = 0
        self.speakerPersonIDs = []
        self.speakerCount = 0
        self.hasTranscript = false
        self.hasSummary = false
    }

    /// The columns of its row: all but `result` and `summary`, which `RecordingBody` saves. A new
    /// property goes here too.
    private enum CodingKeys: String, CodingKey {
        case id, title, meetingID, startedAt, endedAt, duration, mode, language, detectsLanguage, folderID, attendeeIDs,
            audioDirectory, micFileName, hasSystemTrack, audioDeleted, status, waitReason, attempts, lastError,
            nextAttemptAt, modelUsed, exportPath, exportHash, exportBookmark, summaryFolderID,
            summaryPath, summaryHash, summaryBookmark, summaryWaiting, speakerPersonIDs, speakerCount, hasTranscript, hasSummary, pauses, modePicked,
            others
    }

    /// The people named among its speakers, from the transcript when it is here.
    public var namedSpeakers: [UUID] {
        (result?.speakers.compactMap(\.personID) ?? speakerPersonIDs).removingDuplicates()
    }

    /// What it is transcribed in: `SpokenLanguage.auto` every time if it was recorded with that.
    var languageToHear: String { detectsLanguage ? SpokenLanguage.auto : language }

    /// The time of day at a place in the audio, or nil when it can't be told: a recording from before
    /// pauses were kept that was paused, since where isn't known.
    public func timeOfDay(atAudio seconds: Double) -> Date? {
        if let pauses {
            let paused = pauses.filter { $0.at <= seconds }.reduce(0) { $0 + $1.length }
            return startedAt.addingTimeInterval(seconds + paused)
        }
        if let endedAt, endedAt.timeIntervalSince(startedAt) - duration > 5 {
            return nil
        }
        return startedAt.addingTimeInterval(seconds)
    }

    /// The folders its transcript and its summary are saved in.
    public var folderIDs: Set<Folder.ID> { Set([folderID, summaryFolderID].compactMap(\.self)) }

    /// True once it has a transcript, here or not.
    public var transcribed: Bool { result != nil || hasTranscript }

    /// How many speakers it has, from the transcript when it is here.
    /// The list of an older transcript has a person once for each of their voices.
    public var voiceCount: Int {
        result?.groups.count ?? speakerCount - (speakerPersonIDs.count - Set(speakerPersonIDs).count)
    }

    /// A row of `Library.recordings`: read without its transcript and summary, which
    /// are in a table of their own (`RecordingBody`) and `Library.recording(_:)` reads when they are needed.
    public var isListed: Bool { result == nil && hasTranscript || summary == nil && hasSummary }

    /// Brings the fields the list reads in line with `result` and `summary`.
    mutating func refreshListFields() {
        if let result {
            speakerPersonIDs = namedSpeakers
            speakerCount = result.groups.count
            hasTranscript = true
        }
        if summary != nil {
            hasSummary = true
        }
    }

    /// This one as the list holds it.
    var listed: Recording {
        var copy = self
        copy.result = nil
        copy.summary = nil
        return copy
    }

    /// The transcript's text, one line per part, as searching reads it.
    static func searchText(_ result: MeetingResult) -> String {
        result.segments.map(\.text).joined(separator: "\n").precomposedStringWithCanonicalMapping
    }

    /// When it ended, or will have: the end of what was recorded for a file.
    public var end: Date? {
        if let endedAt {
            return endedAt
        }
        return status == .recording ? nil : startedAt.addingTimeInterval(duration)
    }

    static let fileErrorPrefix = "Couldn't save the file: "
    static let againErrorPrefix = "Couldn't transcribe again: "

    /// It has a transcript, but the file of it is missing or out of date. `lastError` says why.
    public var fileNotSaved: Bool { status == .done && lastError?.hasPrefix(Self.fileErrorPrefix) == true }

    public var micURL: URL { URL(fileURLWithPath: audioDirectory).appendingPathComponent(micFileName) }
    /// The system track uses the mic track's file type.
    public var systemURL: URL {
        URL(fileURLWithPath: audioDirectory).appendingPathComponent("system." + (micFileName as NSString).pathExtension)
    }

    /// Gives an automatic recording that is over its real mode, by the seconds of sound that goes on in what
    /// the Mac played (`long`). The system track stays unless next to nothing at all was heard on it (`all`):
    /// someone who only answers "yes" there makes no long sound. Its file can go once this is saved. `all` is
    /// nil when it wasn't counted, or when the recording didn't start in Automatic: the track stays then.
    public mutating func settleMode(long: Double?, all: Double?) {
        guard mode == .auto else {
            return
        }
        mode = mode.settled(systemSeconds: long)
        if mode == .inPerson, let all, all < MeetingMode.onlineSeconds {
            hasSystemTrack = false
        }
    }

    /// The mode once there is a transcript. In person has a system track only when Automatic wasn't sure: if
    /// someone speaks on it, the meeting was online.
    public func settledMode(in result: MeetingResult) -> MeetingMode {
        guard mode == .inPerson, hasSystemTrack else {
            return mode
        }
        let someoneSpeaks = result.segments.contains { $0.track == .system && $0.text.contains(where: \.isLetter) }
        return someoneSpeaks ? .online : .inPerson
    }

    public var tracks: [Track] {
        var tracks = [Track(kind: .mic, path: micURL.path)]
        if hasSystemTrack {
            tracks.append(Track(kind: .system, path: systemURL.path))
        }
        return tracks
    }
}

/// A pause in a recording: where in the audio, in seconds, and how long it lasted.
public struct RecordingPause: Codable, Sendable, Hashable {
    public var at: Double
    public var length: Double

    public init(at: Double, length: Double) {
        self.at = at
        self.length = length
    }
}

private extension [UUID] {
    func removingDuplicates() -> [UUID] {
        var seen: Set<UUID> = []
        return filter { seen.insert($0).inserted }
    }
}
