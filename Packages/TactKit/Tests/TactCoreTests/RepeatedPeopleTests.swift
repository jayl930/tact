import Foundation
import Testing
@testable import TactCore

/// A group kept by an older version can hold someone twice, and a meeting it was added to as well.
@MainActor
@Suite struct RepeatedPeopleTests {
    private let library: Library
    private let ana: Person
    private let ben: Person
    private let me: Person

    init() throws {
        library = Library(db: try AppDatabase.inMemory())
        try library.seedIfEmpty()
        ana = try library.addPerson(named: "Ana")
        ben = try library.addPerson(named: "Ben")
        me = try #require(library.people.first(where: \.isMe))
    }

    @Test func aGroupHasEveryoneOnceInItsOrder() throws {
        try library.save(PersonGroup(name: "Team", memberIDs: [ben.id, ana.id, ben.id, UUID(), ana.id]))
        let group = try #require(library.groups.first)
        #expect(library.members(of: group).map(\.id) == [ben.id, ana.id])
    }

    @Test func aMeetingListsEveryoneOnceInItsOrder() {
        let meeting = Meeting(name: "Weekly", colorIndex: 0, mode: .inPerson, language: "en", folderID: nil,
                              attendeeIDs: [ben.id, ana.id, ben.id, me.id], position: 0)
        #expect(library.attendees(of: meeting).map(\.id) == [ben.id, ana.id])
    }

    @Test func aVoiceIsLookedForOnce() {
        #expect(library.expectedPeople(among: [ben.id, ana.id, ben.id]) == [ben.id, ana.id, me.id])
        #expect(library.expectedPeople(among: [me.id, ana.id, me.id]) == [me.id, ana.id])
    }
}
