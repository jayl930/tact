import Foundation
import GRDB
import Testing
@testable import TactCore

/// Live text and Presentation Mode, switched for each meeting.
@MainActor
@Suite struct MeetingSwitchTests {
    private func updated(presentation: Bool) throws -> Library {
        let db = try DatabaseQueue()
        let migrator = AppDatabase.migrator(presentation: presentation)
        try migrator.migrate(db, upTo: "v18-automatic")
        try db.write { db in
            for position in 0..<2 {
                try Meeting(name: "\(position)", colorIndex: 0, folderID: nil, position: position)
                    .insert(db, without: ["showsLive", "presentation", "others"])
            }
        }
        try migrator.migrate(db)
        return Library(db: db)
    }

    /// There was one switch for all of them.
    @Test(arguments: [true, false])
    func earlierMeetingsTakePresentationModeAsItWas(isOn: Bool) throws {
        let library = try updated(presentation: isOn)
        #expect(library.meetings.map(\.presentation) == [isOn, isOn])
        #expect(library.meetings.map(\.showsLive) == [false, false])
        // Only those there were: a later one is saved as it is made.
        try library.save(Meeting(name: "2", colorIndex: 0, folderID: nil, position: 2))
        #expect(library.meetings.last?.presentation == false)
    }

    @Test func eachMeetingKeepsItsOwn() throws {
        let library = try updated(presentation: true)
        var meeting = try #require(library.meetings.first)
        meeting.showsLive = true
        meeting.presentation = false
        try library.update(meeting)
        #expect(library.meetings.map(\.showsLive) == [true, false])
        #expect(library.meetings.map(\.presentation) == [false, true])
    }
}
