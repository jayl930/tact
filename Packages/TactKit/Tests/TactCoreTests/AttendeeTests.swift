import Foundation
import GRDB
import TactEngineKit
import Testing
@testable import TactCore

@MainActor
@Suite struct AttendeeTests {
    private let library: Library
    private let people: [Person]
    private let me: Person

    init() throws {
        library = Library(db: try AppDatabase.inMemory())
        try library.seedIfEmpty()
        people = (0..<16).map { Person(name: String(format: "P%02d", $0), colorIndex: $0) }
        for person in people {
            try library.save(person)
        }
        me = try #require(library.people.first { $0.isMe })
    }

    private func recording(_ attendees: [UUID], at seconds: Double = 0) -> Recording {
        Recording(title: "T", meetingID: nil, startedAt: Date(timeIntervalSince1970: seconds), mode: .inPerson, language: "en",
                  folderID: nil, attendeeIDs: attendees, audioDirectory: "/tmp/x", hasSystemTrack: false)
    }

    @Test func fitsFifteenPeople() {
        let ids = people.map(\.id)
        #expect(AttendeeLimit.fits([ids[14]], with: Array(ids[0..<14])))
        #expect(!AttendeeLimit.fits([ids[15]], with: Array(ids[0..<15])))
        // A group that overlaps the list only counts its new people.
        #expect(AttendeeLimit.fits(ids[5..<15], with: Array(ids[0..<10])))
        #expect(!AttendeeLimit.fits(ids[5..<16], with: Array(ids[0..<10])))
    }

    @Test func theUserIsAlwaysExpected() {
        #expect(library.expectedPeople(in: recording([people[0].id])) == [people[0].id, me.id])
        #expect(library.expectedPeople(in: recording([me.id, people[0].id])) == [me.id, people[0].id])
        // Nobody listed, or only people deleted since: match against everyone.
        #expect(library.expectedPeople(in: recording([])).isEmpty)
        #expect(library.expectedPeople(in: recording([UUID()])).isEmpty)
    }

    @Test func namesTheLargestWholeGroup() throws {
        try library.save(PersonGroup(name: "Small", memberIDs: [people[0].id]))
        try library.save(PersonGroup(name: "Team", memberIDs: people[0..<4].map(\.id) + [me.id, UUID()]))
        try library.save(PersonGroup(name: "Elsewhere", memberIDs: people[3..<9].map(\.id)))
        let meeting = Meeting(name: "M", colorIndex: 0, mode: .inPerson, language: "en", folderID: nil,
                              attendeeIDs: [me.id] + people[0..<7].map(\.id), position: 0)
        let listed = library.attendees(of: meeting)
        #expect(listed.count == 7)
        let found = try #require(library.group(in: listed))
        #expect(found.group.name == "Team")
        #expect(found.others == 3)
        #expect(library.group(in: [people[10]]) == nil)
        #expect(library.members(of: found.group).count == 5)
    }

    @Test func recentPeopleComeFirstAndTheUserLast() throws {
        try library.save(recording([people[5].id, me.id], at: 100))
        try library.save(recording([people[9].id], at: 200))
        let order = library.peopleByRecentMeeting
        #expect(order.map(\.name).prefix(3) == ["P09", "P05", "P00"])
        #expect(order.last?.isMe == true)
    }

    /// Whatever changes who was there and when, the order is right at once.
    @Test func theOrderFollowsEveryChange() throws {
        func first() -> [String] { library.peopleByRecentMeeting.prefix(3).map(\.name) }
        let (earlier, later) = (recording([people[5].id], at: 100), recording([people[9].id], at: 200))
        try library.save(later)
        try library.save(earlier)
        #expect(first() == ["P09", "P05", "P00"])
        try library.update(later.id) { $0.attendeeIDs = [people[3].id] }
        #expect(first() == ["P03", "P05", "P00"])
        // Nobody expected them, and the transcript names them.
        try library.update(earlier.id) {
            $0.result = MeetingResult(
                segments: [],
                speakers: [Speaker(index: 0, personID: people[7].id, unknownNumber: nil, embedding: [], talkTime: 1)],
                modelID: "m", embeddingModelID: "e"
            )
        }
        #expect(first() == ["P03", "P05", "P07"])
        let deleted = try library.delete(later)
        #expect(first() == ["P05", "P07", "P00"])
        try library.restore(deleted)
        #expect(first() == ["P03", "P05", "P07"])
        try library.rename(people[3], to: "Zoe")
        #expect(first() == ["Zoe", "P05", "P07"])
        try library.delete(people[5])
        #expect(first() == ["Zoe", "P07", "P00"])
    }

