import Foundation

/// How many people one meeting can expect. Every name on the list is one more voice to mistake for
/// another, so the app says so past `comfortable` and stops at `maximum`.
public enum AttendeeLimit {
    public static let comfortable = 10
    public static let maximum = 15

    /// Whether these people still fit in a meeting that already expects `chosen`.
    public static func fits(_ ids: some Sequence<UUID>, with chosen: [UUID]) -> Bool {
        Set(chosen).union(ids).count <= maximum
    }
}

/// Groups and attendee lists keep ids only, so these skip people who were deleted since.
extension Library {
    private var me: Person.ID? { people.first(where: \.isMe)?.id }

    public func members(of group: PersonGroup) -> [Person] {
        group.memberIDs.compactMap(person)
    }

    /// The groups a person is in, the oldest first.
    public func groups(of person: Person.ID) -> [PersonGroup] {
        groups.filter { $0.memberIDs.contains(person) }
    }

    /// The people a saved meeting lists. The user is in every meeting, so they aren't on the list.
    public func attendees(of meeting: Meeting) -> [Person] {
        meeting.attendeeIDs.compactMap(person).filter { !$0.isMe }
    }

    /// The largest group that is in these attendees as a whole, and how many others there are.
    public func group(in attendees: [Person]) -> (group: PersonGroup, others: Int)? {
        let listed = Set(attendees.map(\.id))
        let whole = groups.map { ($0, Set(members(of: $0).filter { !$0.isMe }.map(\.id))) }
            .filter { !$0.1.isEmpty && listed.isSuperset(of: $0.1) }
        return whole.max { $0.1.count < $1.1.count }.map { ($0.0, listed.count - $0.1.count) }
    }

    /// The saved meetings that list this whole group.
    public func meetings(with group: PersonGroup) -> [Meeting] {
        let members = Set(members(of: group).filter { !$0.isMe }.map(\.id))
        return members.isEmpty ? [] : meetings.filter { members.isSubset(of: $0.attendeeIDs) }
    }

    /// Adds someone new, in the next avatar color.
    @discardableResult
    public func addPerson(named name: String) throws -> Person {
        let person = Person(name: uniqueName(name), colorIndex: people.filter { !$0.isMe }.count % Person.colorCount)
        try save(person)
        return person
    }

    /// Renames someone. A name that is taken gets a number, so two people never look the same in a list.
    public func rename(_ person: Person, to name: String) throws {
        var person = person
        person.name = uniqueName(name, except: person.id)
        try update(person)
    }

    /// The name, or the name with the first free number after it: "Kim", "Kim 2", "Kim 3".
    func uniqueName(_ name: String, except id: UUID? = nil) -> String {
        let taken = Set(people.filter { $0.id != id }.map { $0.name.lowercased() })
        guard taken.contains(name.lowercased()) else {
            return name
        }
        var number = 2
        while taken.contains("\(name) \(number)".lowercased()) {
            number += 1
        }
        return "\(name) \(number)"
    }

    /// Whose voices to look for: the people listed and the user. Nobody listed means everyone.
    func expectedPeople(in recording: Recording) -> [UUID] {
        let listed = recording.attendeeIDs.filter { person($0) != nil }
        guard !listed.isEmpty, let me, !listed.contains(me) else {
            return listed
        }
        return listed + [me]
    }

    /// Whoever was in a meeting most recently first, then by name. The user is last.
    public var peopleByRecentMeeting: [Person] {
        var last: [UUID: Date] = [:]
        for recording in recordings {
            for id in recording.attendeeIDs + (recording.result?.speakers.compactMap(\.personID) ?? []) {
                last[id] = max(last[id] ?? .distantPast, recording.startedAt)
            }
        }
        return people.sorted { a, b in
            guard a.isMe == b.isMe else {
                return b.isMe
            }
            let (x, y) = (last[a.id] ?? .distantPast, last[b.id] ?? .distantPast)
            return x == y ? a.name < b.name : x > y
        }
    }
}
