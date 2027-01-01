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

    /// What `others` comes to beside `listed` people. Nobody else means nothing when nobody is listed, and
    /// a number gives way to the people who are added.
    public static func others(_ others: Int?, with listed: Int) -> Int? {
        guard let others else {
            return nil
        }
        if others <= 0 {
            return listed > 0 ? 0 : nil
        }
        let room = min(others, maximum - 1, maximum - listed)
        return room > 0 ? room : nil
    }

    /// What can be picked beside `listed` people, in order: nobody else, automatic (nil), then 1 and up.
    public static func othersChoices(with listed: Int) -> [Int?] {
        let numbers = (1..<maximum).filter { $0 + listed <= maximum }.map(Optional.some)
        return (listed > 0 ? [0] : []) + [nil] + numbers
    }
}

/// Groups and attendee lists keep ids only, so these skip people who were deleted since.
extension Library {
    var me: Person.ID? { people.first(where: \.isMe)?.id }

    /// Everyone once, in the order of `ids`: a group that an older version kept can hold someone twice, and
    /// so can a meeting it was added to.
    private func everyone(in ids: [Person.ID]) -> [Person] {
        var seen: Set<Person.ID> = []
        return ids.filter { seen.insert($0).inserted }.compactMap(person)
    }

    public func members(of group: PersonGroup) -> [Person] {
        everyone(in: group.memberIDs)
    }

    /// The groups a person is in, the oldest first.
    public func groups(of person: Person.ID) -> [PersonGroup] {
        groups.filter { $0.memberIDs.contains(person) }
    }

    /// The people a saved meeting lists. The user is in every meeting, so they aren't on the list.
    public func attendees(of meeting: Meeting) -> [Person] {
        everyone(in: meeting.attendeeIDs).filter { !$0.isMe }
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

    /// Adding or renaming someone to a name another person already has.
    public struct NameTaken: Error {}

    /// Adds someone new, in the next avatar color. Two people never share a name, so a taken one is refused.
    @discardableResult
    public func addPerson(named name: String) throws -> Person {
        guard person(named: name) == nil else {
            throw NameTaken()
        }
        let person = Person(name: name, colorIndex: people.filter { !$0.isMe }.count % Person.colorCount)
        try save(person)
        return person
    }

    /// Renames someone. A name another person has is refused.
    public func rename(_ person: Person, to name: String) throws {
        if let other = self.person(named: name), other.id != person.id {
            throw NameTaken()
        }
        var person = person
        person.name = name
        try update(person)
    }

    /// Whoever has this name, whatever its case and the spaces around it.
    public func person(named name: String) -> Person? {
        let key = name.trimmingCharacters(in: .whitespaces).lowercased()
        return people.first { $0.name.trimmingCharacters(in: .whitespaces).lowercased() == key }
    }

    /// The saved meeting with this name, ignoring case and spaces at the ends. Two meetings never share
    /// a name: their transcripts would get the same file name, and the popover could not tell them apart.
    public func meeting(named name: String) -> Meeting? {
        let key = name.trimmingCharacters(in: .whitespaces).lowercased()
        return meetings.first { $0.name.trimmingCharacters(in: .whitespaces).lowercased() == key }
    }

    /// Whose voices to look for: the people listed and the user. Nobody listed means everyone.
    func expectedPeople(in recording: Recording) -> [UUID] {
        expectedPeople(among: recording.attendeeIDs)
    }

    func expectedPeople(among attendeeIDs: [Person.ID]) -> [UUID] {
        let listed = everyone(in: attendeeIDs).map(\.id)
        guard !listed.isEmpty, let me, !listed.contains(me) else {
            return listed
        }
        return listed + [me]
    }

    /// Whoever was in a meeting most recently first, then by name. The user is last.
    public var peopleByRecentMeeting: [Person] {
        var last: [UUID: Date] = [:]
        for recording in recordings {
            for id in recording.attendeeIDs + recording.namedSpeakers {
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
