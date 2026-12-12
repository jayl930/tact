import Foundation
import GRDB

/// Narrows the transcript list. Everything picked has to match.
public struct TranscriptFilter: Hashable, Sendable {
    /// All of them were there.
    public var personIDs: [UUID]
    public var folderID: UUID?
    public var meetingID: UUID?

    public init(personIDs: [UUID] = [], folderID: UUID? = nil, meetingID: UUID? = nil) {
        self.personIDs = personIDs
        self.folderID = folderID
        self.meetingID = meetingID
    }

    public var isEmpty: Bool { personIDs.isEmpty && folderID == nil && meetingID == nil }

    /// A person was there if they were expected, or if a speaker is named as them.
    public func matches(_ recording: Recording) -> Bool {
        if let folderID, recording.folderID != folderID {
            return false
        }
        if let meetingID, recording.meetingID != meetingID {
            return false
        }
        return personIDs.allSatisfy { person in
            recording.attendeeIDs.contains(person) || recording.result?.speakers.contains { $0.personID == person } == true
        }
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        Set(lhs.personIDs) == Set(rhs.personIDs) && lhs.folderID == rhs.folderID && lhs.meetingID == rhs.meetingID
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(Set(personIDs))
        hasher.combine(folderID)
        hasher.combine(meetingID)
    }
}

/// A saved filter in the sidebar, with a name and a color the user picked.
public struct Favorite: Codable, Sendable, Identifiable, Hashable, FetchableRecord, PersistableRecord {
    public var id: UUID
    public var name: String
    public var colorIndex: Int
    public var personIDs: [UUID]
    public var folderID: UUID?
    public var meetingID: UUID?
    public var position: Int

    public init(id: UUID = UUID(), name: String, colorIndex: Int, filter: TranscriptFilter, position: Int) {
        self.id = id
        self.name = name
        self.colorIndex = colorIndex
        self.personIDs = filter.personIDs
        self.folderID = filter.folderID
        self.meetingID = filter.meetingID
        self.position = position
    }

    public var filter: TranscriptFilter {
        TranscriptFilter(personIDs: personIDs, folderID: folderID, meetingID: meetingID)
    }
}
