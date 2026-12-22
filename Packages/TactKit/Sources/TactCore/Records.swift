import Foundation
import GRDB
import TactEngineKit

public enum MeetingMode: String, Codable, Sendable, CaseIterable, DatabaseValueConvertible {
    case inPerson
    case online
    case hybrid

    public func title(_ language: AppLanguage) -> String {
        switch self {
        case .inPerson: language.pick("In person", "대면")
        case .online: language.pick("Online", "온라인")
        case .hybrid: language.pick("Hybrid", "하이브리드")
        }
    }

    /// Online and Hybrid also record what the Mac plays.
    public var capturesSystemAudio: Bool { self != .inPerson }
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
    public var language: String
    public var folderID: UUID?
    public var attendeeIDs: [UUID]
    public var position: Int
    /// Its transcripts' file name, as `FileNameTemplate.stored`; nil for the standard one.
    public var fileName: String?
    /// How its recordings get their summaries; nil until that was changed: only when asked, with the
    /// plugin and the folder from Settings.
    public var summaryRule: SummaryRule?

    public init(
        id: UUID = UUID(),
        name: String,
        colorIndex: Int,
        mode: MeetingMode,
        language: String,
        folderID: UUID?,
        attendeeIDs: [UUID] = [],
        position: Int
    ) {
        self.id = id
        self.name = name
        self.colorIndex = colorIndex
        self.mode = mode
        self.language = language
        self.folderID = folderID
        self.attendeeIDs = attendeeIDs
        self.position = position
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
    public var mode: MeetingMode
    public var language: String
    public var folderID: UUID?
    public var attendeeIDs: [UUID]
    /// Directory under Application Support holding mic.aac and, for Online/Hybrid, system.aac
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
        self.language = language
        self.folderID = folderID
        self.attendeeIDs = attendeeIDs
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

    /// Every column of its row: all but `result` and `summary`, which `RecordingBody` saves. A new
    /// property goes here too.
    public func encode(to encoder: any Encoder) throws {
        var row = encoder.container(keyedBy: CodingKeys.self)
        try row.encode(id, forKey: .id)
        try row.encode(title, forKey: .title)
        try row.encodeIfPresent(meetingID, forKey: .meetingID)
        try row.encode(startedAt, forKey: .startedAt)
        try row.encodeIfPresent(endedAt, forKey: .endedAt)
        try row.encode(duration, forKey: .duration)
        try row.encode(mode, forKey: .mode)
        try row.encode(language, forKey: .language)
        try row.encodeIfPresent(folderID, forKey: .folderID)
        try row.encode(attendeeIDs, forKey: .attendeeIDs)
        try row.encode(audioDirectory, forKey: .audioDirectory)
        try row.encode(micFileName, forKey: .micFileName)
        try row.encode(hasSystemTrack, forKey: .hasSystemTrack)
        try row.encode(audioDeleted, forKey: .audioDeleted)
        try row.encode(status, forKey: .status)
        try row.encodeIfPresent(waitReason, forKey: .waitReason)
        try row.encode(attempts, forKey: .attempts)
        try row.encodeIfPresent(lastError, forKey: .lastError)
        try row.encodeIfPresent(nextAttemptAt, forKey: .nextAttemptAt)
        try row.encodeIfPresent(modelUsed, forKey: .modelUsed)
        try row.encodeIfPresent(exportPath, forKey: .exportPath)
        try row.encodeIfPresent(exportHash, forKey: .exportHash)
        try row.encodeIfPresent(exportBookmark, forKey: .exportBookmark)
        try row.encodeIfPresent(summaryPath, forKey: .summaryPath)
        try row.encodeIfPresent(summaryHash, forKey: .summaryHash)
        try row.encodeIfPresent(summaryBookmark, forKey: .summaryBookmark)
        try row.encodeIfPresent(summaryWaiting, forKey: .summaryWaiting)
        try row.encode(speakerPersonIDs, forKey: .speakerPersonIDs)
        try row.encode(speakerCount, forKey: .speakerCount)
        try row.encode(hasTranscript, forKey: .hasTranscript)
        try row.encode(hasSummary, forKey: .hasSummary)
        try row.encodeIfPresent(pauses, forKey: .pauses)
    }

    /// The people named among its speakers, from the transcript when it is here.
    public var namedSpeakers: [UUID] {
        result.map { $0.speakers.compactMap(\.personID) } ?? speakerPersonIDs
    }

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

    /// True once it has a transcript, here or not.
    public var transcribed: Bool { result != nil || hasTranscript }

    /// How many voices it has, from the transcript when it is here.
    public var voiceCount: Int { result?.speakers.count ?? speakerCount }

    /// A row of `Library.recordings`: read without its transcript and summary, which
    /// are in a table of their own (`RecordingBody`) and `Library.recording(_:)` reads when they are needed.
    public var isListed: Bool { result == nil && hasTranscript || summary == nil && hasSummary }

    /// Brings the fields the list reads in line with `result` and `summary`.
    mutating func refreshListFields() {
        if let result {
            speakerPersonIDs = result.speakers.compactMap(\.personID)
            speakerCount = result.speakers.count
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
