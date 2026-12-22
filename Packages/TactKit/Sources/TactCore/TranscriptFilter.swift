import Foundation
import GRDB

/// Whole days, from the first to the last.
public struct DayRange: Hashable, Sendable {
    /// The start of each day.
    public let first: Date
    public let last: Date
    /// The start of the day after the last, worked out once: a filter asks about every transcript.
    private let end: Date

    /// Days in either order; times in them are dropped.
    public init(_ one: Date, _ other: Date, calendar: Calendar = .current) {
        let (one, other) = (calendar.startOfDay(for: one), calendar.startOfDay(for: other))
        first = min(one, other)
        last = max(one, other)
        end = calendar.date(byAdding: .day, value: 1, to: last).map(calendar.startOfDay) ?? last
    }

    /// The whole month `date` is in.
    public static func month(of date: Date, calendar: Calendar = .current) -> DayRange {
        let start = calendar.dateInterval(of: .month, for: date)?.start ?? date
        let end = calendar.date(byAdding: DateComponents(month: 1, day: -1), to: start) ?? start
        return DayRange(start, end, calendar: calendar)
    }

    public func contains(_ date: Date) -> Bool {
        date >= first && date < end
    }

    /// True when it is the whole of one month.
    public func isMonth(calendar: Calendar = .current) -> Bool {
        self == Self.month(of: first, calendar: calendar)
    }
}

/// Narrows the transcript list. Everything picked has to match.
public struct TranscriptFilter: Hashable, Sendable {
    /// All of them were there.
    public var personIDs: [UUID]
    /// Its transcript or its summary is saved there.
    public var folderID: UUID?
    public var meetingID: UUID?
    /// When it started. Not kept in favorites: a favorite is who and where, not when.
    public var days: DayRange?

    public init(personIDs: [UUID] = [], folderID: UUID? = nil, meetingID: UUID? = nil, days: DayRange? = nil) {
        self.personIDs = personIDs
        self.folderID = folderID
        self.meetingID = meetingID
        self.days = days
    }

    public var isEmpty: Bool { personIDs.isEmpty && folderID == nil && meetingID == nil && days == nil }

    /// Without the days: what a favorite keeps.
    public var withoutDays: TranscriptFilter {
        var copy = self
        copy.days = nil
        return copy
    }

    /// A person was there if they were expected, or if a speaker is named as them.
    public func matches(_ recording: Recording) -> Bool {
        if let days, !days.contains(recording.startedAt) {
            return false
        }
        if let folderID, !recording.folderIDs.contains(folderID) {
            return false
        }
        if let meetingID, recording.meetingID != meetingID {
            return false
        }
        return personIDs.allSatisfy { person in
            recording.attendeeIDs.contains(person) || recording.namedSpeakers.contains(person)
        }
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        Set(lhs.personIDs) == Set(rhs.personIDs) && lhs.folderID == rhs.folderID && lhs.meetingID == rhs.meetingID
            && lhs.days == rhs.days
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(Set(personIDs))
        hasher.combine(folderID)
        hasher.combine(meetingID)
        hasher.combine(days)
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
