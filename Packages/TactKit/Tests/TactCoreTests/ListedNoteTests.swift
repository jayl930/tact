import Foundation
import Testing
@testable import TactCore

/// The open note stays in the list when a change to it makes it fit what that is narrowed to no more.
@Suite struct ListedNoteTests {
    private let note = UUID()
    private let filter = TranscriptFilter(personIDs: [UUID()])

    private func narrowed(typed: String = "", query: String = "") -> ListNarrowing {
        ListNarrowing(filter: filter, typed: typed, query: query)
    }

    @Test func theOpenNoteStays() {
        #expect(ListedNote(note, under: narrowed())?.staying(open: note, under: narrowed()) == note)
        let searched = narrowed(typed: "견적", query: "견적")
        #expect(ListedNote(note, under: searched)?.staying(open: note, under: searched) == note)
    }

    @Test func itGoesOnceAnotherNoteIsOpen() {
        let listed = ListedNote(note, under: narrowed())
        #expect(listed?.staying(open: UUID(), under: narrowed()) == nil)
        #expect(listed?.staying(open: nil, under: narrowed()) == nil)
    }

    @Test func itGoesOnceTheListIsNarrowedOtherwise() {
        let listed = ListedNote(note, under: narrowed(typed: "견적", query: "견적"))
        #expect(listed?.staying(open: note, under: narrowed(typed: "견적서", query: "견적")) == nil)
        #expect(listed?.staying(open: note, under: narrowed(typed: "견적서", query: "견적서")) == nil)
        #expect(listed?.staying(open: note, under: narrowed()) == nil)
        let other = ListNarrowing(filter: TranscriptFilter(folderID: UUID()), typed: "견적", query: "견적")
        #expect(listed?.staying(open: note, under: other) == nil)
    }

    /// The answer to a search that was emptied meanwhile may still be there, and a space is no search.
    @Test func anEmptiedSearchNarrowsNothing() {
        #expect(narrowed(typed: " ", query: "견적") == narrowed())
        #expect(narrowed(typed: "견적 ", query: "견적") == narrowed(typed: "견적", query: "견적"))
    }

    /// Every note is in a list that isn't narrowed, so there is nothing to keep one for.
    @Test func nothingIsKeptInAListOfEverything() {
        #expect(ListedNote(note, under: ListNarrowing(filter: TranscriptFilter(), typed: "", query: "견적")) == nil)
        #expect(ListedNote(nil, under: narrowed()) == nil)
    }
}