    @Test func groupsKeepTheOrderTheyWereMadeIn() throws {
        for name in ["Zebra", "Apple", "Mango"] {
            try library.save(PersonGroup(name: name, memberIDs: [people[0].id]))
        }
        var first = library.groups[0]
        first.name = "Zoo"
        try library.update(first)
        #expect(library.groups.map(\.name) == ["Zoo", "Apple", "Mango"])
        #expect(library.groups(of: people[0].id).first?.name == "Zoo")
    }

    @Test func findsTheMeetingsThatUseAGroup() throws {
        let group = PersonGroup(name: "Team", memberIDs: [me.id, people[0].id, people[1].id])
        for (name, ids) in [("Whole", [0, 1, 2]), ("Part", [0]), ("None", [5])] {
            try library.save(Meeting(name: name, colorIndex: 0, mode: .inPerson, language: "en", folderID: nil,
                                     attendeeIDs: ids.map { people[$0].id }, position: 0))
        }
        #expect(library.meetings(with: group).map(\.name) == ["Whole"])
        #expect(library.meetings(with: PersonGroup(name: "Empty", memberIDs: [])).isEmpty)
    }

    @Test func newPeopleGetTheNextColor() throws {
        let others = library.people.filter { !$0.isMe }.count
        let added = try library.addPerson(named: "New")
        #expect(added.colorIndex == others % Person.colorCount)
        #expect(library.people.contains { $0.id == added.id })
        #expect(library.people.last?.isMe == true)
    }

    @Test func twoPeopleNeverShareAName() throws {
        let kim = try library.addPerson(named: "Kim")
        let lee = try library.addPerson(named: "Lee")
        #expect(throws: Library.NameTaken.self) { try library.addPerson(named: " kim") }
        #expect(throws: Library.NameTaken.self) { try library.rename(lee, to: "KIM") }
        #expect(library.people.filter { $0.name.lowercased() == "kim" }.count == 1)
        #expect(library.person(lee.id)?.name == "Lee")
        try library.rename(kim, to: "kim")
        #expect(library.person(kim.id)?.name == "kim")
    }

    /// Voices learned before clips stopped keeping audio stay learned.
    @Test func migrationKeepsVoicePrintsWithoutAudio() throws {
        let db = try DatabaseQueue()
        try AppDatabase.migrator.migrate(db, upTo: "v3-favorites")
        let person = Person(name: "Ana", colorIndex: 0)
        try db.write { db in
            try person.insert(db)
            try db.execute(
                sql: """
                    INSERT INTO voiceClip
                        (id, personID, source, audioPath, duration, embedding, embeddingModelID, createdAt, parts)
                    VALUES (?, ?, 'Standup', '/clips/a.m4a', 14, '[1,0]', 'm', ?, 3)
                    """,
                arguments: [UUID(), person.id, Date(timeIntervalSince1970: 0)]
            )
        }
        try AppDatabase.migrator.migrate(db)
        let library = Library(db: db)
        let clip = try #require(library.clips(of: person.id).first)
        #expect(clip.source == "Standup")
        #expect(clip.embedding == [1, 0])
        #expect(clip.parts == 3)
        #expect(library.voiceprints.count == 1)
        let columns = try db.read { try $0.columns(in: "voiceClip").map(\.name) }
        #expect(!columns.contains("audioPath"))
    }
}
